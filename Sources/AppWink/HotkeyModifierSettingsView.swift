import AppKit
import AppWinkCore
import SwiftUI

struct HotkeyModifierSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var localizationManager: LocalizationManager
    @StateObject private var recorder = HotkeyModifierRecorder()

    static func accessibilitySummary(for selection: AppShortcutModifiers) -> String {
        let names: [(AppShortcutModifiers, String)] = [
            (.control, "Control"), (.option, "Option"), (.shift, "Shift"), (.command, "Command"),
        ]
        return names.compactMap { selection.contains($0.0) ? $0.1 : nil }.joined(separator: ", ")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SettingsDesignTokens.Space.sixteen) {
                VStack(spacing: 0) {
                    HStack(spacing: SettingsDesignTokens.Space.twelve) {
                        modifierSummary(.hotkeyModifiersEffective, modifiers: model.hotkeyModifiers)
                        recordingButton
                    }
                    .settingsListRowSurface()
                    if recorder.isRecording {
                        SettingsListSeparator()
                        HStack(spacing: SettingsDesignTokens.Space.twelve) {
                            modifierSummary(.hotkeyModifiersRecorded, modifiers: recorder.draft)
                            Button(localized(.cancel), action: recorder.cancel)
                                .controlSize(.small)
                        }
                        .settingsListRowSurface()
                    }
                }
                .background(SettingsListPanelBackground(cornerRadius: SettingsDesignTokens.SettingsList.containerRadius))

                VStack(alignment: .leading, spacing: SettingsDesignTokens.Space.eight) {
                    Text(localized(.hotkeyModifiersInstructions))
                    Text(localized(.hotkeyModifierRule))
                    if model.configuration.bindings.contains(where: { $0.isEnabled && model.hasUnavailableShortcut($0) }) {
                        Text(localized(.hotkeyBindingsNeedReview))
                            .foregroundStyle(.orange)
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, SettingsDesignTokens.SettingsWindow.sectionContentTopPadding)
            .padding(.bottom, SettingsDesignTokens.Window.edgePadding)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onDisappear { recorder.cancel() }
    }

    private var recordingButton: some View {
        let isRecording = recorder.isRecording
        let canActivate = !isRecording || recorder.draft.isValidHotkeySelection
        let label = localized(isRecording ? .hotkeyModifiersFinish : .hotkeyModifiersStart)
        return Button {
            if isRecording {
                recorder.finish()
            } else {
                startRecording()
            }
        } label: {
            Image(systemName: isRecording ? "stop.circle" : "record.circle")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(canActivate ? Color.red : Color.secondary)
                .frame(width: SettingsDesignTokens.Space.twentyEight, height: SettingsDesignTokens.Space.twentyEight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(isRecording ? .defaultAction : nil)
        .disabled(!canActivate)
        .accessibilityLabel(Text(label))
        .help(label)
    }

    private func modifierSummary(_ title: LocalizationKey, modifiers: AppShortcutModifiers) -> some View {
        HStack {
            Text(localized(title))
                .font(.body.weight(.semibold))
            Spacer()
            if modifiers.isEmpty {
                Text(localized(.hotkeyModifiersWaiting))
                    .foregroundStyle(.secondary)
            } else {
                Text(verbatim: modifiers.displayString)
                    .font(.title3.weight(.semibold))
            }
        }
        .accessibilityRepresentation {
            let value = modifiers.isEmpty ? localized(.hotkeyModifiersWaiting) : Self.accessibilitySummary(for: modifiers)
            Text(verbatim: "\(localized(title))  \(value)")
        }
    }

    private func startRecording() {
        guard let window = NSApp.windows.first(where: {
            $0.identifier?.rawValue == AppWindowChromeIdentifier.settings ||
                $0.toolbar?.identifier == AppWindowChromeIdentifier.settings
        }) else { return }
        recorder.start(model: model, window: window)
    }

    private func localized(_ key: LocalizationKey) -> String {
        localizationManager.string(for: key)
    }
}
