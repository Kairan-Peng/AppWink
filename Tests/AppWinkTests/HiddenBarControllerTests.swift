import XCTest
@testable import AppWinkRuntime

@MainActor
final class HiddenBarControllerTests: XCTestCase {
    func testUnsupportedSystemsNeverRegisterStatusItems() async {
        for version in [27, 28] {
            let controller = HiddenBarController(majorVersion: version, nativeAvailable: false)
            controller.setEnabled(true)
            controller.setEnabled(false)
            controller.setEnabled(true)
            await Task.yield()
            XCTAssertNil(controller.arrowItem)
            XCTAssertNil(controller.dividerItem)
            controller.teardown()
        }
    }

    func testNativeControllerOwnsOnlyTheExistingArrow() throws {
        let controller = HiddenBarController(majorVersion: 27, nativeAvailable: true)
        defer { controller.teardown() }
        controller.setEnabled(true)
        let arrow = try XCTUnwrap(controller.arrowItem)
        XCTAssertEqual(arrow.autosaveName, "com.kairanpeng.appwink.hidden-bar.arrow.layout-v2")
        XCTAssertNil(controller.dividerItem)
        controller.setEnabled(false)
        XCTAssertNil(controller.arrowItem)
    }

    func testClassicControllerUsesExistingPlacementNamesAndReleasesBothItems() async throws {
        let controller = HiddenBarController(majorVersion: 26)
        defer { controller.teardown() }
        controller.setEnabled(true)
        let divider = try XCTUnwrap(controller.dividerItem)
        let arrow = try XCTUnwrap(controller.arrowItem)
        XCTAssertEqual(divider.autosaveName, "com.kairanpeng.appwink.hidden-bar.pusher")
        XCTAssertEqual(arrow.autosaveName, "com.kairanpeng.appwink.hidden-bar.arrow")
        XCTAssertEqual(divider.length, 20)
        controller.setEnabled(true)
        XCTAssertTrue(controller.arrowItem === arrow)
        XCTAssertTrue(controller.dividerItem === divider)
        controller.setEnabled(false)
        await Task.yield()
        XCTAssertNil(controller.arrowItem)
        XCTAssertNil(controller.dividerItem)
        XCTAssertEqual(divider.length, 20)
    }
}
