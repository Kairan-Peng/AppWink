import CoreGraphics
import Foundation

@_silgen_name("CGSCopyManagedDisplaySpaces")
private func CGSCopyManagedDisplaySpaces(_ connection: Int) -> Unmanaged<CFArray>

@_silgen_name("_CGSDefaultConnection")
private func _CGSDefaultConnection() -> Int

@_silgen_name("CGSCopySpacesForWindows")
private func CGSCopySpacesForWindows(_ connection: Int, _ selector: Int, _ windows: CFArray) -> Unmanaged<CFArray>

struct WindowSpaceBridge {
    static let live = WindowSpaceBridge(managedDisplays: {
        let spaces = CGSCopyManagedDisplaySpaces(_CGSDefaultConnection()).takeRetainedValue() as NSArray
        return spaces.compactMap { $0 as? [String: Any] }
    })

    let managedDisplays: @Sendable () -> [[String: Any]]

    private var connection: Int {
        _CGSDefaultConnection()
    }

    func currentSpaceIDs() -> Set<UInt64> {
        PerformanceDiagnosticsRecorder.shared.measure(
            category: .systemQuery,
            name: "currentSpaceID"
        ) {
            Set(currentSpaces().compactMap(currentSpaceID(from:)))
        }
    }

    func spaceIDs(containing windowNumber: Int) -> [UInt64] {
        let intervalToken = PerformanceDiagnosticsRecorder.shared.beginInterval(
            category: .systemQuery,
            name: "spaceIDsContaining"
        )
        let windows = [NSNumber(value: windowNumber)] as CFArray
        let spaces = CGSCopySpacesForWindows(connection, 7, windows).takeRetainedValue() as NSArray
        let spaceIDs = spaces.compactMap { rawSpace in
            if let spaceID = rawSpace as? UInt64 {
                return spaceID
            }

            if let number = rawSpace as? NSNumber {
                return number.uint64Value
            }

            return nil
        }

        let resultMetadata = [
            "rawSpaceCount": String(spaces.count),
            "spaceCount": String(spaceIDs.count),
        ]
        if intervalToken != nil, spaces.count == 0 || spaceIDs.isEmpty {
            recordSpaceIDsContainingFailure(
                windowNumber: windowNumber,
                rawSpaceCount: spaces.count,
                usableSpaceCount: spaceIDs.count
            )
        }
        PerformanceDiagnosticsRecorder.shared.endInterval(intervalToken, metadata: resultMetadata)

        return spaceIDs
    }

    private func currentSpaces() -> [[String: Any]] {
        managedDisplays().compactMap { $0["Current Space"] as? [String: Any] }
    }

    private func currentSpaceID(from currentSpace: [String: Any]) -> UInt64? {
        if let spaceID = currentSpace["id64"] as? UInt64 {
            return spaceID
        }

        if let spaceIDNumber = currentSpace["id64"] as? NSNumber {
            return spaceIDNumber.uint64Value
        }

        return nil
    }

    private func recordSpaceIDsContainingFailure(
        windowNumber: Int,
        rawSpaceCount: Int,
        usableSpaceCount: Int
    ) {
        PerformanceDiagnosticsRecorder.shared.recordEvent(
            category: .systemQuery,
            name: "spaceIDsContaining.failure",
            metadata: [
                "reason": rawSpaceCount == 0 ? "empty" : "unusableResult",
                "windowNumber": String(windowNumber),
                "rawSpaceCount": String(rawSpaceCount),
                "spaceCount": String(usableSpaceCount),
            ]
        )
    }
}
