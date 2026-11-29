import AppKit
import HiddenBarNative

/// The direct build keeps an OS-owned filter alive until expansion or process exit.
@MainActor
final class HiddenBarVisibilityLease {
    private var invalidateHandle: (() -> Void)?

    init(invalidate: @escaping () -> Void) { invalidateHandle = invalidate }

    func invalidate() {
        invalidateHandle?()
        invalidateHandle = nil
    }
}

@MainActor
final class HiddenBarNativeEngine {
    typealias Activate = @MainActor ([String]) async -> HiddenBarVisibilityLease?
    private struct Layout {
        let sections: HiddenBarNativeInventory.Sections
        let ownersAtRead: Set<String>
    }
    private let sections: () async -> HiddenBarNativeInventory.Sections?
    private let runningOwners: () -> [String: String]
    private let canHide: () -> Bool
    private let activate: Activate
    private let changed: () -> Void
    private let ownID: String
    private var lease: HiddenBarVisibilityLease?
    private var layout: Layout?
    private var allowed: Set<String> = []
    private var pending: Task<Void, Never>?

    init(ownID: String, sections: @escaping () async -> HiddenBarNativeInventory.Sections?,
         runningOwners: @escaping () -> [String: String], canHide: @escaping () -> Bool,
         activate: @escaping Activate = HiddenBarNativeEngine.applyVisibility, changed: @escaping () -> Void) {
        self.ownID = ownID
        self.sections = sections
        self.runningOwners = runningOwners
        self.canHide = canHide
        self.activate = activate
        self.changed = changed
    }

    var isCollapsed: Bool { lease != nil }
    var isChanging: Bool { pending != nil }

    func collapse() {
        guard pending == nil, !isCollapsed, canHide() else { return }
        pending = Task { [weak self] in
            guard let self else { return }
            let ownersAtRead = Set(runningOwners().values)
            let observed = await sections()
            guard !Task.isCancelled else { return }
            guard let observed else { expand(); return }
            let layout = Layout(sections: observed, ownersAtRead: ownersAtRead)
            guard let visible = visibleBundles(for: layout), canHide() else {
                expand()
                return
            }
            await apply(layout: layout, visible: visible)
        }
    }

    // New agents can have status items without posting NSWorkspace's app-launch
    // notification. Keep unmeasured arrivals visible until the next expanded read.
    func runningAppsChanged() {
        guard isCollapsed, let layout else { return }
        guard let visible = visibleBundles(for: layout), canHide() else { expand(); return }
        guard pending != nil || allowed != visible else { return }
        pending?.cancel()
        pending = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            await apply(layout: layout, visible: visible)
        }
    }

    func expand() {
        pending?.cancel()
        pending = nil
        lease?.invalidate()
        lease = nil
        allowed.removeAll()
        layout = nil
        changed()
    }

    private func isProtected(_ bundle: String) -> Bool {
        bundle == ownID || bundle.hasPrefix("com.apple.")
    }

    private func visibleBundles(for layout: Layout) -> Set<String>? {
        let owners = runningOwners()
        let measured = layout.sections
        let hidden = measured.hidden.subtracting(measured.visible).filter { !isProtected($0) }
        guard !hidden.isDisjoint(with: owners.values) else { return nil }
        // Background processes that were already running are not evidence of a visible menu item.
        // An independent arrival is shown until an expanded read identifies its section.
        let arrivals = Set(owners.values).subtracting(layout.ownersAtRead).subtracting(hidden)
        let visibleOwners = measured.visible.union(arrivals)
        var visible: Set<String> = [ownID]
        for (bundle, owner) in owners {
            if visibleOwners.contains(owner) || isProtected(owner) {
                // A menu extra's helper may be running while its outer app is not.
                visible.insert(owner)
                visible.insert(bundle)
            } else if isProtected(bundle) {
                visible.insert(bundle)
            }
        }
        return visible
    }

    private func apply(layout: Layout, visible: Set<String>) async {
        let next = await activate(visible.sorted())
        guard !Task.isCancelled else {
            next?.invalidate()
            return
        }
        guard let next, canHide() else {
            next?.invalidate()
            expand()
            return
        }
        let previous = lease
        lease = next
        self.layout = layout
        allowed = visible
        pending = nil
        previous?.invalidate()
        changed()
        runningAppsChanged()
    }

    static func isInstalledInApplications(_ url: URL) -> Bool {
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        return FileManager.default.urls(for: .applicationDirectory, in: .localDomainMask).contains {
            path.hasPrefix($0.resolvingSymlinksInPath().standardizedFileURL.path + "/")
        }
    }

    private static func applyVisibility(_ bundles: [String]) async -> HiddenBarVisibilityLease? {
        await withCheckedContinuation { continuation in
            // Upstream's regular bar keeps the full set of system items available.
            HBNativeVisibilityActivate((0..<64).map { NSNumber(value: $0) }, bundles) { handle, error in
                MainActor.assumeIsolated {
                    if let handle, error == nil {
                        continuation.resume(returning: HiddenBarVisibilityLease { HBNativeVisibilityInvalidate(handle) })
                    } else {
                        continuation.resume(returning: nil)
                    }
                }
            }
        }
    }
}
