import AppWinkCore

struct HelpFeatureNote: Equatable {
    let titleKey: LocalizationKey
    let bodyKey: LocalizationKey
}

enum AppHelpContent {
    static let hotkeyUsageKeys: [LocalizationKey] = [
        .helpHotkeyUsageNotConfigured,
        .helpHotkeyUsageChooseTarget,
        .helpHotkeyUsageRecordShortcut,
        .helpHotkeyUsageApplicationToggle,
        .helpHotkeyUsageFinderNewTab,
        .helpHotkeyUsageFileSystemDefault,
        .helpHotkeyUsageSelectedApplication,
        .helpHotkeyUsageQuickSwitch,
    ]

    static func featureNotes(hiddenBarSupported: Bool) -> [HelpFeatureNote] {
        ToolboxToggleKind.allCases.map { kind in
            HelpFeatureNote(
                titleKey: kind.presentation.titleKey,
                bodyKey: kind.summaryKey(hiddenBarSupported: hiddenBarSupported)
            )
        }
    }
}
