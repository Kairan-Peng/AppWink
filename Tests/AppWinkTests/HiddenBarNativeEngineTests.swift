import AppKit
import XCTest
@testable import AppWinkRuntime

@MainActor
final class HiddenBarNativeEngineTests: XCTestCase {
    func testUsesBundleSectionsAndReleasesOnExpansion() async {
        var running = ["own": "own", "visible": "visible", "hidden": "hidden", "com.apple.test": "com.apple.test"]
        var allowed: [[String]] = []
        var released = 0
        let engine = HiddenBarNativeEngine(
            ownID: "own", sections: { .init(hidden: ["own", "hidden", "com.apple.test"], visible: ["visible"]) },
            runningOwners: { running }, canHide: { true },
            activate: { ids in
                allowed.append(ids)
                return HiddenBarVisibilityLease { released += 1 }
            }, changed: {}
        )
        engine.collapse()
        await settle(engine)
        XCTAssertTrue(engine.isCollapsed)
        XCTAssertEqual(allowed, [["com.apple.test", "own", "visible"]])
        running["newAgent"] = "newAgent"
        engine.runningAppsChanged()
        await settle(engine)
        XCTAssertEqual(allowed.last, ["com.apple.test", "newAgent", "own", "visible"])
        XCTAssertEqual(released, 1)
        engine.expand()
        XCTAssertFalse(engine.isCollapsed)
        XCTAssertEqual(released, 2)
    }

    func testHiddenParentExcludesNestedProcessesButKeepsIndependentLookalikes() async {
        let parent = "com.example.chat"
        let namesake = "com.example.chat.preview"
        var running = [
            parent: parent, "org.worker": parent, namesake: namesake,
            "com.apple.system-agent": "com.apple.system-agent", "own-helper": "own",
        ]
        var lists: [[String]] = []
        let engine = HiddenBarNativeEngine(
            ownID: "own", sections: { .init(hidden: [parent, "own", "com.apple.system-agent"], visible: [namesake]) },
            runningOwners: { running }, canHide: { true },
            activate: { ids in
                lists.append(ids)
                return HiddenBarVisibilityLease {}
            }, changed: {}
        )
        engine.collapse()
        await settle(engine)
        let visible = [namesake, "com.apple.system-agent", "own", "own-helper"].sorted()
        XCTAssertEqual(lists, [visible])
        running["com.example.chat.renderer"] = parent
        engine.runningAppsChanged()
        await settle(engine)
        XCTAssertEqual(lists, [visible])
        // A menu extra may outlive its outer app's process.
        running.removeValue(forKey: parent)
        engine.runningAppsChanged()
        await settle(engine)
        XCTAssertTrue(engine.isCollapsed)
        XCTAssertEqual(lists, [visible])
        running["a.helper"] = "another-app"
        engine.runningAppsChanged()
        await settle(engine)
        XCTAssertEqual(Set(lists.last ?? []), Set(visible + ["a.helper", "another-app"]))
    }

    func testAReassignedRawIDIsRemovedFromTheAllowListWithoutHidingItsOldSibling() async {
        var running = ["h": "h", "raw": "visible", "v-agent": "visible"]
        var lists: [[String]] = []
        let engine = HiddenBarNativeEngine(
            ownID: "own", sections: { .init(hidden: ["h"], visible: ["visible"]) }, runningOwners: { running }, canHide: { true },
            activate: { ids in
                lists.append(ids)
                return HiddenBarVisibilityLease {}
            }, changed: {}
        )
        engine.collapse()
        await settle(engine)
        XCTAssertEqual(Set(lists.last ?? []), ["raw", "v-agent", "visible", "own"])
        running["raw"] = "h"
        engine.runningAppsChanged()
        await settle(engine)
        XCTAssertEqual(Set(lists.last ?? []), ["v-agent", "visible", "own"])
    }

    func testExistingBackgroundOwnersAreExcludedAndNewIndependentOwnersAreVisible() async {
        var running = [
            "background-service": "background", "hidden-item": "hidden", "visible-item": "visible",
            "com.apple.agent": "com.apple.agent", "app-extension": "own",
        ]
        var lists: [Set<String>] = []
        let engine = HiddenBarNativeEngine(
            ownID: "own", sections: { .init(hidden: ["hidden"], visible: ["visible"]) },
            runningOwners: { running }, canHide: { true },
            activate: { ids in
                lists.append(Set(ids))
                return HiddenBarVisibilityLease {}
            }, changed: {}
        )
        engine.collapse()
        await settle(engine)
        let initiallyVisible: Set<String> = ["own", "app-extension", "com.apple.agent", "visible", "visible-item"]
        XCTAssertEqual(lists, [initiallyVisible])

        running["new-extra"] = "new-independent-app"
        running["new-background-helper"] = "background"
        running["new-hidden-helper"] = "hidden"
        engine.runningAppsChanged()
        await settle(engine)
        XCTAssertEqual(lists, [initiallyVisible, initiallyVisible.union(["new-extra", "new-independent-app"])])
    }

    func testRevealingDuringActivationInvalidatesLateHandle() async {
        var completion: CheckedContinuation<HiddenBarVisibilityLease?, Never>?
        var released = 0
        let engine = HiddenBarNativeEngine(
            ownID: "own", sections: { .init(hidden: ["hidden"], visible: []) }, runningOwners: { ["own": "own", "hidden": "hidden"] },
            canHide: { true }, activate: { _ in await withCheckedContinuation { completion = $0 } }, changed: {}
        )
        engine.collapse()
        for _ in 0..<80 where completion == nil { await Task.yield() }
        guard let completion else { return XCTFail("Activation did not begin") }
        engine.expand()
        completion.resume(returning: HiddenBarVisibilityLease { released += 1 })
        for _ in 0..<80 where released == 0 { await Task.yield() }
        XCTAssertEqual(released, 1)
        XCTAssertFalse(engine.isCollapsed)
    }

    func testUnknownLayoutOrDeniedActivationLeavesBarExpanded() async {
        var sections: HiddenBarNativeInventory.Sections?
        var calls = 0
        let engine = HiddenBarNativeEngine(
            ownID: "own", sections: { sections }, runningOwners: { ["own": "own", "hidden": "hidden"] },
            canHide: { true }, activate: { _ in calls += 1; return nil }, changed: {}
        )
        engine.collapse()
        await settle(engine)
        XCTAssertEqual(calls, 0)
        sections = .init(hidden: ["hidden"], visible: [])
        engine.collapse()
        await settle(engine)
        XCTAssertEqual(calls, 1)
        XCTAssertFalse(engine.isCollapsed)
    }

    private func settle(_ engine: HiddenBarNativeEngine) async {
        for _ in 0..<100 where engine.isChanging { await Task.yield() }
        XCTAssertFalse(engine.isChanging)
    }
}
