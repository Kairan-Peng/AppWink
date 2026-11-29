import AppKit
import XCTest
@testable import AppWinkRuntime

final class AppPresentationProbeTests: XCTestCase {
    func testAXStandardWindowCountsWithoutMinimizedOrSpaceInformation() {
        XCTAssertTrue(AppPresentationProbe.isApplicationWindow(subrole: kAXStandardWindowSubrole, isFinder: false, hasCloseButton: true))
        XCTAssertTrue(AppPresentationProbe.isApplicationWindow(subrole: kAXDialogSubrole, isFinder: false, hasCloseButton: false))
    }

    func testFinderDesktopAndAuxiliaryPanelsAreNotApplicationWindows() {
        XCTAssertFalse(AppPresentationProbe.isApplicationWindow(subrole: kAXStandardWindowSubrole, isFinder: true, hasCloseButton: false))
        XCTAssertFalse(AppPresentationProbe.isApplicationWindow(subrole: kAXFloatingWindowSubrole, isFinder: false, hasCloseButton: true))
        XCTAssertTrue(AppPresentationProbe.isApplicationWindow(subrole: kAXStandardWindowSubrole, isFinder: true, hasCloseButton: true))
    }

    func testFallbackIncludesWindowOnAnotherSpaceAndExcludesOffscreenBackingWindows() {
        let regular = window(number: 123, bounds: CGRect(x: 10, y: 10, width: 560, height: 400))
        XCTAssertTrue(hasWindow([regular], assignedSpace: 15))
        XCTAssertFalse(hasWindow([regular], assignedSpace: nil))
        XCTAssertFalse(hasWindow([regular], pid: 12, assignedSpace: 15))
    }

    func testEmptyAXInventoryWinsForBackingWindowsOnEitherVisibleDisplay() {
        let regular = window(number: 123, bounds: CGRect(x: 10, y: 10, width: 560, height: 400))
        XCTAssertFalse(hasWindow([regular], assignedSpace: 12))
        XCTAssertFalse(hasWindow([regular], assignedSpace: 13))
        XCTAssertTrue(hasWindow([regular], axWindowCount: nil, assignedSpace: 12))
    }

    func testEmptyAXWindowListUsesAnOnscreenOrdinaryNonFinderWindow() {
        let regular = window(number: 123, bounds: CGRect(x: 10, y: 10, width: 560, height: 400), isOnscreen: true)
        XCTAssertTrue(hasWindow([regular], assignedSpace: 12))
    }

    func testOnscreenAXAuxiliaryPanelDoesNotCountAsOrdinaryWindow() {
        let frame = CGRect(x: 10, y: 10, width: 560, height: 400)
        let panel = window(number: 123, bounds: frame, isOnscreen: true)
        XCTAssertFalse(hasWindow([panel], auxiliaryFrames: [frame], axWindowCount: 1, assignedSpace: 12))
        XCTAssertFalse(hasWindow([panel], axWindowCount: 1, assignedSpace: 12))
    }

    func testFallbackRejectsFinderMenuStripAndKnownAuxiliaryFrames() {
        let menu = window(number: 1, bounds: CGRect(x: 0, y: 0, width: 1700, height: 34))
        let panelFrame = CGRect(x: 0, y: 0, width: 400, height: 500)
        let panel = window(number: 2, bounds: panelFrame)
        XCTAssertFalse(hasWindow([menu, panel], isFinder: true, auxiliaryFrames: [panelFrame], assignedSpace: 15))
    }

    private func hasWindow(
        _ windows: [[String: Any]],
        pid: pid_t = 8,
        isFinder: Bool = false,
        auxiliaryFrames: [CGRect] = [],
        axWindowCount: Int? = 0,
        assignedSpace: UInt64?
    ) -> Bool {
        AppPresentationProbe().hasWindowServerWindow(
            in: windows, pid: pid, isFinder: isFinder, auxiliaryFrames: auxiliaryFrames,
            axWindowCount: axWindowCount, currentSpaceIDs: [12, 13],
            spacesForWindow: { _ in assignedSpace.map { [$0] } ?? [] }
        )
    }

    private func window(number: Int, bounds: CGRect, isOnscreen: Bool = false) -> [String: Any] {
        [kCGWindowOwnerPID as String: 8, kCGWindowNumber as String: number,
         kCGWindowLayer as String: 0, kCGWindowBounds as String: bounds.dictionaryRepresentation,
         kCGWindowAlpha as String: 1, kCGWindowIsOnscreen as String: isOnscreen]
    }
}
