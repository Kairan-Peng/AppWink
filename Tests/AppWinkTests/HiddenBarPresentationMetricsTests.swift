import XCTest
@testable import AppWinkRuntime

final class HiddenBarPresentationMetricsTests: XCTestCase {
    func testDirectBuildSelectsLegacyOrAvailableNativeService() {
        XCTAssertTrue(HiddenBarAvailability.isSupported(majorVersion: 26))
        XCTAssertTrue(HiddenBarAvailability.isSupported(majorVersion: 27, nativeAvailable: true))
        XCTAssertFalse(HiddenBarAvailability.isSupported(majorVersion: 28, nativeAvailable: false))
    }

    func testSettingsIconMatchesCollapsedMenuBarArrow() {
        XCTAssertEqual(
            HiddenBarPresentationMetrics.settingsRowIconSystemName,
            HiddenBarPresentationMetrics.collapsedArrowSystemName
        )
    }

    func testBoundaryMarkerUsesActiveTemplateContrast() {
        let presentation = HiddenBarBoundaryMarkerPresentation.make()

        XCTAssertTrue(presentation.image.isTemplate)
        XCTAssertTrue(presentation.isEnabled)
        XCTAssertFalse(presentation.appearsDisabled)
        XCTAssertNil(presentation.contentTintColor)
    }
}
