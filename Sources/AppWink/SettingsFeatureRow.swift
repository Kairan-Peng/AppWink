import AppWinkCore
import SwiftUI

struct SettingsFeatureRow: View {
    @EnvironmentObject private var localizationManager: LocalizationManager

    let titleKey: LocalizationKey
    let systemImage: String
    let value: String
    var spokenValue: String?
    var valueColor: Color = .secondary
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: SettingsDesignTokens.Space.sixteen) {
                SettingsListRowIcon(systemImage: systemImage)

                Text(localized(titleKey))
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(1)

                Spacer(minLength: SettingsDesignTokens.Space.sixteen)

                HStack(spacing: SettingsDesignTokens.Space.four) {
                    statusText
                        .layoutPriority(1)

                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .settingsInteractiveListRowSurface()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(localized(titleKey)))
        .accessibilityValue(Text(spokenValue ?? value))
        .accessibilityHint(Text(localized(.settingsFeatureOpenHint)))
    }

    private var statusText: some View {
        Text(value)
            .font(.callout)
            .foregroundStyle(valueColor)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
    }

    private func localized(_ key: LocalizationKey) -> String {
        localizationManager.string(for: key)
    }
}
