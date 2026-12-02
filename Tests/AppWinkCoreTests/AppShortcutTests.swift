import Foundation
import XCTest
@testable import AppWinkCore

final class AppShortcutTests: XCTestCase {
    func testDisplayStringFormatsModifierOrderAndKeyName() {
        let shortcut = AppShortcut(keyCode: 8, modifiers: [.command, .shift])

        XCTAssertEqual(shortcut.displayString, "⇧⌘C")
    }

    func testDisplayStringFallsBackForUnknownKeyCode() {
        let shortcut = AppShortcut(keyCode: 999, modifiers: [.control])

        XCTAssertEqual(shortcut.displayString, "⌃Key 999")
    }

    func testPunctuationDisplay() {
        XCTAssertEqual(
            AppShortcut(keyCode: 50, modifiers: [.command]).displayString,
            "⌘`"
        )
        XCTAssertTrue(QuickSwitchShortcutPalette.isConfigurable(keyCode: 50, modifiers: .option))
        XCTAssertTrue(QuickSwitchShortcutPalette.isConfigurable(keyCode: 42, modifiers: .option))
    }

    func testModifierPolicyProtectsPlainTypingAndCommonSystemCommands() {
        for invalid: AppShortcutModifiers in [[], .shift, .init(rawValue: 17)] {
            XCTAssertFalse(invalid.isValidHotkeySelection)
            XCTAssertFalse(QuickSwitchShortcutPalette.isConfigurable(keyCode: 0, modifiers: invalid))
        }
        XCTAssertFalse(QuickSwitchShortcutPalette.isConfigurable(keyCode: 8, modifiers: .command)) // Copy
        XCTAssertFalse(QuickSwitchShortcutPalette.isConfigurable(keyCode: 12, modifiers: [.control, .command])) // Lock
        XCTAssertFalse(QuickSwitchShortcutPalette.isConfigurable(keyCode: 20, modifiers: [.shift, .command])) // Screenshot
        XCTAssertTrue(QuickSwitchShortcutPalette.isConfigurable(keyCode: 28, modifiers: .command))
        XCTAssertTrue(QuickSwitchShortcutPalette.isConfigurable(keyCode: 28, modifiers: .control))
        XCTAssertFalse(QuickSwitchShortcutPalette.isConfigurable(keyCode: 49, modifiers: .option))
    }

    func testPunctuationShortcutRoundTripsThroughPersistenceShape() throws {
        let shortcut = AppShortcut(keyCode: 41, modifiers: [.control, .command])

        let data = try JSONEncoder().encode(shortcut)

        XCTAssertEqual(try JSONDecoder().decode(AppShortcut.self, from: data), shortcut)
    }

    func testKeyboardHalvesMatchEveryConfigurableKeyForEveryModifierSelection() {
        let keys = QuickSwitchKeyboardLayout.Side.allCases.flatMap {
            QuickSwitchKeyboardLayout.rows(for: $0).flatMap { $0 }
        }
        for mask in UInt(0)..<16 {
            let modifiers = AppShortcutModifiers(rawValue: mask)
            let offered = keys.compactMap { key -> UInt16? in
                guard key.isConfigurable(with: modifiers), case let .main(code) = key.role else { return nil }
                return code
            }
            let configurable = (UInt16(0)...127).filter {
                QuickSwitchShortcutPalette.isConfigurable(keyCode: $0, modifiers: modifiers)
            }
            XCTAssertEqual(offered.sorted(), configurable, "Mask \(mask)")
        }
    }

    func testEdgeReferencesContinueFromTheOtherHalfWithoutAddingBindings() {
        for side in QuickSwitchKeyboardLayout.Side.allCases {
            let active = QuickSwitchKeyboardLayout.rows(for: side)
            let displayed = QuickSwitchKeyboardLayout.rowsWithEdgeReferences(for: side)
            XCTAssertEqual(displayed.last, active.last)
            for (row, caps) in zip(active.dropLast(), displayed.dropLast()) {
                let original = side == .left ? caps.prefix(row.count) : caps.suffix(row.count)
                let extra = side == .left ? caps.dropFirst(row.count) : caps.dropLast(row.count)
                XCTAssertEqual(Array(original), row)
                XCTAssertTrue(extra.allSatisfy { $0.role == .reference })
            }
        }
        let left = QuickSwitchKeyboardLayout.rowsWithEdgeReferences(for: .left)
        let right = QuickSwitchKeyboardLayout.rowsWithEdgeReferences(for: .right)
        XCTAssertEqual(left[4].suffix(3).first?.label, "N")
        XCTAssertEqual(right[4].prefix(3).last?.label, "B")
    }

    func testLeftAndRightRowsFollowThePhysicalKeySplit() {
        let left = QuickSwitchKeyboardLayout.rows(for: .left)
        let right = QuickSwitchKeyboardLayout.rows(for: .right)
        XCTAssertEqual(left[1].map(\.label), ["`", "1", "2", "3", "4", "5"])
        XCTAssertEqual(right[1].map(\.label), ["6", "7", "8", "9", "0", "-", "=", "delete"])
        XCTAssertEqual(left[2...4].compactMap { $0.last?.label }, ["T", "G", "B"])
        XCTAssertEqual(right[2...4].compactMap { $0.first?.label }, ["Y", "H", "N"])
        let symbols: [AppShortcutModifiers: String] = [.option: "⌥", .command: "⌘", .control: "⌃", .shift: "⇧"]
        for rows in [left, right] {
            var labels: [AppShortcutModifiers: String] = [:]
            for key in rows.joined() {
                if case let .modifier(value) = key.role {
                    labels[value] = key.label
                }
            }
            XCTAssertEqual(labels, symbols)
        }
    }
}
