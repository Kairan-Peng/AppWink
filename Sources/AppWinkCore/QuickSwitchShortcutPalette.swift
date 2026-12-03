import Foundation

/// 为快速切换提供一组固定、可预测的默认快捷键分配规则。
public enum QuickSwitchShortcutPalette {
    public static let defaultModifiers: AppShortcutModifiers = [.option]

    /// 按数字、字母的键盘记忆顺序排列，便于用户形成稳定肌肉记忆。
    private static let orderedKeyCodes: [UInt16] = [
        18, 19, 20, 21, 23, 22, 26, 28, 25, 29, // 1...0
        12, 13, 14, 15, 17, 16, 32, 34, 31, 35, // Q...P
        0, 1, 2, 3, 5, 4, 38, 40, 37, // A...L
        6, 7, 8, 9, 11, 45, 46, // Z...M
        50, 27, 24, 33, 30, 42, 41, 39, 43, 47, 44, // ` - = [ ] \ ; ' , . /
    ]

    // Reserve common editing and session commands even when Carbon accepts the registration.
    private static let protectedKeys: [AppShortcutModifiers: Set<String>] = [
        .command: ["A", "C", "F", "G", "H", "M", "N", "O", "P", "Q", "S", "T", "V", "W", "X", "Z", ",", "`"],
        .control: ["A", "B", "C", "D", "E", "F", "H", "K", "N", "P", "U", "W", "Z"],
        [.command, .shift]: ["G", "Z", "Q", "3", "4", "5", "6"],
        [.command, .option]: ["D", "H", "M", "V", "W"],
        [.command, .control]: ["F", "Q"],
        [.command, .control, .shift]: ["3", "4"],
        [.command, .option, .shift]: ["Q"],
    ]

    public static func isConfigurable(keyCode: UInt16, modifiers: AppShortcutModifiers) -> Bool {
        modifiers.isValidHotkeySelection &&
            orderedKeyCodes.contains(keyCode) &&
            protectedKeys[modifiers]?.contains(AppShortcut.displayName(for: keyCode)) != true
    }

    /// 为叠层和列表排序提供稳定权重；不在调色板中的快捷键统一排到末尾。
    public static func sortRank(for shortcut: AppShortcut?) -> Int {
        guard let shortcut else {
            return Int.max
        }

        guard let index = orderedKeyCodes.firstIndex(of: shortcut.keyCode) else {
            return Int.max - 1
        }

        return index
    }
}
