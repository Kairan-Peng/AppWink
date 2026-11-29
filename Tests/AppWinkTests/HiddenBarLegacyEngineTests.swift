import AppKit
import XCTest
@testable import AppWinkRuntime

@MainActor
final class HiddenBarLegacyEngineTests: XCTestCase {
    private final class Item: HiddenBarLegacyItem {
        var length: CGFloat = 20
        var legacyMenuBarOrigin: CGPoint?

        init(_ x: CGFloat) { legacyMenuBarOrigin = CGPoint(x: x, y: 880) }
    }

    func testCollapseDisplacesFromOneDividerAcrossAllDisplaysAndExpandRestoresIt() {
        let divider = Item(600)
        let arrow = Item(900)
        arrow.length = 18
        let engine = HiddenBarLegacyEngine(divider: divider, arrow: arrow, screenWidths: { [1512, 2560] }, leftToRight: { true })
        XCTAssertEqual(engine.arrangement, .valid)
        XCTAssertTrue(engine.collapse())
        XCTAssertTrue(engine.isCollapsed)
        XCTAssertEqual(divider.length, 5120)
        XCTAssertEqual(arrow.length, 18)
        engine.expand()
        XCTAssertEqual(divider.length, 20)
        XCTAssertFalse(engine.isCollapsed)
    }

    func testHotPlugResizesOnlyAnAlreadyInflatedDivider() {
        let divider = Item(600)
        var widths: [CGFloat] = [1512]
        let engine = HiddenBarLegacyEngine(divider: divider, arrow: Item(900), screenWidths: { widths }, leftToRight: { true })
        XCTAssertTrue(engine.collapse())
        XCTAssertEqual(divider.length, 3024)
        widths.append(6016)
        engine.invalidateLayout()
        XCTAssertEqual(divider.length, 10_000)
        widths = [1280]
        engine.invalidateLayout()
        XCTAssertEqual(divider.length, 2560)
        engine.expand()
        widths = [2560]
        engine.invalidateLayout()
        XCTAssertEqual(divider.length, 20)
    }

    func testCollapseLengthBoundsAndFallbackMatchTheClassicEngine() {
        XCTAssertEqual(HiddenBarLegacyEngine.collapsedLength(for: []), 3456)
        XCTAssertEqual(HiddenBarLegacyEngine.collapsedLength(for: [.nan, .infinity, 0, -40]), 3456)
        XCTAssertEqual(HiddenBarLegacyEngine.collapsedLength(for: [180]), 500)
        XCTAssertEqual(HiddenBarLegacyEngine.collapsedLength(for: [5120, 1920]), 10_000)
    }

    func testAnUnplacedOrWrongSideDividerCannotHideTheArrow() {
        let divider = Item(900)
        let arrow = Item(600)
        var leftToRight = true
        let engine = HiddenBarLegacyEngine(divider: divider, arrow: arrow, screenWidths: { [1920] }, leftToRight: { leftToRight })
        XCTAssertEqual(engine.arrangement, .reversed)
        XCTAssertFalse(engine.collapse())
        XCTAssertFalse(engine.isCollapsed)
        leftToRight = false
        XCTAssertEqual(engine.arrangement, .valid)
        XCTAssertTrue(engine.collapse())
        for missing in [CGPoint.zero, nil] {
            divider.legacyMenuBarOrigin = missing
            XCTAssertEqual(engine.arrangement, .pending)
            XCTAssertFalse(engine.collapse())
            XCTAssertFalse(engine.isCollapsed)
        }
    }
}
