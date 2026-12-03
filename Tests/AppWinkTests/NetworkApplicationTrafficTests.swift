import AppKit
import AppWinkCore
import Foundation
import XCTest

@testable import AppWinkRuntime

final class NetworkApplicationTrafficTests: XCTestCase {
    private let header = ",bytes_in,bytes_out,"

    func testUsesIntervalBytesAggregatesHelpersAndRanksFiveByBothDirections() throws {
        let start = ContinuousClock.now
        var samples = NetworkTrafficSamples()
        let browser = NetworkTrafficOwner(id: "browser", name: "Browser")
        func resolve(_ pid: pid_t, _ name: String) -> NetworkTrafficOwner {
            pid == 10 || pid == 11 ? browser : NetworkTrafficOwner(id: name, name: name)
        }
        XCTAssertNil(try samples.consume(header, at: start, owner: resolve))
        XCTAssertNil(try samples.consume("Idle.9,99999,99999,", at: start, owner: resolve))

        let sampleTime = start + .seconds(2)
        XCTAssertNil(try samples.consume(header, at: sampleTime, owner: resolve))
        let deltas = [
            "Browser.10,20,100,", "Helper.11,100,20,", "Quiet.21,0,0,",
            "Uploader.14,0,200,", "Name,with.dots.13,150,10,",
            "Other.15,30,0,", "Next.16,20,0,", "Small.17,10,0,", "broken.0,NaN,2,",
        ]
        for line in deltas {
            XCTAssertNil(try samples.consume(line, at: sampleTime, owner: resolve))
        }
        let ranked = try XCTUnwrap(try samples.consume(header, at: start + .seconds(4), owner: resolve))
        XCTAssertEqual(ranked.map(\.owner.name), ["Browser", "Uploader", "Name,with.dots", "Other", "Next"])
        XCTAssertEqual(ranked.first?.throughput, NetworkThroughput(uploadBytesPerSecond: 60, downloadBytesPerSecond: 60))
        XCTAssertEqual(ranked[1].throughput.uploadBytesPerSecond, 100)
    }

    func testIdleSampleAndSuspendedInterval() throws {
        let start = ContinuousClock.now
        var samples = NetworkTrafficSamples()
        func submit(_ line: String, _ seconds: Int) throws -> [NetworkApplicationTraffic]? {
            try samples.consume(line, at: start + .seconds(seconds)) { _, name in .init(id: name, name: name) }
        }
        XCTAssertNil(try submit(header, 0))
        XCTAssertNil(try submit(header, 1))
        XCTAssertEqual(try submit(header, 2), [])
        _ = try submit(header, 150)
        _ = try submit("Large.34,100000,100000,", 150)
        XCTAssertNil(try submit(",bytes_out,bytes_in,", 151))
        _ = try submit("Downloader.41,0,1048576,", 151)
        let ranked = try XCTUnwrap(try submit(header, 152))
        XCTAssertEqual(ranked.first?.throughput, NetworkThroughput(uploadBytesPerSecond: 0, downloadBytesPerSecond: 1048576))
    }

    func testUnsupportedHeaderFailsExplicitly() {
        var samples = NetworkTrafficSamples()
        XCTAssertThrowsError(try samples.consume(",bytes_in,other,", at: .now) { _, name in .init(id: name, name: name) })
    }

    func testNestedHelperResolvesToOuterApplication() {
        let helper = URL(fileURLWithPath: "/tmp/Example.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper")
        let owner = NetworkTrafficOwnerResolver.owner(executable: helper)
        XCTAssertEqual(owner.id, "/tmp/Example.app")
        XCTAssertEqual(owner.name, "Example")
        XCTAssertEqual(owner.applicationURL?.path, "/tmp/Example.app")
        let process = URL(fileURLWithPath: "/usr/bin/curl")
        let service = NetworkTrafficOwnerResolver.owner(executable: process)
        XCTAssertEqual(service.id, process.path)
        XCTAssertEqual(service.name, "curl")
        XCTAssertNil(service.applicationURL)
    }

    @MainActor
    func testOwnerIconsLoadOncePerOuterBundleAndServicesUseTheFallback() {
        var paths: [String] = []
        let cache = NetworkTrafficIconCache { path in
            paths.append(path)
            return NSImage(size: NSSize(width: 16, height: 16))
        }
        let root = URL(fileURLWithPath: "/tmp/Example.app")
        let helper = NetworkTrafficOwnerResolver.owner(executable: root.appendingPathComponent("Contents/Helpers/Test.app/Contents/MacOS/Test"))
        let app = NetworkTrafficOwnerResolver.owner(executable: root.appendingPathComponent("Contents/MacOS/Example"))
        let appIcon = cache.icon(for: app)
        XCTAssertNotNil(appIcon)
        XCTAssertTrue(appIcon === cache.icon(for: helper))
        XCTAssertNil(cache.icon(for: .init(id: "service", name: "Service")))
        XCTAssertEqual(paths, [root.path])
    }
}
