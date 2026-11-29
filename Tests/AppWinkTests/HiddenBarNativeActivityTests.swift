import AppKit
import XCTest
@testable import AppWinkRuntime

final class HiddenBarNativeActivityTests: XCTestCase {
    func testCaptureRevealsOnceOnEachStartAndBlocksEveryCollapseUntilItStops() {
        var protection = HiddenBarNativeActivity.Protection()
        XCTAssertFalse(protection.preventsCollapse)
        XCTAssertTrue(protection.captureChanged(to: true))
        XCTAssertFalse(protection.captureChanged(to: true))
        XCTAssertTrue(protection.preventsCollapse)
        XCTAssertFalse(protection.captureChanged(to: false))
        XCTAssertFalse(protection.preventsCollapse)
        XCTAssertTrue(protection.captureChanged(to: true))
    }

    func testOnlyTheClockSessionThatExpandedTheBarCanRestoreIt() {
        var protection = HiddenBarNativeActivity.Protection()
        XCTAssertFalse(protection.endClockSession())
        protection.beginClockSession()
        XCTAssertTrue(protection.preventsCollapse)
        XCTAssertTrue(protection.endClockSession())
        XCTAssertFalse(protection.preventsCollapse)
        XCTAssertFalse(protection.endClockSession())
        protection.beginClockSession()
        protection.userChangedBar()
        XCTAssertFalse(protection.endClockSession())
    }

    func testCaptureDuringClockSessionPreventsAutomaticRehideAfterEitherEventEnds() {
        var protection = HiddenBarNativeActivity.Protection()
        protection.beginClockSession()
        XCTAssertTrue(protection.captureChanged(to: true))
        XCTAssertFalse(protection.endClockSession())
        XCTAssertTrue(protection.preventsCollapse)
        _ = protection.captureChanged(to: false)
        XCTAssertFalse(protection.preventsCollapse)

        protection.beginClockSession()
        _ = protection.captureChanged(to: true)
        _ = protection.captureChanged(to: false)
        XCTAssertTrue(protection.preventsCollapse)
        XCTAssertFalse(protection.endClockSession())
    }

    func testClockPreservesModifiedClickBehaviorAndAcceptsOrdinaryClicksWithCapsLock() {
        for flag in [NSEvent.ModifierFlags.command, .control, .shift, .option, .function] {
            XCTAssertFalse(HiddenBarNativeActivity.isOrdinaryClick(flag))
        }
        XCTAssertTrue(HiddenBarNativeActivity.isOrdinaryClick([]))
        XCTAssertTrue(HiddenBarNativeActivity.isOrdinaryClick(.capsLock))
    }
}
