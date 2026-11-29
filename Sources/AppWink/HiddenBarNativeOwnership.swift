import AppKit

enum HiddenBarNativeOwnership {
    /// The bundle that supplies a menu item can run helpers with other identifiers.
    /// macOS can treat allowing an embedded helper as allowing its containing app.
    @MainActor
    static func runningOwners(_ apps: [NSRunningApplication] = NSWorkspace.shared.runningApplications) -> [String: String] {
        owners(of: apps.compactMap { app in
            guard let id = app.bundleIdentifier else { return nil }
            return (id, app.bundleURL)
        })
    }

    static func owners(of bundles: [(id: String, url: URL?)]) -> [String: String] {
        var result: [String: String] = [:]
        for (id, url) in bundles {
            let owner = containingAppID(at: url) ?? id
            // Copies of the same helper may be running from unrelated apps.
            if let existing = result[id], existing != owner {
                result[id] = id
            } else {
                result[id] = owner
            }
        }
        return result
    }

    private static func containingAppID(at url: URL?) -> String? {
        guard let url, url.isFileURL else { return nil }
        var child = url.resolvingSymlinksInPath().standardizedFileURL
        var outerApp: URL?
        while child.path != "/" {
            let parent = child.deletingLastPathComponent()
            if child.lastPathComponent == "Contents", parent.pathExtension.lowercased() == "app" {
                outerApp = parent
            }
            child = parent
        }
        return outerApp.flatMap { Bundle(url: $0)?.bundleIdentifier }
    }
}
