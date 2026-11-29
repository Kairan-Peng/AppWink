import AppKit
import XCTest
import AppWinkCore
@testable import AppWinkRuntime

@MainActor
final class ApplicationToggleServiceTests: XCTestCase {
    func testChoosesFocusedInstanceWhenSeveralProcessesShareABinding() {
        let background = TestRunningApplication(pid: 1)
        let focused = TestRunningApplication(pid: 2)
        let service = ApplicationToggleService()
        let instances = [background, focused]

        XCTAssertIdentical(service.frontmostApplication(in: instances, frontmostProcessIdentifier: 2), focused)
        XCTAssertNil(service.frontmostApplication(in: instances, frontmostProcessIdentifier: 3))
    }

    func testSecondaryDisplaysActiveSpaceCountsButItsInactiveSpaceDoesNot() {
        let bridge = WindowSpaceBridge(managedDisplays: { [
            ["Current Space": ["id64": 11]],
            ["Current Space": ["id64": 22], "Spaces": [["id64": 22], ["id64": 23]]],
        ] })

        XCTAssertEqual(bridge.currentSpaceIDs(), [11, 22])
    }

    func testPrepareToggleRecordsDiagnosticsForUnavailableApplication() {
        let recorder = PerformanceDiagnosticsRecorder(clock: ManualPerformanceDiagnosticsClock())
        recorder.startSampling(round: .core)
        let service = ApplicationToggleService(performanceDiagnosticsRecorder: recorder)
        let application = ManagedApplication(
            displayName: "Missing App",
            bundleIdentifier: "com.example.missing",
            fallbackPath: "/tmp/AppWinkTests/Missing-\(UUID().uuidString).app",
            bookmarkData: Data()
        )

        let preparedToggle = service.prepareToggle(
            application: application,
            frontmostProcessIdentifier: nil,
            invocationSource: .hotKey
        )
        var capturedResult: Result<ApplicationToggleResult, ApplicationToggleError>?
        preparedToggle.execute { result in
            capturedResult = result
        }

        guard case .failure(.applicationUnavailable("Missing App")) = capturedResult else {
            XCTFail("Expected unavailable application result")
            return
        }

        let snapshot = recorder.snapshot()
        XCTAssertEqual(snapshot.counters["hotkey.prepareToggle"], 1)
        XCTAssertEqual(snapshot.counters["hotkey.prepareToggleUnavailable"], 1)
        let metadata = snapshot.durationSamples["hotkey.prepareToggle"]?.first?.metadata ?? [:]
        XCTAssertEqual(metadata["appDisplayName"], "Missing App")
        XCTAssertEqual(metadata["bundleIdentifier"], "com.example.missing")
        XCTAssertEqual(metadata["invocationSource"], "hotKey")
    }
}

private final class TestRunningApplication: NSRunningApplication, @unchecked Sendable {
    private let pid: pid_t

    init(pid: pid_t) {
        self.pid = pid
        super.init()
    }

    override var processIdentifier: pid_t { pid }
}
