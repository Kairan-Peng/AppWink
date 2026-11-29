// Camera/microphone monitoring and clock recovery adapted from Hidden Bar v1.13.4.
// https://github.com/consolelabs/hidden/tree/v1.13.4/hidden/Features/StatusBar/Engine/Native
/*
MIT License

Copyright (c) 2019 Dwarves Foundation
Copyright (c) 2026 Console Labs

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
*/

import AppKit
import CoreAudio
import CoreMediaIO

@MainActor
private final class HiddenBarCaptureActivity {
    var onChange: (() -> Void)?

    private var processes: [AudioObjectID] = []
    private var cameras: [CMIOObjectID] = []

    // Listeners use the C function API, not the block API. Swift wraps a closure in
    // a new block on every call, so a block remove never matched its add, and every
    // listener stayed registered (and allocated) for the life of the app: one per
    // audio process and camera on each device change (#386). The C API matches a
    // removal by proc and client data. The client data is an id rather than a
    // pointer, so a callback still in flight after deinit finds no monitor.
    private let id: Int
    private var clientData: UnsafeMutableRawPointer? { UnsafeMutableRawPointer(bitPattern: id) }
    private static var nextID = 0
    private static var live: [Int: WeakMonitor] = [:] // main queue only

    private final class WeakMonitor {
        weak var monitor: HiddenBarCaptureActivity?
        init(_ monitor: HiddenBarCaptureActivity) { self.monitor = monitor }
    }

    nonisolated private static let audioListener: AudioObjectPropertyListenerProc = { _, _, _, clientData in
        HiddenBarCaptureActivity.notify(clientData)
        return noErr
    }

    nonisolated private static let cameraListener: CMIOObjectPropertyListenerProc = { _, _, _, clientData in
        HiddenBarCaptureActivity.notify(clientData)
        return noErr
    }

    // Runs on a CoreAudio or CoreMediaIO thread.
    nonisolated private static func notify(_ clientData: UnsafeMutableRawPointer?) {
        let id = Int(bitPattern: clientData)
        DispatchQueue.main.async { live[id]?.monitor?.devicesDidChange() }
    }

    init() {
        Self.nextID += 1
        id = Self.nextID
        Self.live[id] = WeakMonitor(self)
        if #available(macOS 14.2, *) {
            var processList = Self.audioAddress(kAudioHardwarePropertyProcessObjectList)
            AudioObjectAddPropertyListener(AudioObjectID(kAudioObjectSystemObject), &processList, Self.audioListener, clientData)
        }
        var cameraList = Self.cameraAddress(CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices))
        CMIOObjectAddPropertyListener(CMIOObjectID(kCMIOObjectSystemObject), &cameraList, Self.cameraListener, clientData)
        track()
    }

    isolated deinit {
        untrack()
        if #available(macOS 14.2, *) {
            var processList = Self.audioAddress(kAudioHardwarePropertyProcessObjectList)
            AudioObjectRemovePropertyListener(AudioObjectID(kAudioObjectSystemObject), &processList, Self.audioListener, clientData)
        }
        var cameraList = Self.cameraAddress(CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices))
        CMIOObjectRemovePropertyListener(CMIOObjectID(kCMIOObjectSystemObject), &cameraList, Self.cameraListener, clientData)
        Self.live[id] = nil
    }

    var isActive: Bool {
        if #available(macOS 14.2, *) {
            if processes.contains(where: { Self.audioFlag(kAudioProcessPropertyIsRunningInput, of: $0) }) {
                return true
            }
        }
        return cameras.contains { Self.cameraIsRunning($0) }
    }

    // Processes and cameras come and go, so any change re-registers on the
    // current set before reporting.
    private func devicesDidChange() {
        untrack()
        track()
        onChange?()
    }

    private func track() {
        if #available(macOS 14.2, *) {
            processes = Self.audioObjects(kAudioHardwarePropertyProcessObjectList)
            var running = Self.audioAddress(kAudioProcessPropertyIsRunningInput)
            for process in processes {
                AudioObjectAddPropertyListener(process, &running, Self.audioListener, clientData)
            }
        }
        cameras = Self.cameraObjects()
        var running = Self.cameraAddress(CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere))
        for camera in cameras {
            CMIOObjectAddPropertyListener(camera, &running, Self.cameraListener, clientData)
        }
    }

    // Removing from an object that has already gone away fails harmlessly.
    private func untrack() {
        if #available(macOS 14.2, *) {
            var running = Self.audioAddress(kAudioProcessPropertyIsRunningInput)
            for process in processes {
                AudioObjectRemovePropertyListener(process, &running, Self.audioListener, clientData)
            }
        }
        var running = Self.cameraAddress(CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere))
        for camera in cameras {
            CMIOObjectRemovePropertyListener(camera, &running, Self.cameraListener, clientData)
        }
        processes = []
        cameras = []
    }

    // MARK: - CoreAudio

    private static func audioAddress(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        return AudioObjectPropertyAddress(mSelector: selector,
                                          mScope: kAudioObjectPropertyScopeGlobal,
                                          mElement: kAudioObjectPropertyElementMain)
    }

    private static func audioObjects(_ selector: AudioObjectPropertySelector) -> [AudioObjectID] {
        var address = audioAddress(selector)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &objects) == noErr else { return [] }
        return Array(objects.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private static func audioFlag(_ selector: AudioObjectPropertySelector, of object: AudioObjectID) -> Bool {
        var address = audioAddress(selector)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr && value != 0
    }

    // MARK: - CoreMediaIO

    private static func cameraAddress(_ selector: CMIOObjectPropertySelector) -> CMIOObjectPropertyAddress {
        return CMIOObjectPropertyAddress(mSelector: selector,
                                         mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                         mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }

    private static func cameraObjects() -> [CMIOObjectID] {
        var address = cameraAddress(CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices))
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var objects = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(system, &address, 0, nil, size, &used, &objects) == noErr else { return [] }
        return Array(objects.prefix(Int(used) / MemoryLayout<CMIOObjectID>.size))
    }

    private static func cameraIsRunning(_ camera: CMIOObjectID) -> Bool {
        var address = cameraAddress(CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere))
        var value: UInt32 = 0
        var used: UInt32 = 0
        return CMIOObjectGetPropertyData(camera, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &used, &value) == noErr
            && value != 0
    }
}

@MainActor
final class HiddenBarNativeActivity {
    struct Protection {
        private(set) var captureActive = false
        private(set) var clockSessionActive = false
        private var shouldRestoreAfterClock = false

        var preventsCollapse: Bool { captureActive || clockSessionActive }

        mutating func captureChanged(to active: Bool) -> Bool {
            let started = active && !captureActive
            captureActive = active
            if active { shouldRestoreAfterClock = false }
            return started
        }

        mutating func beginClockSession() {
            clockSessionActive = true
            shouldRestoreAfterClock = true
        }

        mutating func userChangedBar() { shouldRestoreAfterClock = false }

        mutating func endClockSession() -> Bool {
            let restore = clockSessionActive && shouldRestoreAfterClock && !captureActive
            clockSessionActive = false
            shouldRestoreAfterClock = false
            return restore
        }
    }

    private var protection = Protection()
    private var capture: HiddenBarCaptureActivity?
    private var onReveal: (() -> Void)?
    private var onClockClosed: (() -> Void)?
    private var clockMonitor: Any?
    private var pressedClock: CGRect?
    private var clockTask: Task<Void, Never>?

    var preventsCollapse: Bool {
        protection.preventsCollapse || capture?.isActive == true
    }

    func start(onReveal: @escaping () -> Void, onClockClosed: @escaping () -> Void) {
        stop()
        self.onReveal = onReveal
        self.onClockClosed = onClockClosed
        let capture = HiddenBarCaptureActivity()
        self.capture = capture
        capture.onChange = { [weak self] in self?.updateCapture() }
        updateCapture()
    }

    func setRestrictionActive(_ active: Bool) {
        guard active, onReveal != nil else {
            if let clockMonitor { NSEvent.removeMonitor(clockMonitor) }
            clockMonitor = nil
            pressedClock = nil
            return
        }
        guard clockMonitor == nil else { return }
        // Listen to the system's click. The original event always reaches MenuBarAgent.
        clockMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] event in
            MainActor.assumeIsolated { self?.observeClock(event) }
        }
    }

    func userChangedBar() {
        protection.userChangedBar()
        cancelClockSession()
    }

    func stop() {
        setRestrictionActive(false)
        cancelClockSession()
        capture?.onChange = nil
        capture = nil
        protection = Protection()
        onReveal = nil
        onClockClosed = nil
    }

    isolated deinit { stop() }

    private func cancelClockSession() {
        clockTask?.cancel()
        clockTask = nil
        _ = protection.endClockSession()
    }

    private func updateCapture() {
        if protection.captureChanged(to: capture?.isActive == true) { onReveal?() }
    }

    private func observeClock(_ event: NSEvent) {
        guard let point = event.cgEvent?.location else { return }
        if event.type == .leftMouseDown {
            pressedClock = nil
            guard event.clickCount == 1, Self.isOrdinaryClick(event.modifierFlags),
                  NativeMenuBarClock.isInMenuBar(point), let clock = NativeMenuBarClock.frame(at: point),
                  NativeMenuBarClock.panel() == .closed else { return }
            pressedClock = clock
        } else {
            let clock = pressedClock
            pressedClock = nil
            guard let clock, Self.isOrdinaryClick(event.modifierFlags), NativeMenuBarClock.contains(point, in: clock) else { return }
            recoverClockClick(at: point)
        }
    }

    nonisolated static func isOrdinaryClick(_ flags: NSEvent.ModifierFlags) -> Bool {
        flags.isDisjoint(with: [.command, .control, .option, .shift, .function])
    }

    private func recoverClockClick(at point: CGPoint) {
        cancelClockSession()
        protection.beginClockSession()
        let input = NativeMenuBarClock.inputCounters
        setRestrictionActive(false)
        onReveal?()
        clockTask = Task { [weak self] in
            // The original click can open the panel when the restriction lifts. Never click an open panel.
            do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
            if await NativeMenuBarClock.pollPanel() == .closed, !Task.isCancelled, NativeMenuBarClock.inputCounters == input,
               let pointer = CGEvent(source: nil)?.location, let frame = NativeMenuBarClock.frame(at: point),
               NativeMenuBarClock.contains(pointer, in: frame) {
                NativeMenuBarClock.replayIfIdle(at: pointer, expectedInput: input)
            }
            var opened = false
            let start = ContinuousClock.now
            while !Task.isCancelled {
                let panel = await NativeMenuBarClock.pollPanel()
                if panel == .open { opened = true }
                if opened && panel == .closed { break }
                let age = start.duration(to: .now)
                if (!opened && age >= .seconds(2)) || age >= .seconds(600) { break }
                do { try await Task.sleep(for: .milliseconds(opened ? 250 : 100)) } catch { return }
            }
            guard !Task.isCancelled, let self else { return }
            let restore = self.protection.endClockSession()
            self.clockTask = nil
            if restore && opened && !self.preventsCollapse && NativeMenuBarClock.panel() == .closed {
                self.onClockClosed?()
            }
        }
    }
}

@MainActor
private enum NativeMenuBarClock {
    enum Panel { case closed, open, unknown }

    static var inputCounters: [UInt32] {
        let types: [CGEventType] = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .otherMouseDown, .flagsChanged, .keyDown, .scrollWheel]
        return types.map { CGEventSource.counterForEventType(.hidSystemState, eventType: $0) }
    }

    static func isInMenuBar(_ point: CGPoint) -> Bool {
        guard let primaryTop = NSScreen.screens.first?.frame.maxY else { return false }
        return NSScreen.screens.contains { screen in
            let top = primaryTop - screen.frame.maxY
            let height = max(screen.safeAreaInsets.top, NSStatusBar.system.thickness, screen.frame.maxY - screen.visibleFrame.maxY)
            return (screen.frame.minX..<screen.frame.maxX).contains(point.x) && (top..<(top + height)).contains(point.y)
        }
    }

    static func contains(_ point: CGPoint, in frame: CGRect) -> Bool {
        let ltr = NSApplication.shared.userInterfaceLayoutDirection == .leftToRight
        return CGRect(x: frame.minX - (ltr ? 6 : 24), y: frame.minY,
                      width: frame.width + 30, height: frame.height).contains(point)
    }

    static func frame(at point: CGPoint) -> CGRect? {
        guard AXIsProcessTrusted(), let agent = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent").first else { return nil }
        let app = AXUIElementCreateApplication(agent.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.15)
        guard let value = attribute(app, kAXExtrasMenuBarAttribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        for group in children(value as! AXUIElement) {
            for item in [group] + children(group) where attribute(item, kAXIdentifierAttribute) as? String == "com.apple.menuextra.clock" {
                guard let pos = attribute(item, kAXPositionAttribute), let size = attribute(item, kAXSizeAttribute),
                      CFGetTypeID(pos) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { continue }
                var origin = CGPoint.zero
                var dimensions = CGSize.zero
                guard AXValueGetValue(pos as! AXValue, .cgPoint, &origin), AXValueGetValue(size as! AXValue, .cgSize, &dimensions) else { continue }
                let frame = CGRect(origin: origin, size: dimensions)
                if contains(point, in: frame) { return frame }
            }
        }
        return nil
    }

    static func replayIfIdle(at point: CGPoint, expectedInput: [UInt32]) {
        let held: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift, .maskSecondaryFn]
        let flags = CGEventSource.flagsState(.hidSystemState)
        guard flags.intersection(held).isEmpty, CGPreflightPostEventAccess(),
              ![CGMouseButton.left, .right, .center].contains(where: { CGEventSource.buttonState(.hidSystemState, button: $0) }),
              panel() == .closed,
              let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
              let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left),
              inputCounters == expectedInput, CGEvent(source: nil)?.location == point else { return }
        for event in [down, up] {
            event.flags = flags
            event.setIntegerValueField(.mouseEventClickState, value: 1)
            event.post(tap: .cghidEventTap)
        }
    }

    static func panel() -> Panel {
        readPanel(minimumHeight: (NSScreen.screens.map(\.frame.height).min() ?? 0) / 2)
    }

    static func pollPanel() async -> Panel {
        let minimumHeight = (NSScreen.screens.map(\.frame.height).min() ?? 0) / 2
        return await Task.detached { readPanel(minimumHeight: minimumHeight) }.value
    }

    nonisolated private static func readPanel(minimumHeight: CGFloat) -> Panel {
        let pids = Set(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").map(\.processIdentifier))
        guard !pids.isEmpty else { return .closed }
        guard let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] else { return .unknown }
        let hasPanelSizedWindow = windows.contains { window in
            guard let pid = window[kCGWindowOwnerPID as String] as? pid_t, pids.contains(pid),
                  let layer = window[kCGWindowLayer as String] as? Int, layer >= 0,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return false }
            return frame.height >= minimumHeight
        }
        guard hasPanelSizedWindow else { return .closed }
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(180))
        for pid in pids {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.15)
            guard let windows = attribute(app, kAXWindowsAttribute) as? [AXUIElement] else { return .unknown }
            for window in windows {
                if showsWidgetEditor(window, depth: 0, deadline: deadline) { return .open }
                if ContinuousClock.now >= deadline { return .unknown }
            }
        }
        return .closed
    }

    nonisolated private static func showsWidgetEditor(_ item: AXUIElement, depth: Int, deadline: ContinuousClock.Instant) -> Bool {
        guard ContinuousClock.now < deadline else { return false }
        if attribute(item, kAXIdentifierAttribute) as? String == "widget-editor-button" { return true }
        return depth < 5 && children(item).contains { showsWidgetEditor($0, depth: depth + 1, deadline: deadline) }
    }

    nonisolated private static func children(_ item: AXUIElement) -> [AXUIElement] {
        attribute(item, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    nonisolated private static func attribute(_ item: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(item, key as CFString, &value) == .success ? value : nil
    }
}
