import AppKit

@MainActor
protocol HiddenBarLegacyItem: AnyObject {
    var length: CGFloat { get set }
    var legacyMenuBarOrigin: CGPoint? { get }
}

extension NSStatusItem: HiddenBarLegacyItem {
    var legacyMenuBarOrigin: CGPoint? { button?.window?.frame.origin }
}

/// Single-divider displacement used through macOS 26. The controller owns item creation and autosave names.
/// Reference: https://github.com/consolelabs/hidden/blob/v1.13.4/hidden/Features/StatusBar/Engine/LegacyLengthEngine.swift
@MainActor
struct HiddenBarLegacyEngine {
    enum Arrangement {
        case pending
        case reversed
        case valid
    }

    nonisolated static let expandedLength: CGFloat = 20

    private let divider: any HiddenBarLegacyItem
    private let arrow: any HiddenBarLegacyItem
    private let screenWidths: () -> [CGFloat]
    private let leftToRight: () -> Bool

    init(divider: any HiddenBarLegacyItem, arrow: any HiddenBarLegacyItem,
         screenWidths: @escaping () -> [CGFloat] = { NSScreen.screens.map(\.frame.width) },
         leftToRight: @escaping () -> Bool = { NSApplication.shared.userInterfaceLayoutDirection == .leftToRight }) {
        self.divider = divider
        self.arrow = arrow
        self.screenWidths = screenWidths
        self.leftToRight = leftToRight
    }

    var arrangement: Arrangement {
        // AppKit initially reports (0, 0) for unplaced status items. Wait until
        // their order is known before widening a divider that might hide its own arrow.
        guard let dividerOrigin = divider.legacyMenuBarOrigin, let arrowOrigin = arrow.legacyMenuBarOrigin,
              dividerOrigin != .zero, arrowOrigin != .zero, dividerOrigin.x != arrowOrigin.x else { return .pending }
        let dividerIsLeft = dividerOrigin.x < arrowOrigin.x
        return dividerIsLeft == leftToRight() ? .valid : .reversed
    }

    var isCollapsed: Bool { divider.length > Self.expandedLength }

    nonisolated static func collapsedLength(for widths: [CGFloat]) -> CGFloat {
        let widest = widths.filter { $0.isFinite && $0 > 0 }.max() ?? 1728
        return min(10_000, max(500, widest * 2))
    }

    @discardableResult
    func collapse() -> Bool {
        guard arrangement == .valid else {
            expand()
            return false
        }
        divider.length = Self.collapsedLength(for: screenWidths())
        return true
    }

    func expand() {
        divider.length = Self.expandedLength
    }

    func invalidateLayout() {
        if isCollapsed { divider.length = Self.collapsedLength(for: screenWidths()) }
    }
}
