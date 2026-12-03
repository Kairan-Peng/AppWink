import AppKit
import AppWinkCore
import Carbon
import IOKit.hidsystem

@MainActor
/// 监听长按 `Option` 的手势，在满足条件时显示快捷切换覆盖层。
final class OptionKeyHoldController {
    private var localMonitors: [Any] = []
    private var globalMonitors: [Any] = []
    private var pendingRevealWorkItem: DispatchWorkItem?
    private let revealDelayProvider: @MainActor () -> TimeInterval
    private let allowsGlobalKeyMonitoring: @MainActor () -> Bool
    private let isOverlayAvailable: @MainActor () -> Bool
    private let onReveal: @MainActor (QuickSwitchKeyboardLayout.Side) -> Void
    private let onDismiss: @MainActor () -> Void
    private let performanceDiagnosticsRecorder: PerformanceDiagnosticsRecorder
    private var isRunning = false
    private var isOverlayVisible = false
    private var suppressUntilOptionRelease = false
    private var heldSides: Set<QuickSwitchKeyboardLayout.Side> = []
    private var revealSide: QuickSwitchKeyboardLayout.Side?

    init(
        revealDelay: @escaping @MainActor () -> TimeInterval = { 0.5 },
        performanceDiagnosticsRecorder: PerformanceDiagnosticsRecorder = .shared,
        allowsGlobalKeyMonitoring: @escaping @MainActor () -> Bool,
        isOverlayAvailable: @escaping @MainActor () -> Bool,
        onReveal: @escaping @MainActor (QuickSwitchKeyboardLayout.Side) -> Void,
        onDismiss: @escaping @MainActor () -> Void
    ) {
        self.revealDelayProvider = revealDelay
        self.performanceDiagnosticsRecorder = performanceDiagnosticsRecorder
        self.allowsGlobalKeyMonitoring = allowsGlobalKeyMonitoring
        self.isOverlayAvailable = isOverlayAvailable
        self.onReveal = onReveal
        self.onDismiss = onDismiss
    }

    /// 启动本地监听，并在有权限时补充全局监听以覆盖 AppWink 失焦场景。
    func start() {
        guard !isRunning else {
            return
        }

        isRunning = true
        performanceDiagnosticsRecorder.recordEvent(category: .eventListener, name: "optionHoldStart")
        installLocalMonitorsIfNeeded()
        refreshGlobalMonitors()
    }

    /// 辅助功能权限变化后，需要重新决定是否安装全局监听器。
    func refreshGlobalMonitors() {
        guard isRunning else {
            removeGlobalMonitors()
            return
        }

        guard allowsGlobalKeyMonitoring() else {
            performanceDiagnosticsRecorder.recordEvent(
                category: .eventListener,
                name: "optionHoldGlobalMonitorUnavailable"
            )
            if !globalMonitors.isEmpty {
                removeGlobalMonitors()
                heldSides.removeAll()
                suppressUntilOptionRelease = false
                dismissOverlay()
            }
            return
        }

        installGlobalMonitorsIfNeeded()
    }

    func stop() {
        guard isRunning ||
              !localMonitors.isEmpty ||
              !globalMonitors.isEmpty ||
              pendingRevealWorkItem != nil ||
              isOverlayVisible ||
              suppressUntilOptionRelease else {
            return
        }

        isRunning = false
        performanceDiagnosticsRecorder.recordEvent(category: .eventListener, name: "optionHoldStop")
        removeLocalMonitors()
        removeGlobalMonitors()
        heldSides.removeAll()
        suppressUntilOptionRelease = false
        dismissOverlay()
    }

    /// 在执行热键切换后暂时抑制覆盖层，避免同一次按键既切换应用又弹出面板。
    func suppressOverlayUntilModifierReset(flags: NSEvent.ModifierFlags = NSEvent.modifierFlags) {
        suppressUntilOptionRelease = !heldSides.isEmpty || flags.contains(.option)
        dismissOverlay()
    }

    /// 本地监听保证应用自身激活时的行为完整，包括 flagsChanged 和任意交互的收起。
    private func installLocalMonitorsIfNeeded() {
        guard localMonitors.isEmpty else {
            return
        }

        let eventMask: NSEvent.EventTypeMask = [.flagsChanged]
        if let flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: eventMask, handler: { [weak self] event in
            self?.handleFlagsChanged(keyCode: event.keyCode, flags: event.modifierFlags)
            return event
        }) {
            localMonitors.append(flagsMonitor)
            performanceDiagnosticsRecorder.recordEvent(
                category: .eventListener,
                name: "optionHoldLocalMonitorInstallSucceeded"
            )
        }

        let dismissalMask: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        if let dismissalMonitor = NSEvent.addLocalMonitorForEvents(matching: dismissalMask, handler: { [weak self] event in
            self?.suppressOverlayUntilModifierReset(flags: event.modifierFlags)
            return event
        }) {
            localMonitors.append(dismissalMonitor)
            performanceDiagnosticsRecorder.recordEvent(
                category: .eventListener,
                name: "optionHoldLocalMonitorInstallSucceeded"
            )
        }
    }

    /// 全局监听只在有权限时安装，用于覆盖应用不在前台时的长按场景。
    private func installGlobalMonitorsIfNeeded() {
        guard globalMonitors.isEmpty else {
            return
        }

        let eventMask: NSEvent.EventTypeMask = [.flagsChanged]
        if let globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: eventMask, handler: { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handleFlagsChanged(keyCode: event.keyCode, flags: event.modifierFlags)
            }
        }) {
            globalMonitors.append(globalFlagsMonitor)
            performanceDiagnosticsRecorder.recordEvent(
                category: .eventListener,
                name: "optionHoldGlobalMonitorInstallSucceeded"
            )
        }

        let dismissalMask: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        if let globalDismissalMonitor = NSEvent.addGlobalMonitorForEvents(matching: dismissalMask, handler: { [weak self] event in
            Task { @MainActor [weak self] in
                self?.suppressOverlayUntilModifierReset(flags: event.modifierFlags)
            }
        }) {
            globalMonitors.append(globalDismissalMonitor)
            performanceDiagnosticsRecorder.recordEvent(
                category: .eventListener,
                name: "optionHoldGlobalMonitorInstallSucceeded"
            )
        }
    }

    private func removeLocalMonitors() {
        for monitor in localMonitors {
            NSEvent.removeMonitor(monitor)
        }

        localMonitors.removeAll()
    }

    private func removeGlobalMonitors() {
        for monitor in globalMonitors {
            NSEvent.removeMonitor(monitor)
        }

        globalMonitors.removeAll()
    }

    /// 只有“单独按住 Option”才触发面板，其它组合键或松开都立即收起。
    func handleFlagsChanged(keyCode: UInt16, flags: NSEvent.ModifierFlags) {
        guard isRunning else { return }
        performanceDiagnosticsRecorder.recordEvent(
            category: .eventListener,
            name: "optionHoldCallback"
        )
        updateHeldSides(keyCode: keyCode, flags: flags)
        let relevantModifiers = flags.intersection([.option, .command, .control, .shift, .function])

        if suppressUntilOptionRelease {
            if !relevantModifiers.contains(.option) {
                suppressUntilOptionRelease = false
            }
            dismissOverlay()
            return
        }

        guard relevantModifiers == [.option], heldSides.count == 1, let side = heldSides.first else {
            dismissOverlay()
            return
        }
        guard revealSide != side else { return }
        dismissOverlay()
        scheduleOverlayReveal(for: side)
    }

    private func updateHeldSides(keyCode: UInt16, flags: NSEvent.ModifierFlags) {
        guard flags.contains(.option) else {
            heldSides.removeAll()
            return
        }

        let left = flags.rawValue & UInt(NX_DEVICELALTKEYMASK) != 0
        let right = flags.rawValue & UInt(NX_DEVICERALTKEYMASK) != 0
        if left || right {
            heldSides = []
            if left { heldSides.insert(.left) }
            if right { heldSides.insert(.right) }
            return
        }

        // Some keyboards and synthetic events provide only the aggregate Option bit.
        let side: QuickSwitchKeyboardLayout.Side
        switch Int(keyCode) {
        case kVK_Option: side = .left
        case kVK_RightOption: side = .right
        default: return
        }
        if heldSides.count == 2 {
            heldSides.remove(side)
        } else {
            heldSides.insert(side)
        }
    }

    private func scheduleOverlayReveal(for side: QuickSwitchKeyboardLayout.Side) {
        revealSide = side
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else {
                return
            }

            self.pendingRevealWorkItem = nil
            guard self.isRunning, self.revealSide == side, self.isOverlayAvailable() else {
                return
            }

            self.isOverlayVisible = true
            self.onReveal(side)
        }

        let revealDelay = max(0, revealDelayProvider())
        pendingRevealWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + revealDelay, execute: workItem)
    }

    /// 收起时同时撤销待触发任务，确保状态机不会出现残留展示。
    private func dismissOverlay() {
        revealSide = nil
        pendingRevealWorkItem?.cancel()
        pendingRevealWorkItem = nil

        guard isOverlayVisible else {
            return
        }

        isOverlayVisible = false
        onDismiss()
    }
}
