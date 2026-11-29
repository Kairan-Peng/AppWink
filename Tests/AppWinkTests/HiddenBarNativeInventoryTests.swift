import AppKit
import XCTest
@testable import AppWinkRuntime

final class HiddenBarNativeInventoryTests: XCTestCase {
    typealias Inventory = HiddenBarNativeInventory
    private let builtIn = CGRect(x: 0, y: 0, width: 1710, height: 38)
    private let external = CGRect(x: 1710, y: -720, width: 2560, height: 24)
    private let ownBundle = "test.appwink"

    private func icon(_ x: CGFloat, on bar: CGRect) -> CGRect {
        CGRect(x: x, y: bar.midY - 8, width: 16, height: 16)
    }

    private func layout(rtl: Bool = false) -> Inventory.Layout {
        // The AppKit backing window is currently on the external display.
        let x = rtl ? external.minX + 200 : external.maxX - 216
        return Inventory.Layout(arrow: icon(x, on: external), menuBars: [builtIn, external], rightToLeft: rtl)
    }

    private func observe(_ bundle: String?, _ frames: [CGRect?]?) -> Inventory.Observation {
        .init(bundle: bundle, frames: frames)
    }

    func testClassifiesReplicasRelativeToTheEdgeOfTheirOwnDisplay() {
        let positions = layout()
        let projection = positions.arrowCenter(on: builtIn)
        XCTAssertEqual(projection, CGPoint(x: builtIn.maxX - 208, y: builtIn.midY))
        let observations = [
            observe("hidden", [icon(builtIn.maxX - 480, on: builtIn), icon(external.maxX - 390, on: external)]),
            observe("visible", [icon(builtIn.maxX - 120, on: builtIn)]),
            observe("straddles", [icon(external.maxX - 420, on: external), icon(builtIn.maxX - 100, on: builtIn)]),
        ]
        XCTAssertEqual(Inventory.resolve(observations, layout: positions,
                                         verifiedBars: [builtIn, external], ownBundle: ownBundle),
                       .init(hidden: ["hidden"], visible: ["visible", "straddles"]))
    }

    func testAdjacentCapsuleUsesItsCenterEvenWhenItsPaddingOverlapsTheArrowWindow() {
        // MenuBarAgent reports the 20-point arrow inside a 34-point AppKit window.
        let arrowWindow = CGRect(x: 1311, y: 0, width: 34, height: 34)
        let capsule = CGRect(x: 1262, y: 5, width: 50, height: 24)
        let positions = Inventory.Layout(arrow: arrowWindow, menuBars: [builtIn], rightToLeft: false)
        XCTAssertTrue(positions.hides(capsule, on: [builtIn]))
        let rtl = Inventory.Layout(arrow: arrowWindow, menuBars: [builtIn], rightToLeft: true)
        XCTAssertTrue(rtl.hides(capsule.offsetBy(dx: 82, dy: 0), on: [builtIn]))
    }

    func testRightToLeftUsesLeftDisplayEdgesAndHidesOnlyOnTheRight() {
        let positions = layout(rtl: true)
        XCTAssertEqual(positions.arrowCenter(on: builtIn), CGPoint(x: 208, y: builtIn.midY))
        let observations = [
            observe("hidden", [icon(500, on: builtIn)]),
            observe("visible", [icon(external.minX + 100, on: external)]),
            observe("overlapsPadding", [icon(210, on: builtIn)]),
            observe("sameCenter", [icon(200, on: builtIn)]),
        ]
        XCTAssertEqual(Inventory.resolve(observations, layout: positions,
                                         verifiedBars: [builtIn, external], ownBundle: ownBundle),
                       .init(hidden: ["hidden", "overlapsPadding"], visible: ["visible", "sameCenter"]))
    }

    func testVisibleUnreadableOrUnverifiedSiblingsKeepWholeBundleVisible() {
        let onHiddenSide = icon(external.maxX - 490, on: external)
        let observations = [
            observe("hidden", [onHiddenSide]),
            observe("timedOut", [onHiddenSide]), observe("timedOut", [nil]),
            observe("refused", [onHiddenSide]), observe("refused", nil),
            observe("foreign", [onHiddenSide, icon(500, on: builtIn)]),
            observe("overflow", [onHiddenSide, CGRect(x: -10_000, y: 30, width: 15, height: 16)]),
            observe("parked", [onHiddenSide, .zero]), observe("unlisted", []),
            observe("com.apple.controlcenter", [onHiddenSide]), observe(ownBundle, [onHiddenSide]),
        ]
        XCTAssertEqual(Inventory.resolve(observations, layout: layout(), verifiedBars: [external],
                                         ownBundle: ownBundle),
                       .init(hidden: ["hidden"], visible: ["timedOut", "refused", "foreign", "overflow", "parked"]))
    }

    func testMissingParkedOrAmbiguousArrowFailsOpen() {
        let observation = observe("hidden", [icon(external.maxX - 400, on: external)])
        for positions in [
            Inventory.Layout(arrow: .zero, menuBars: [builtIn, external], rightToLeft: false),
            Inventory.Layout(arrow: icon(5_000, on: external), menuBars: [builtIn, external], rightToLeft: false),
            Inventory.Layout(arrow: icon(990, on: builtIn), menuBars: [builtIn, builtIn], rightToLeft: false),
        ] {
            XCTAssertNil(Inventory.resolve([observation], layout: positions, verifiedBars: positions.menuBars,
                                           ownBundle: ownBundle))
        }
        XCTAssertNil(Inventory.resolve([observation], layout: layout(), verifiedBars: [builtIn], ownBundle: ownBundle))
    }

    func testVisibleUnnamedOwnerLeavesTheBarExpanded() {
        let hidden = observe("hidden", [icon(external.maxX - 400, on: external)])
        let visible = icon(external.maxX - 100, on: external)
        for blocker in [observe(nil, [visible]), observe(nil, [nil])] {
            XCTAssertNil(Inventory.resolve([hidden, blocker], layout: layout(), verifiedBars: [external],
                                           ownBundle: ownBundle))
        }
        XCTAssertEqual(Inventory.resolve([hidden, observe(nil, []), observe(nil, nil)], layout: layout(), verifiedBars: [external],
                                         ownBundle: ownBundle),
                       .init(hidden: ["hidden"], visible: []))
    }

    func testNamedVisibleUserInstalledAppIsAllowedWhileOtherAppsHide() {
        let observations = [
            observe("user.installed.menu", [icon(external.maxX - 100, on: external)]),
            observe("unreadable.menu", [nil]),
            observe("hidden.menu", [icon(external.maxX - 400, on: external)]),
        ]
        XCTAssertEqual(Inventory.resolve(observations, layout: layout(), verifiedBars: [external],
                                         ownBundle: ownBundle),
                       .init(hidden: ["hidden.menu"], visible: ["user.installed.menu", "unreadable.menu"]))
    }

    func testNestedHelpersWithoutMenuItemsDoNotKeepTheirHiddenOwnerVisible() {
        let items = [
            observe("outer", [icon(external.maxX - 480, on: external)]),
            observe("browser.unrelated.id", []), observe("embedded.accessory", nil),
            observe("same.prefix.independent", [icon(external.maxX - 100, on: external)]),
        ]
        let owners = ["browser.unrelated.id": "outer", "embedded.accessory": "outer"]
        XCTAssertEqual(Inventory.resolve(items, layout: layout(), verifiedBars: [external],
                                         ownBundle: ownBundle, owners: owners),
                       .init(hidden: ["outer"], visible: ["same.prefix.independent"]))
    }

    func testVisibleOrUnmeasuredItemOfAHelperKeepsItsContainingAppVisible() {
        let hidden = observe("outer", [icon(external.maxX - 480, on: external)])
        let owners = ["helper": "outer"]
        for otherItem in [[icon(external.maxX - 100, on: external)], [nil]] as [[CGRect?]] {
            XCTAssertEqual(Inventory.resolve([hidden, observe("helper", otherItem)], layout: layout(),
                                             verifiedBars: [external], ownBundle: ownBundle, owners: owners),
                           .init(hidden: [], visible: ["outer"]))
        }
        let unreadableCopy = [
            hidden, observe("helper", [icon(external.maxX - 400, on: external)]), observe("helper", nil),
        ]
        XCTAssertEqual(Inventory.resolve(unreadableCopy, layout: layout(),
                                         verifiedBars: [external], ownBundle: ownBundle, owners: owners),
                       .init(hidden: [], visible: ["outer"]))
        let initial = Inventory.Sections(hidden: ["outer", "unrelated"], visible: ["visible"])
        XCTAssertEqual(Inventory.keepingArrivalsVisible(initial, arrivals: ["helper", "new.unseen"], owners: owners),
                       .init(hidden: ["unrelated"], visible: ["visible", "outer"]))
    }

    func testOnlyEmbeddedMenuItemDeterminesASectionWhenTheHostHasNoExtras() {
        let measurements = [
            observe("office", []), observe("renderer", []), observe("service", [icon(external.maxX - 400, on: external)]),
            observe("service", []), observe("other.unseen", nil), observe("unrelated.without.extras", []),
        ]
        let owners = ["renderer": "office", "service": "office"]
        XCTAssertEqual(Inventory.resolve(measurements, layout: layout(), verifiedBars: [external],
                                         ownBundle: ownBundle, owners: owners), .init(hidden: ["office"], visible: []))
    }

    func testMissingExtrasMenuIsDistinctFromAnUnansweredAccessibilityRequest() {
        XCTAssertEqual(Inventory.framesWhenMenuIsMissing(.noValue), [])
        XCTAssertEqual(Inventory.framesWhenMenuIsMissing(.attributeUnsupported), [])
        XCTAssertNil(Inventory.framesWhenMenuIsMissing(.cannotComplete))
        XCTAssertNil(Inventory.framesWhenMenuIsMissing(.apiDisabled))
    }

    func testOwningBundleIsReadFromTheOutermostAppAndConflictingIDsStayIndependent() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        func app(_ path: String, id: String) throws -> URL {
            let url = directory.appendingPathComponent(path)
            let contents = url.appendingPathComponent("Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            let plist = ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL"]
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: contents.appendingPathComponent("Info.plist"))
            return url
        }
        let outer = try app("Player.app", id: "test.player")
        _ = try app("Player.app/Contents/Helpers/Browser.app", id: "browser")
        let nested = try app("Player.app/Contents/Helpers/Browser.app/Contents/Helpers/Accessory.app", id: "helper")
        let independent = try app("Standalone.app", id: "test.player.separate")
        let owners = HiddenBarNativeOwnership.owners(of: [
            ("test.player", outer), ("helper", nested), ("test.player.separate", independent),
            ("no.url", nil), ("shared", nested), ("shared", independent),
        ])
        XCTAssertEqual(owners, ["test.player": "test.player", "helper": "test.player",
                                "test.player.separate": "test.player.separate", "no.url": "no.url",
                                "shared": "shared"])
    }
}
