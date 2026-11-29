import AppKit

struct AppPresentationProbe {
    static func isApplicationWindow(
        subrole: String?,
        isFinder: Bool,
        hasCloseButton: @autoclosure () -> Bool
    ) -> Bool {
        switch subrole {
        case nil, kAXStandardWindowSubrole, kAXDialogSubrole, kAXSystemDialogSubrole:
            return !isFinder || hasCloseButton()
        default:
            return false
        }
    }

    func hasWindowServerWindow(
        in windows: [[String: Any]],
        pid: pid_t,
        isFinder: Bool,
        auxiliaryFrames: [CGRect],
        axWindowCount: Int?,
        currentSpaceIDs: Set<UInt64>,
        spacesForWindow: (Int) -> [UInt64]
    ) -> Bool {
        let finderFilter = FinderWindowServerWindowFilter()
        return windows.contains { window in
            guard (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
                  (window[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let number = (window[kCGWindowNumber as String] as? NSNumber)?.intValue,
                  let alpha = window[kCGWindowAlpha as String] as? NSNumber, alpha.doubleValue > 0,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds), !frame.isEmpty,
                  !auxiliaryFrames.contains(frame) else {
                return false
            }
            if isFinder && !finderFilter.isBrowserWindow(bounds: frame) {
                return false
            }
            // Some applications own a layer-zero copy of the menu bar even with no windows open.
            if frame.height <= 40 && frame.width > 10 * frame.height {
                return false
            }

            let isOnscreen = (window[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue == true
            if isOnscreen {
                // Notes and other apps can report an empty AX list for a visible window.
                // A nonempty list here contained exclusively desktop or auxiliary elements.
                return (axWindowCount ?? 0) == 0
            }
            let windowSpaces = spacesForWindow(number)
            guard !windowSpaces.isEmpty else {
                return false
            }
            // AXWindows can omit windows on inactive Spaces. An empty AX inventory
            // on a visible desktop is authoritative for that desktop's backing windows.
            return axWindowCount == nil || (!currentSpaceIDs.isEmpty && currentSpaceIDs.isDisjoint(with: windowSpaces))
        }
    }
}
