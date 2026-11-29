import AppKit
import ApplicationServices
import os

// Section discovery follows Hidden Bar v1.13.4's AccessibilityMenuBarInventory and
// MenuBarLayoutResolver. The native restriction applies to entire bundles.
enum HiddenBarNativeInventory {
    struct Sections: Equatable, Sendable {
        let hidden: Set<String>
        let visible: Set<String>
    }

    struct Observation: Sendable {
        let bundle: String?
        // nil means the process could not be read. An empty list confirms there
        // are no extras. A nil child frame is a real item with unknown position.
        let frames: [CGRect?]?
    }

    struct Layout: Equatable, Sendable {
        // AX global coordinates, measured in points from the primary screen's top left.
        let arrow: CGRect
        let menuBars: [CGRect]
        let rightToLeft: Bool

        var source: CGRect? {
            guard arrow.width > 0, arrow.height > 0 else { return nil }
            return menuBar(for: arrow)
        }

        func menuBar(for frame: CGRect) -> CGRect? {
            guard frame.width > 0, frame.height > 0 else { return nil }
            let matches = menuBars.filter {
                $0.contains(CGPoint(x: frame.midX, y: frame.midY))
                    && $0.minX <= frame.minX && frame.maxX <= $0.maxX
            }
            return matches.count == 1 ? matches[0] : nil
        }

        func arrowCenter(on bar: CGRect) -> CGPoint? {
            guard let source else { return nil }
            let shift = rightToLeft ? bar.minX - source.minX : bar.maxX - source.maxX
            let point = CGPoint(x: arrow.midX + shift, y: source == bar ? arrow.midY : bar.midY)
            return bar.contains(point) ? point : nil
        }

        func hides(_ frame: CGRect?, on verifiedBars: [CGRect]) -> Bool {
            guard let frame, let bar = menuBar(for: frame), verifiedBars.contains(bar),
                  let center = arrowCenter(on: bar) else { return false }
            // Hidden Bar compares centers. The arrow's backing window includes
            // padding that can overlap the adjacent item's accessibility frame.
            return rightToLeft ? frame.midX > center.x : frame.midX < center.x
        }
    }

    static func resolve(
        _ observations: [Observation], layout: Layout, verifiedBars: [CGRect], ownBundle: String,
        owners: [String: String] = [:]
    ) -> Sections? {
        guard let source = layout.source, verifiedBars.contains(source) else { return nil }
        let itemBundles = Set(observations.compactMap { observation in
            observation.frames?.isEmpty == false ? observation.bundle : nil
        })
        var hidden: Set<String> = []
        var visible: Set<String> = []
        for observation in observations {
            let bundle = observation.bundle
            let owner = bundle.map { owners[$0] ?? $0 }
            guard owner != ownBundle, owner?.hasPrefix("com.apple.") != true,
                  bundle?.hasPrefix("com.apple.") != true else { continue }
            guard let frames = observation.frames else {
                // An internal helper with no extras does not choose the app's section.
                // An unreadable copy of the same item provider may own another icon.
                if let bundle, let owner, itemBundles.contains(bundle) {
                    visible.insert(owner)
                }
                continue
            }
            guard !frames.isEmpty else { continue }
            let entirelyHidden = frames.allSatisfy { layout.hides($0, on: verifiedBars) }
            guard let owner else {
                if !entirelyHidden { return nil } // The native allow-list cannot name this owner.
                continue
            }
            if entirelyHidden {
                hidden.insert(owner)
            } else {
                visible.insert(owner)
            }
        }
        return Sections(hidden: hidden.subtracting(visible), visible: visible)
    }

    private static let reading = OSAllocatedUnfairLock(initialState: false)
    private static let timeout: Float = 0.08

    /// Read an unrestricted menu bar. A caller must release any existing native assertion first.
    @MainActor
    static func sections(arrow: NSStatusItem) async -> Sections? {
        guard AXIsProcessTrusted(), let ownBundle = Bundle.main.bundleIdentifier,
              let identifier = arrow.button?.accessibilityIdentifier(), !identifier.isEmpty,
              let layout = layout(of: arrow), layout.source != nil else { return nil }
        // AppKit can answer hits on this process inline on the calling thread.
        // Its menu accessibility implementation must run on the main thread.
        let verified = layout.menuBars.filter { bar in
            guard let point = layout.arrowCenter(on: bar) else { return false }
            return hitsArrow(at: point, identifier: identifier)
        }
        guard let source = layout.source, verified.contains(source) else { return nil }
        let apps = NSWorkspace.shared.runningApplications
        let owners = HiddenBarNativeOwnership.runningOwners(apps)
        let candidates = apps.compactMap { app -> (pid: pid_t, bundle: String?)? in
            guard app.processIdentifier > 0, app.processIdentifier != getpid(),
                  app.bundleIdentifier != ownBundle, app.bundleIdentifier?.hasPrefix("com.apple.") != true,
                  !["appex", "xpc"].contains(app.bundleURL?.pathExtension ?? "") else { return nil }
            return (app.processIdentifier, app.bundleIdentifier)
        }
        let started = reading.withLock {
            guard !$0 else { return false }
            $0 = true
            return true
        }
        guard started else { return nil }
        let result: Sections? = await withCheckedContinuation { continuation in
            let pending = OSAllocatedUnfairLock(initialState: Optional(continuation))
            @Sendable func finish(_ value: Sections?) {
                let callback = pending.withLock {
                    let callback = $0
                    $0 = nil
                    return callback
                }
                callback?.resume(returning: value)
            }
            let deadline = DispatchTime.now() + .seconds(2)
            DispatchQueue.global().asyncAfter(deadline: deadline) { finish(nil) }
            DispatchQueue.global(qos: .userInitiated).async {
                defer { reading.withLock { $0 = false } }
                let observations = OSAllocatedUnfairLock(initialState: [Observation]())
                let workers = min(8, candidates.count)
                DispatchQueue.concurrentPerform(iterations: workers) { worker in
                    for i in stride(from: worker, to: candidates.count, by: workers) {
                        guard DispatchTime.now() < deadline else { return }
                        let candidate = candidates[i]
                        let frames = frames(of: candidate.pid, before: deadline)
                        let item = Observation(bundle: candidate.bundle, frames: frames)
                        observations.withLock { $0.append(item) }
                    }
                }
                guard DispatchTime.now() < deadline else { return finish(nil) }
                finish(resolve(observations.withLock { $0 }, layout: layout, verifiedBars: verified,
                               ownBundle: ownBundle, owners: owners))
            }
        }
        guard !Task.isCancelled, layout == self.layout(of: arrow), let result else { return nil }
        // A new copy or nested helper may have brought an as-yet-unmeasured item.
        let initialPIDs = Set(apps.map(\.processIdentifier))
        let current = NSWorkspace.shared.runningApplications
        let arrivals = current.filter { !initialPIDs.contains($0.processIdentifier) }
        guard !arrivals.isEmpty else { return result }
        let currentOwners = HiddenBarNativeOwnership.runningOwners(current)
        return keepingArrivalsVisible(result, arrivals: arrivals.compactMap(\.bundleIdentifier), owners: currentOwners)
    }

    static func keepingArrivalsVisible(_ sections: Sections, arrivals: [String], owners: [String: String]) -> Sections {
        let unmeasured = sections.hidden.intersection(arrivals.map { owners[$0] ?? $0 })
        return Sections(hidden: sections.hidden.subtracting(unmeasured), visible: sections.visible.union(unmeasured))
    }

    @MainActor
    private static func layout(of item: NSStatusItem) -> Layout? {
        let screens = NSScreen.screens
        guard item.isVisible, let frame = item.button?.window?.frame, let primary = screens.first else { return nil }
        let top = primary.frame.maxY
        let arrow = CGRect(x: frame.minX, y: top - frame.maxY, width: frame.width, height: frame.height)
        let menuBars = screens.map { screen in
            CGRect(x: screen.frame.minX, y: top - screen.frame.maxY, width: screen.frame.width,
                   height: max(NSStatusBar.system.thickness, screen.safeAreaInsets.top))
        }
        return Layout(arrow: arrow, menuBars: menuBars,
                      rightToLeft: NSApplication.shared.userInterfaceLayoutDirection == .rightToLeft)
    }

    @MainActor
    private static func hitsArrow(at point: CGPoint, identifier: String) -> Bool {
        var hit: AXUIElement?
        let system = AXUIElementCreateSystemWide()
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success,
              let hit else { return false }
        AXUIElementSetMessagingTimeout(hit, timeout)
        var pid: pid_t = 0
        var value: CFTypeRef?
        return AXUIElementGetPid(hit, &pid) == .success && pid == getpid()
            && AXUIElementCopyAttributeValue(hit, kAXIdentifierAttribute as CFString, &value) == .success
            && value as? String == identifier
    }

    private static func frames(of pid: pid_t, before deadline: DispatchTime) -> [CGRect?]? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, timeout)
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(app, kAXExtrasMenuBarAttribute as CFString, &value)
        guard status == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return framesWhenMenuIsMissing(status)
        }
        let bar = value as! AXUIElement
        AXUIElementSetMessagingTimeout(bar, timeout)
        var count = 0
        guard AXUIElementGetAttributeValueCount(bar, kAXChildrenAttribute as CFString, &count) == .success,
              count <= 64 else { return [nil] }
        guard count > 0 else { return [] }
        var children: CFArray?
        guard AXUIElementCopyAttributeValues(bar, kAXChildrenAttribute as CFString, 0, count, &children) == .success,
              let children = children as? [AXUIElement], children.count == count else { return [nil] }
        return children.map { child -> CGRect? in
            guard DispatchTime.now() < deadline else { return nil }
            AXUIElementSetMessagingTimeout(child, timeout)
            let attributes = [kAXPositionAttribute, kAXSizeAttribute] as CFArray
            var values: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(child, attributes, [], &values) == .success,
                  let values = values as? [AnyObject], values.count == 2,
                  values.allSatisfy({ CFGetTypeID($0) == AXValueGetTypeID() }) else { return nil }
            var point = CGPoint.zero
            var size = CGSize.zero
            guard AXValueGetValue(values[0] as! AXValue, .cgPoint, &point),
                  AXValueGetValue(values[1] as! AXValue, .cgSize, &size) else { return nil }
            return CGRect(origin: point, size: size)
        }
    }

    static func framesWhenMenuIsMissing(_ status: AXError) -> [CGRect?]? {
        status == .noValue || status == .attributeUnsupported ? [] : nil
    }
}
