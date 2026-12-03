import AppKit
import AppWinkCore
import XCTest
@testable import AppWinkRuntime

@MainActor
final class ShortcutRecorderFieldTests: XCTestCase {
    func testDefaultModeStillRecordsOptionLetter() throws {
        let recorder = RecorderTextField()

        recorder.keyDown(with: try makeKeyEvent(keyCode: 0, modifiers: []))

        XCTAssertEqual(recorder.currentShortcut, AppShortcut(keyCode: 0, modifiers: [.option]))
    }

    func testRecorderUsesSharedSelectionForBareKeyAndMatchingChord() throws {
        let recorder = RecorderTextField()
        recorder.hotkeyModifiers = [.option, .control]
        recorder.keyDown(with: try makeKeyEvent(keyCode: 0, modifiers: []))
        XCTAssertEqual(recorder.currentShortcut, AppShortcut(keyCode: 0, modifiers: [.option, .control]))
        recorder.keyDown(with: try makeKeyEvent(keyCode: 1, modifiers: [.option, .control]))
        XCTAssertEqual(recorder.currentShortcut, AppShortcut(keyCode: 1, modifiers: [.option, .control]))
        recorder.refreshDisplay()
        XCTAssertEqual(recorder.stringValue, "S")
    }

    func testRecorderRejectsDifferentModifiersAndProtectedKeysWithoutChangingBinding() throws {
        let recorder = RecorderTextField()
        recorder.hotkeyModifiers = .command
        let existing = AppShortcut(keyCode: 28, modifiers: .command)
        recorder.currentShortcut = existing
        var rejected = 0
        recorder.onUnavailableKey = { rejected += 1 }
        recorder.keyDown(with: try makeKeyEvent(keyCode: 40, modifiers: [.option]))
        recorder.keyDown(with: try makeKeyEvent(keyCode: 8, modifiers: []))
        XCTAssertEqual(recorder.currentShortcut, existing)
        XCTAssertEqual(rejected, 2)
    }

    func testRecorderRejectsFunctionKeyChords() throws {
        let recorder = RecorderTextField()
        let original = AppShortcut(keyCode: 0, modifiers: .option)
        recorder.currentShortcut = original
        var rejected = 0
        recorder.onUnavailableKey = { rejected += 1 }

        recorder.keyDown(with: try makeKeyEvent(keyCode: 14, modifiers: [.function]))
        recorder.keyDown(with: try makeKeyEvent(keyCode: 14, modifiers: [.function, .option]))

        XCTAssertEqual(recorder.currentShortcut, original)
        XCTAssertEqual(rejected, 2)
    }

    func testRecorderAcceptsPunctuationWithoutAdditionalSetup() throws {
        let recorder = RecorderTextField()
        let punctuationKeyCodes: [UInt16] = [50, 27, 24, 33, 30, 41, 39, 43, 47, 44, 42]
        for keyCode in punctuationKeyCodes {
            recorder.keyDown(with: try makeKeyEvent(keyCode: keyCode, modifiers: []))
            XCTAssertEqual(recorder.currentShortcut, AppShortcut(keyCode: keyCode, modifiers: .option))
        }
    }

    func testRecorderClearsHoverAppearanceWhenRemovedFromWindow() {
        let recorder = RecorderTextField(frame: NSRect(x: 0, y: 0, width: 88, height: 38))
        recorder.layoutSubtreeIfNeeded()

        recorder.mouseEntered(with: makeMouseTrackingEvent())
        XCTAssertEqual(recorder.currentHoverStateForTesting, true)

        recorder.viewDidMoveToWindow()

        XCTAssertEqual(recorder.currentHoverStateForTesting, false)
    }

    func testRecorderReportsRecordingLifecycle() {
        let recorder = RecorderTextField(frame: NSRect(x: 0, y: 0, width: 88, height: 38))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        var states: [Bool] = []
        recorder.recordingStateDidChange = { states.append($0) }
        window.contentView = recorder

        XCTAssertTrue(window.makeFirstResponder(recorder))
        XCTAssertTrue(window.makeFirstResponder(nil))
        XCTAssertEqual(states, [true, false])
    }

    func testRecorderEndsRecordingWhenWindowResignsKey() async {
        let recorder = RecorderTextField(frame: NSRect(x: 0, y: 0, width: 88, height: 38))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        var states: [Bool] = []
        recorder.recordingStateDidChange = { states.append($0) }
        window.contentView = recorder
        XCTAssertTrue(window.makeFirstResponder(recorder))

        NotificationCenter.default.post(
            name: NSWindow.didResignKeyNotification,
            object: window
        )
        await Task.yield()

        XCTAssertEqual(states, [true, false])
    }

    private func makeMouseTrackingEvent() -> NSEvent {
        NSEvent.enterExitEvent(
            with: .mouseEntered,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            trackingNumber: 0,
            userData: nil
        )!
    }

    private func makeKeyEvent(
        keyCode: UInt16,
        modifiers: NSEvent.ModifierFlags
    ) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: modifiers,
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                characters: "",
                charactersIgnoringModifiers: "",
                isARepeat: false,
                keyCode: keyCode
            )
        )
    }
}
