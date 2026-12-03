import AppKit
import AppWinkCore
import Carbon
import IOKit.hidsystem
import XCTest
@testable import AppWinkRuntime

@MainActor
final class OptionKeyHoldControllerTests: XCTestCase {
    func testPhysicalSideChangesAndReleases() async throws {
        var reveals: [QuickSwitchKeyboardLayout.Side] = []
        var dismissals = 0
        let controller = OptionKeyHoldController(
            revealDelay: { 0 }, allowsGlobalKeyMonitoring: { false }, isOverlayAvailable: { true },
            onReveal: { reveals.append($0) }, onDismiss: { dismissals += 1 })
        controller.start()
        defer { controller.stop() }
        let left = NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICELALTKEYMASK))
        let right = NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICERALTKEYMASK))

        controller.handleFlagsChanged(keyCode: UInt16(kVK_Option), flags: [.option, left])
        try await Task.sleep(for: .milliseconds(15))
        XCTAssertEqual(reveals, [.left])
        controller.handleFlagsChanged(keyCode: UInt16(kVK_RightOption), flags: [.option, left, right])
        XCTAssertEqual(dismissals, 1)
        controller.handleFlagsChanged(keyCode: UInt16(kVK_Option), flags: [.option, right])
        try await Task.sleep(for: .milliseconds(15))
        XCTAssertEqual(reveals, [.left, .right])
        controller.handleFlagsChanged(keyCode: UInt16(kVK_RightOption), flags: [])
        XCTAssertEqual(dismissals, 2)
    }

    func testAggregateFlagsRespectDelaySuppressionAndStop() async throws {
        var reveals: [QuickSwitchKeyboardLayout.Side] = []
        let controller = OptionKeyHoldController(
            revealDelay: { 0 }, allowsGlobalKeyMonitoring: { false }, isOverlayAvailable: { true },
            onReveal: { reveals.append($0) }, onDismiss: {})
        controller.start()
        let left = UInt16(kVK_Option)
        let right = UInt16(kVK_RightOption)
        controller.handleFlagsChanged(keyCode: right, flags: .option)
        controller.handleFlagsChanged(keyCode: right, flags: [])
        controller.handleFlagsChanged(keyCode: left, flags: .option)
        controller.suppressOverlayUntilModifierReset()
        controller.handleFlagsChanged(keyCode: UInt16(kVK_Shift), flags: [.option, .shift])
        controller.handleFlagsChanged(keyCode: UInt16(kVK_Shift), flags: .option)
        try await Task.sleep(for: .milliseconds(15))
        XCTAssertTrue(reveals.isEmpty)

        controller.handleFlagsChanged(keyCode: left, flags: [])
        controller.handleFlagsChanged(keyCode: right, flags: .option)
        try await Task.sleep(for: .milliseconds(15))
        XCTAssertEqual(reveals, [.right])
        controller.handleFlagsChanged(keyCode: right, flags: [])
        controller.handleFlagsChanged(keyCode: left, flags: .option)
        controller.stop()
        try await Task.sleep(for: .milliseconds(15))
        XCTAssertEqual(reveals, [.right])
    }
}
