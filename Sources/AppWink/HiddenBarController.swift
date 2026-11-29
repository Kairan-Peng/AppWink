import AppKit
import HiddenBarNative

enum HiddenBarAvailability {
    static let usesNative = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
    private static let nativeAvailable = usesNative && HBNativeVisibilityIsAvailable()

    static func isSupported(
        majorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
        nativeAvailable: Bool? = nil
    ) -> Bool {
        majorVersion < 27 || (nativeAvailable ?? Self.nativeAvailable)
    }
}

enum HiddenBarPresentationMetrics {
    static let collapsedArrowSystemName = "chevron.left"
    static let expandedArrowSystemName = "chevron.right"
    static let settingsRowIconSystemName = collapsedArrowSystemName
    static let boundaryAccessibilityDescription = "Hidden Bar managed area starts here"
    static let boundaryImageSize = NSSize(width: 8, height: 18)
    static let boundaryLineRect = NSRect(x: 3, y: 2.5, width: 2, height: 13)
}

struct HiddenBarBoundaryMarkerPresentation {
    let image: NSImage
    let isEnabled: Bool
    let appearsDisabled: Bool
    let contentTintColor: NSColor?

    static func make() -> HiddenBarBoundaryMarkerPresentation {
        let image = NSImage(size: HiddenBarPresentationMetrics.boundaryImageSize)
        image.lockFocus()
        NSColor.black.setFill()
        NSBezierPath(
            roundedRect: HiddenBarPresentationMetrics.boundaryLineRect,
            xRadius: HiddenBarPresentationMetrics.boundaryLineRect.width / 2,
            yRadius: HiddenBarPresentationMetrics.boundaryLineRect.width / 2
        ).fill()
        image.unlockFocus()
        image.isTemplate = true
        image.accessibilityDescription = HiddenBarPresentationMetrics.boundaryAccessibilityDescription

        return HiddenBarBoundaryMarkerPresentation(
            image: image,
            isEnabled: true,
            appearsDisabled: false,
            contentTintColor: nil
        )
    }
}

@MainActor
final class HiddenBarController: NSObject {
    private let supported: Bool
    private let usesNative: Bool
    private(set) var arrowItem: NSStatusItem?
    private(set) var dividerItem: NSStatusItem?
    private var engine: HiddenBarLegacyEngine?
    private var native: HiddenBarNativeEngine?
    private var activity: HiddenBarNativeActivity?
    private var runningApps: NSKeyValueObservation?
    private var pendingCollapse: Task<Void, Never>?

    init(majorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion, nativeAvailable: Bool? = nil) {
        supported = HiddenBarAvailability.isSupported(majorVersion: majorVersion, nativeAvailable: nativeAvailable)
        usesNative = majorVersion >= 27
        super.init()
    }

    func setEnabled(_ enabled: Bool) {
        guard supported, enabled else {
            teardown()
            return
        }
        guard arrowItem == nil else { return }
        let arrow = NSStatusBar.system.statusItem(withLength: 18)
        let placement = "com.kairanpeng.appwink.hidden-bar.arrow" + (usesNative ? ".layout-v2" : "")
        arrow.autosaveName = placement
        arrow.isVisible = true
        arrow.button?.setAccessibilityIdentifier(placement)
        arrow.button?.target = self
        arrow.button?.action = #selector(toggle)
        arrow.button?.toolTip = "AppWink Hidden Bar"
        arrowItem = arrow
        if usesNative {
            installNative(arrow: arrow)
        } else {
            installLegacy(arrow: arrow)
        }
        updatePresentation()
    }

    private func installNative(arrow: NSStatusItem) {
        let activity = HiddenBarNativeActivity()
        self.activity = activity
        let ownID = Bundle.main.bundleIdentifier ?? "com.kairanpeng.appwink"
        native = HiddenBarNativeEngine(
            ownID: ownID,
            sections: { await HiddenBarNativeInventory.sections(arrow: arrow) },
            runningOwners: { HiddenBarNativeOwnership.runningOwners() },
            canHide: {
                AXIsProcessTrusted() && HiddenBarNativeEngine.isInstalledInApplications(Bundle.main.bundleURL)
                    && !activity.preventsCollapse
            },
            changed: { [weak self] in self?.updatePresentation() }
        )
        activity.start(onReveal: { [weak self] in self?.expand() },
                       onClockClosed: { [weak self] in self?.collapse() })
        runningApps = NSWorkspace.shared.observe(\.runningApplications, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.native?.runningAppsChanged() }
        }
        scheduleCollapse(after: .milliseconds(850))
    }

    private func installLegacy(arrow: NSStatusItem) {
        let divider = NSStatusBar.system.statusItem(withLength: HiddenBarLegacyEngine.expandedLength)
        divider.autosaveName = "com.kairanpeng.appwink.hidden-bar.pusher"
        divider.isVisible = true
        dividerItem = divider
        engine = HiddenBarLegacyEngine(divider: divider, arrow: arrow)
        NotificationCenter.default.addObserver(
            self, selector: #selector(displaysChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        // AppKit can take several run-loop turns to restore the two saved positions.
        pendingCollapse = Task { [weak self] in
            for _ in 0..<16 {
                guard !Task.isCancelled, let engine = self?.engine else { return }
                if engine.arrangement != .pending {
                    self?.collapse()
                    return
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    func teardown() {
        pendingCollapse?.cancel()
        pendingCollapse = nil
        guard arrowItem != nil else { return }
        runningApps?.invalidate()
        runningApps = nil
        activity?.stop()
        activity = nil
        native?.expand()
        native = nil
        NotificationCenter.default.removeObserver(self, name: NSApplication.didChangeScreenParametersNotification, object: nil)
        engine?.expand()
        if let dividerItem { NSStatusBar.system.removeStatusItem(dividerItem) }
        if let arrowItem { NSStatusBar.system.removeStatusItem(arrowItem) }
        engine = nil
        dividerItem = nil
        arrowItem = nil
    }

    @objc private func displaysChanged() {
        engine?.invalidateLayout()
    }

    @objc private func toggle() {
        pendingCollapse?.cancel()
        pendingCollapse = nil
        activity?.userChangedBar()
        if native?.isChanging == true || native?.isCollapsed == true || engine?.isCollapsed == true {
            expand()
        } else {
            if usesNative && !AXIsProcessTrusted() {
                let key = "AXTrustedCheckOptionPrompt" as CFString
                _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
                return
            }
            collapse()
        }
    }

    private func expand() {
        native?.expand()
        engine?.expand()
        updatePresentation()
        scheduleCollapse(after: .seconds(30))
    }

    private func scheduleCollapse(after delay: Duration) {
        pendingCollapse?.cancel()
        pendingCollapse = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            self?.collapse()
        }
    }

    private func collapse() {
        if let native {
            if activity?.preventsCollapse == true {
                scheduleCollapse(after: .seconds(30))
            } else {
                native.collapse()
            }
        } else {
            engine?.collapse()
            updatePresentation()
        }
    }

    private func updatePresentation() {
        let collapsed = native?.isCollapsed ?? engine?.isCollapsed ?? false
        activity?.setRestrictionActive(collapsed)
        let label = collapsed ? "Show hidden menu bar icons" : "Hide menu bar icons"
        let rtl = NSApplication.shared.userInterfaceLayoutDirection == .rightToLeft
        let symbol = collapsed != rtl ? HiddenBarPresentationMetrics.collapsedArrowSystemName
                                      : HiddenBarPresentationMetrics.expandedArrowSystemName
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        image?.isTemplate = true
        arrowItem?.button?.image = image
        arrowItem?.button?.imagePosition = .imageOnly
        arrowItem?.button?.setAccessibilityLabel(label)
        guard let button = dividerItem?.button else { return }
        let marker = collapsed ? nil : HiddenBarBoundaryMarkerPresentation.make()
        button.image = marker?.image
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleNone
        button.isEnabled = marker?.isEnabled ?? false
        button.appearsDisabled = marker?.appearsDisabled ?? true
        button.contentTintColor = marker?.contentTintColor
        button.toolTip = marker?.image.accessibilityDescription
        button.setAccessibilityLabel(marker?.image.accessibilityDescription)
    }
}
