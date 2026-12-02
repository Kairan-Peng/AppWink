import AppKit
import SwiftUI
import AppWinkCore

private typealias QuickSwitchTokens = SettingsDesignTokens.QuickSwitch

enum QuickSwitchOverlayLegacyStyle {
    enum BoundLabelShadowBase: Equatable {
        case white
        case black

        var color: Color {
            switch self {
            case .white:
                return .white
            case .black:
                return .black
            }
        }
    }

    static let panelCornerRadius: CGFloat = 34
    static let panelStrokeOpacity: Double = 0.40
    static let panelShadowOpacity: Double = 0.10
    static let panelShadowRadius: CGFloat = 30
    static let panelShadowY: CGFloat = 18

    static let keyCornerRadius: CGFloat = 18
    static let boundKeyShadowOpacity: Double = 0.10
    static let boundKeyShadowRadius: CGFloat = 18
    static let boundKeyShadowY: CGFloat = 10
    static let boundKeyGradientStartOpacity: Double = 0.48
    static let boundKeyGradientEndOpacity: Double = 0.24
    static let referenceKeyMaterialOpacity: Double = 0.32
    static let referenceKeyStrokeOpacity: Double = 0.07
    static let shortcutKeyStrokeOpacity: Double = 0.28
    static let boundKeyStrokeOpacity: Double = 0.46

    static let shortcutLabelOpacity: Double = 0.82
    static let boundLabelOpacity: Double = 0.95
    static let boundLabelPrimaryShadowOpacity: Double = 1.00
    static let boundLabelSecondaryShadowOpacity: Double = 0.32
    static let boundLabelTertiaryShadowOpacity: Double = 0.96

    static func boundLabelShadowBase(for colorScheme: ColorScheme) -> BoundLabelShadowBase {
        colorScheme == .dark ? .black : .white
    }
}

/// Displays registered targets on the half of the keyboard selected by the Option gesture.
struct QuickSwitchOverlayView: View {
    let side: QuickSwitchKeyboardLayout.Side
    let modifiers: AppShortcutModifiers
    let bindings: [HotkeyBinding]
    let targetPresentation: (HotkeyBinding) -> HotkeyTargetPresentation

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                overlayCard
                    .scaleEffect(scaleFactor(for: geometry.size), anchor: .center)
            }
            .padding(QuickSwitchTokens.viewportPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var overlayCard: some View {
        VStack(alignment: .leading, spacing: QuickSwitchTokens.titleSpacing) {
            Text(AppBrand.displayName)
                .font(.system(size: QuickSwitchTokens.titleFontSize, weight: .medium, design: .rounded))
                .foregroundStyle(Color.secondary.opacity(0.72))
                .frame(width: visibleKeyboardWidth, alignment: .center)

            keyboardRows
        }
        .padding(QuickSwitchTokens.panelPadding)
        .background(.ultraThinMaterial, in: panelShape)
        .overlay(
            panelShape.strokeBorder(
                .white.opacity(QuickSwitchOverlayLegacyStyle.panelStrokeOpacity),
                lineWidth: 1
            )
        )
        .shadow(
            color: .black.opacity(QuickSwitchOverlayLegacyStyle.panelShadowOpacity),
            radius: QuickSwitchOverlayLegacyStyle.panelShadowRadius,
            y: QuickSwitchOverlayLegacyStyle.panelShadowY
        )
    }

    private var panelShape: RoundedRectangle {
        RoundedRectangle(
            cornerRadius: QuickSwitchOverlayLegacyStyle.panelCornerRadius,
            style: .continuous
        )
    }

    private var keyboardRows: some View {
        let bindingsByKeyCode = bindings.reduce(into: [UInt16: HotkeyBinding]()) { result, binding in
            if let shortcut = binding.shortcut, shortcut.modifiers == modifiers {
                result[shortcut.keyCode] = binding
            }
        }
        return VStack(alignment: side == .left ? .leading : .trailing, spacing: QuickSwitchTokens.rowSpacing) {
            ForEach(Array(QuickSwitchKeyboardLayout.rowsWithEdgeReferences(for: side).enumerated()), id: \.offset) { rowIndex, row in
                HStack(spacing: QuickSwitchTokens.keySpacing) {
                    ForEach(row) { key in
                        QuickSwitchOverlayKeyView(
                            key: key,
                            modifiers: modifiers,
                            binding: binding(for: key, in: bindingsByKeyCode),
                            targetPresentation: targetPresentation,
                            width: keyWidth(for: key.widthUnits) + (key.label == "space" ? visibleKeyboardWidth - rowWidth(for: row) : 0),
                            height: rowHeight(for: rowIndex))
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
                .frame(width: visibleKeyboardWidth, alignment: side == .left ? .leading : .trailing)
            }
        }
        .compositingGroup()
        .mask(keyboardFadeMask)
    }

    private var keyboardFadeMask: LinearGradient {
        // Match the original half-key fade and keep every assignable key fully visible.
        let span = QuickSwitchTokens.keyUnitWidth / 2 / visibleKeyboardWidth
        let start = 1 - span
        return LinearGradient(
            stops: [
                .init(color: .white, location: 0),
                .init(color: .white, location: start),
                .init(color: .white.opacity(QuickSwitchTokens.fadeDimOpacity),
                      location: start + span * QuickSwitchTokens.fadeMidpointProgress),
                .init(color: .clear, location: 1),
            ],
            startPoint: side == .left ? .leading : .trailing,
            endPoint: side == .left ? .trailing : .leading)
    }

    private var rows: [[QuickSwitchKeyboardLayout.Key]] {
        QuickSwitchKeyboardLayout.rows(for: side)
    }

    private var visibleKeyboardWidth: CGFloat {
        (rows.map { rowWidth(for: $0) }.max() ?? 0) + QuickSwitchTokens.keySpacing + QuickSwitchTokens.keyUnitWidth
    }

    private var contentWidth: CGFloat {
        visibleKeyboardWidth + QuickSwitchTokens.panelPadding * 2
    }

    private var contentHeight: CGFloat {
        let verticalSpacing = QuickSwitchTokens.rowSpacing * CGFloat(max(rows.count - 1, 0))
        let titleBlockHeight = QuickSwitchTokens.titleFontSize + QuickSwitchTokens.titleSpacing
        let rowHeights = rows.indices.reduce(CGFloat.zero) { $0 + rowHeight(for: $1) }
        return (QuickSwitchTokens.panelPadding * 2) + titleBlockHeight + rowHeights + verticalSpacing
    }

    private func binding(for key: QuickSwitchKeyboardLayout.Key, in bindings: [UInt16: HotkeyBinding]) -> HotkeyBinding? {
        guard case let .main(code) = key.role, key.isConfigurable(with: modifiers) else { return nil }
        return bindings[code]
    }

    private func keyWidth(for widthUnits: Double) -> CGFloat {
        let units = CGFloat(widthUnits)
        return (units * QuickSwitchTokens.keyUnitWidth) + (max(0, units - 1) * QuickSwitchTokens.keySpacing)
    }

    private func rowHeight(for rowIndex: Int) -> CGFloat {
        rowIndex == 0 ? QuickSwitchTokens.compactReferenceRowHeight : QuickSwitchTokens.keyHeight
    }

    private func rowWidth(for row: [QuickSwitchKeyboardLayout.Key]) -> CGFloat {
        let content = row.reduce(CGFloat.zero) { partialResult, key in
            partialResult + keyWidth(for: key.widthUnits)
        }

        let spacing = CGFloat(max(0, row.count - 1)) * QuickSwitchTokens.keySpacing
        return content + spacing
    }

    /// 大屏保持原始尺寸，小屏按比例缩放，避免覆盖层超出屏幕。
    private func scaleFactor(for availableSize: CGSize) -> CGFloat {
        let horizontal = (availableSize.width - QuickSwitchTokens.viewportPadding * 2) / max(contentWidth, 1)
        let vertical = (availableSize.height - QuickSwitchTokens.viewportPadding * 2) / max(contentHeight, 1)
        return max(0, min(1, horizontal, vertical))
    }
}

private struct QuickSwitchOverlayKeyView: View {
    @Environment(\.colorScheme) private var colorScheme

    let key: QuickSwitchKeyboardLayout.Key
    let modifiers: AppShortcutModifiers
    let binding: HotkeyBinding?
    let targetPresentation: (HotkeyBinding) -> HotkeyTargetPresentation
    let width: CGFloat
    let height: CGFloat

    private var isReferenceKey: Bool {
        !key.isConfigurable(with: modifiers)
    }

    private var isSelectedModifier: Bool {
        guard case let .modifier(value) = key.role else { return false }
        return modifiers.contains(value)
    }

    private var hasBinding: Bool { binding != nil }

    private var keyShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: QuickSwitchOverlayLegacyStyle.keyCornerRadius, style: .continuous)
    }

    var body: some View {
        ZStack {
            if let binding {
                bindingContent(binding)
            } else if isReferenceKey {
                referenceKeyContent
            } else {
                shortcutPlaceholder
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .background(keyBackground, in: keyShape)
        .overlay(keyShape.strokeBorder(keyBorderColor, lineWidth: isSelectedModifier ? 2 : 1))
        .shadow(
            color: hasBinding
                ? .black.opacity(QuickSwitchOverlayLegacyStyle.boundKeyShadowOpacity)
                : .clear,
            radius: QuickSwitchOverlayLegacyStyle.boundKeyShadowRadius,
            y: QuickSwitchOverlayLegacyStyle.boundKeyShadowY
        )
    }

    private var referenceKeyContent: some View {
        Text(key.label)
            .font(.system(size: QuickSwitchTokens.standardReferenceFontSize, weight: isSelectedModifier ? .bold : .semibold, design: .rounded))
            .foregroundStyle(isSelectedModifier ? Color.primary : Color.secondary.opacity(0.66))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: key.label == "space" ? .bottom : .bottomLeading)
    }

    private var keyBackground: AnyShapeStyle {
        if isSelectedModifier {
            return AnyShapeStyle(Color.accentColor.opacity(0.25))
        }

        if hasBinding {
            return AnyShapeStyle(
                LinearGradient(
                    colors: [
                        Color.white.opacity(QuickSwitchOverlayLegacyStyle.boundKeyGradientStartOpacity),
                        Color.white.opacity(QuickSwitchOverlayLegacyStyle.boundKeyGradientEndOpacity),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing))
        }

        if isReferenceKey {
            return AnyShapeStyle(.ultraThinMaterial.opacity(QuickSwitchOverlayLegacyStyle.referenceKeyMaterialOpacity))
        }

        return AnyShapeStyle(.thinMaterial)
    }

    private var keyBorderColor: Color {
        if isSelectedModifier { return .accentColor }

        if hasBinding {
            return .white.opacity(QuickSwitchOverlayLegacyStyle.boundKeyStrokeOpacity)
        }

        return .white.opacity(isReferenceKey
            ? QuickSwitchOverlayLegacyStyle.referenceKeyStrokeOpacity
            : QuickSwitchOverlayLegacyStyle.shortcutKeyStrokeOpacity)
    }

    private var shortcutPlaceholder: some View {
        Text(key.label)
            .font(.system(size: QuickSwitchTokens.shortcutLabelFontSize, weight: .semibold, design: .rounded))
            .foregroundStyle(.primary.opacity(QuickSwitchOverlayLegacyStyle.shortcutLabelOpacity))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    private var boundLabelShadowColor: Color {
        QuickSwitchOverlayLegacyStyle.boundLabelShadowBase(for: colorScheme).color
    }

    private func bindingContent(_ binding: HotkeyBinding) -> some View {
        ZStack(alignment: .topLeading) {
            overlayIcon(for: binding)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .scaleEffect(1.06)
                .shadow(color: .black.opacity(0.12), radius: 12, y: 6)

            Text(key.label)
                .font(.system(size: QuickSwitchTokens.boundLabelFontSize, weight: .bold, design: .rounded))
                .foregroundStyle(.primary.opacity(QuickSwitchOverlayLegacyStyle.boundLabelOpacity))
                .shadow(
                    color: boundLabelShadowColor.opacity(QuickSwitchOverlayLegacyStyle.boundLabelPrimaryShadowOpacity),
                    radius: 14.4,
                    y: 0
                )
                .shadow(
                    color: boundLabelShadowColor.opacity(QuickSwitchOverlayLegacyStyle.boundLabelSecondaryShadowOpacity),
                    radius: 14.4,
                    y: 0
                )
                .shadow(
                    color: boundLabelShadowColor.opacity(QuickSwitchOverlayLegacyStyle.boundLabelTertiaryShadowOpacity),
                    radius: 3.2,
                    y: 0
                )
                .padding(.top, 7)
                .padding(.leading, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    /// 绑定键帽优先展示安全作用域内已物化的目标图标。
    private func overlayIcon(for binding: HotkeyBinding) -> some View {
        let presentation = targetPresentation(binding)
        Group {
            if let image = presentation.targetImage {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: presentation.fallbackSymbolName)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(.secondary)
            }
        }
        .clipShape(keyShape)
    }
}
