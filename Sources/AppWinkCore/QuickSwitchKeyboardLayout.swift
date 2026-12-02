import Foundation

/// The physical ANSI key positions shown by the left and right Option gestures.
public enum QuickSwitchKeyboardLayout {
    public enum Side: CaseIterable, Sendable {
        case left
        case right
    }

    public struct Key: Identifiable, Equatable, Sendable {
        public enum Role: Equatable, Sendable {
            case main(UInt16)
            case modifier(AppShortcutModifiers)
            case reference
        }

        public let label: String
        public let widthUnits: Double
        public let role: Role
        public var id: String { label }

        public func isConfigurable(with modifiers: AppShortcutModifiers) -> Bool {
            guard case let .main(code) = role else { return false }
            return QuickSwitchShortcutPalette.isConfigurable(keyCode: code, modifiers: modifiers)
        }
    }

    public static func rows(for side: Side) -> [[Key]] {
        switch side {
        case .left: leftRows
        case .right: rightRows
        }
    }

    /// The next few physical keys continue into the fade as unbound reference caps.
    public static func rowsWithEdgeReferences(for side: Side) -> [[Key]] {
        zip(leftRows, rightRows).map { left, right in
            // Both halves end at the same space bar.
            if left.last?.label == "space" { return side == .left ? left : right }
            switch side {
            case .left:
                return left + right.prefix(3).map { reference($0.label, $0.widthUnits) }
            case .right:
                return left.suffix(3).map { reference($0.label, $0.widthUnits) } + right
            }
        }
    }

    private static let leftRows: [[Key]] = [
        [reference("esc", 1.25)] + (1...5).map { reference("F\($0)") },
        [50, 18, 19, 20, 21, 23].map(mainKey),  // ` 1 2 3 4 5
        [reference("tab", 1.5)] + [12, 13, 14, 15, 17].map(mainKey),
        [reference("caps lock", 1.75)] + [0, 1, 2, 3, 5].map(mainKey),
        [modifier(.shift, 2.25)] + [6, 7, 8, 9, 11].map(mainKey),
        [reference("fn"), modifier(.control), modifier(.option),
         modifier(.command, 1.25), reference("space", 3)],
    ]

    private static let rightRows: [[Key]] = [
        (6...12).map { reference("F\($0)") },
        [22, 26, 28, 25, 29, 27, 24].map(mainKey) + [reference("delete", 1.5)],
        [16, 32, 34, 31, 35, 33, 30, 42].map(mainKey),
        [4, 38, 40, 37, 41, 39].map(mainKey) + [reference("return", 2.25)],
        [45, 46, 43, 47, 44].map(mainKey) + [modifier(.shift, 2.75)],
        [reference("space", 3), modifier(.command, 1.25),
         modifier(.option), modifier(.control)],
    ]

    private static func mainKey(_ code: UInt16) -> Key {
        Key(label: AppShortcut.displayName(for: code), widthUnits: 1, role: .main(code))
    }

    private static func modifier(_ value: AppShortcutModifiers, _ width: Double = 1) -> Key {
        Key(label: value.displayString, widthUnits: width, role: .modifier(value))
    }

    private static func reference(_ label: String, _ width: Double = 1) -> Key {
        Key(label: label, widthUnits: width, role: .reference)
    }
}
