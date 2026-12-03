import AppWinkCore
import Darwin
import Foundation

struct NetworkTrafficOwner: Hashable, Sendable {
    let id: String
    let name: String
    var applicationURL: URL? = nil

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }

    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct NetworkApplicationTraffic: Identifiable, Equatable, Sendable {
    let owner: NetworkTrafficOwner
    let throughput: NetworkThroughput

    var id: String { owner.id }
}

struct NetworkTrafficOwnerResolver {
    private var ownersByPath: [String: NetworkTrafficOwner] = [:]

    mutating func owner(pid: pid_t, processName: String) -> NetworkTrafficOwner {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = buffer.withUnsafeMutableBytes {
            proc_pidpath(pid, $0.baseAddress, UInt32($0.count))
        }
        guard length > 0 else {
            return NetworkTrafficOwner(id: "process:" + processName, name: processName)
        }
        let path = String(decoding: buffer.prefix(Int(length)), as: UTF8.self)
        if let cached = ownersByPath[path] { return cached }
        let owner = Self.owner(executable: URL(fileURLWithPath: path))
        ownersByPath[path] = owner
        return owner
    }

    static func owner(executable: URL) -> NetworkTrafficOwner {
        // Helpers frequently live inside a nested .app in the browser or host bundle.
        var directory = executable.deletingLastPathComponent()
        var outerApplication: URL?
        while directory.path != "/" && !directory.path.isEmpty {
            if directory.pathExtension.lowercased() == "app" { outerApplication = directory }
            directory.deleteLastPathComponent()
        }
        if let url = outerApplication {
            let bundle = Bundle(url: url)
            let name = bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                ?? bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String
                ?? url.deletingPathExtension().lastPathComponent
            return NetworkTrafficOwner(id: bundle?.bundleIdentifier ?? url.path, name: name, applicationURL: url)
        }
        return NetworkTrafficOwner(id: executable.path, name: executable.lastPathComponent)
    }
}

enum NetworkTrafficSampleError: Error {
    case unsupportedHeader
}

/// nettop -d repeats its CSV header before each sample. Its first sample contains
/// lifetime counters. Subsequent samples contain bytes transferred in that interval.
struct NetworkTrafficSamples {
    private var lastHeader: ContinuousClock.Instant?
    private var interval: Double?
    private var totals: [NetworkTrafficOwner: NetworkThroughput] = [:]
    private var receivedFirst = true

    mutating func consume(
        _ line: String,
        at time: ContinuousClock.Instant,
        owner: (pid_t, String) -> NetworkTrafficOwner
    ) throws -> [NetworkApplicationTraffic]? {
        if line.hasPrefix(",") && (line.contains("bytes_in") || line.contains("bytes_out")) {
            let columns = line.split(separator: ",")
            guard columns == ["bytes_in", "bytes_out"] || columns == ["bytes_out", "bytes_in"] else {
                throw NetworkTrafficSampleError.unsupportedHeader
            }
            let previous = interval == nil ? nil : topApplications()
            let elapsed = lastHeader.map { $0.duration(to: time) / .seconds(1) }
            // Discard partial samples that straddle sleep or prolonged suspension.
            interval = elapsed.flatMap { (0.05...10).contains($0) ? $0 : nil }
            receivedFirst = columns.first == "bytes_in"
            lastHeader = time
            totals.removeAll(keepingCapacity: true)
            return previous
        }

        guard let interval else { return nil }
        // Split from the numeric end, since process names can contain commas and periods.
        var fields = line[...]
        if fields.last == "," { fields.removeLast() }
        guard let lastSeparator = fields.lastIndex(of: ","),
              let last = UInt64(fields[fields.index(after: lastSeparator)...]) else { return nil }
        fields = fields[..<lastSeparator]
        guard let firstSeparator = fields.lastIndex(of: ","),
              let first = UInt64(fields[fields.index(after: firstSeparator)...]),
              first > 0 || last > 0 else { return nil }
        let process = fields[..<firstSeparator]
        guard let dot = process.lastIndex(of: "."),
              let pid = pid_t(process[process.index(after: dot)...]), pid > 0 else { return nil }
        let app = owner(pid, String(process[..<dot]))
        let prior = totals[app] ?? .zero
        totals[app] = NetworkThroughput(
            uploadBytesPerSecond: prior.uploadBytesPerSecond + Double(receivedFirst ? last : first) / interval,
            downloadBytesPerSecond: prior.downloadBytesPerSecond + Double(receivedFirst ? first : last) / interval
        )
        return nil
    }

    private func topApplications() -> [NetworkApplicationTraffic] {
        let ranked = totals.map { NetworkApplicationTraffic(owner: $0.key, throughput: $0.value) }
            .sorted {
                let lhs = $0.throughput.uploadBytesPerSecond + $0.throughput.downloadBytesPerSecond
                let rhs = $1.throughput.uploadBytesPerSecond + $1.throughput.downloadBytesPerSecond
                if lhs != rhs { return lhs > rhs }
                if $0.owner.name != $1.owner.name { return $0.owner.name < $1.owner.name }
                return $0.id < $1.id
            }
        return Array(ranked.prefix(5))
    }
}

@MainActor
final class NetworkApplicationTrafficMonitor: ObservableObject {
    enum State {
        case sampling
        case active([NetworkApplicationTraffic])
        case unavailable
    }

    @Published private(set) var state: State = .sampling
    private var process: Process?
    private var reading: Task<Void, Never>?

    func start() {
        guard process == nil else { return }
        state = .sampling
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
        process.arguments = ["-n", "-P", "-x", "-d", "-s", "1", "-L", "0", "-J", "bytes_in,bytes_out"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        // Darwin stdio otherwise block-buffers CSV output directed to a pipe.
        process.environment = ProcessInfo.processInfo.environment.merging(["STDBUF1": "L"]) { _, new in new }
        do {
            try process.run()
        } catch {
            state = .unavailable
            return
        }
        self.process = process
        reading = Task.detached(priority: .utility) { [weak self] in
            var samples = NetworkTrafficSamples()
            var resolver = NetworkTrafficOwnerResolver()
            do {
                for try await line in output.fileHandleForReading.bytes.lines {
                    if Task.isCancelled { return }
                    if let rows = try samples.consume(line, at: .now, owner: { resolver.owner(pid: $0, processName: $1) }) {
                        await self?.update(.active(rows), from: process)
                    }
                }
            } catch { /* An interrupted or unsupported stream ends this session. */ }
            if !Task.isCancelled { await self?.update(.unavailable, from: process) }
        }
    }

    func stop() {
        Self.cancel(reading, process: process)
        reading = nil
        process = nil
    }

    private func update(_ state: State, from source: Process) {
        guard process === source else { return }
        if case .unavailable = state { stop() }
        self.state = state
    }

    private nonisolated static func cancel(_ reading: Task<Void, Never>?, process: Process?) {
        reading?.cancel()
        if let process, process.isRunning { process.terminate() }
    }

    deinit { Self.cancel(reading, process: process) }
}
