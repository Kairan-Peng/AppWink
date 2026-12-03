import AppKit
import AppWinkCore
import Carbon
import IOKit.hidsystem

@MainActor
final class HotkeyModifierRecorder: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var draft: AppShortcutModifiers = []

    @MainActor
    private final class Session {
        let id = UUID()
        let model: AppModel
        let monitor: Any
        var observers: [NSObjectProtocol] = []

        init(model: AppModel, monitor: Any) {
            self.model = model
            self.monitor = monitor
        }

        func end() {
            NSEvent.removeMonitor(monitor)
            for observer in observers { NotificationCenter.default.removeObserver(observer) }
            model.setHotkeyModifierRecordingActive(false, sessionID: id)
        }
    }

    private weak var window: NSWindow?
    private var session: Session?
    private var pressedKeys: Set<UInt16> = []

    // Device flags distinguish releasing one side while the other is still held.
    private static let keys: [(code: Int, modifier: AppShortcutModifiers, mask: Int32)] = [
        (kVK_Option, .option, NX_DEVICELALTKEYMASK), (kVK_RightOption, .option, NX_DEVICERALTKEYMASK),
        (kVK_Command, .command, NX_DEVICELCMDKEYMASK), (kVK_RightCommand, .command, NX_DEVICERCMDKEYMASK),
        (kVK_Control, .control, NX_DEVICELCTLKEYMASK), (kVK_RightControl, .control, NX_DEVICERCTLKEYMASK),
        (kVK_Shift, .shift, NX_DEVICELSHIFTKEYMASK), (kVK_RightShift, .shift, NX_DEVICERSHIFTKEYMASK),
    ]

    private let keyIsDown: (UInt16) -> Bool

    init(keyIsDown: @escaping (UInt16) -> Bool = { CGEventSource.keyState(.combinedSessionState, key: $0) }) {
        self.keyIsDown = keyIsDown
    }

    func start(model: AppModel, window: NSWindow) {
        guard !isRecording, window.isKeyWindow else { return }
        guard let monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown, .keyUp], handler: { [weak self] event in
            guard let self else { return event }
            return self.handleLocalEvent(event)
        }) else { return }
        let session = Session(model: model, monitor: monitor)
        self.session = session
        self.window = window
        pressedKeys = Set(Self.keys.map { UInt16($0.code) }.filter(keyIsDown))
        draft = []
        model.setHotkeyModifierRecordingActive(true, sessionID: session.id)
        isRecording = true
        observeCancellation(NSWindow.didResignKeyNotification, from: window)
        observeCancellation(NSWindow.willCloseNotification, from: window)
        observeCancellation(NSApplication.didResignActiveNotification, from: NSApp)
    }

    func finish() {
        guard isRecording, draft.isValidHotkeySelection else { return }
        session?.model.setHotkeyModifiers(draft)
        cancel()
    }

    func cancel() {
        guard let session else { return }
        self.session = nil
        isRecording = false
        pressedKeys.removeAll()
        draft = session.model.hotkeyModifiers
        window = nil
        session.end()
    }

    deinit {
        // The session owns the AppKit handles until the main actor releases them.
        if let session {
            Task { @MainActor in session.end() }
        }
    }

    private func observeCancellation(_ name: Notification.Name, from object: AnyObject?) {
        let observer = NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.cancel() }
        }
        session?.observers.append(observer)
    }

    func handleLocalEvent(_ event: NSEvent) -> NSEvent? {
        guard isRecording else { return event }
        guard let window, window.isKeyWindow, event.window == nil || event.window === window else {
            cancel()
            return event
        }
        switch event.type {
        case .flagsChanged:
            recordModifierChange(keyCode: event.keyCode, flags: event.modifierFlags)
            return event
        case .keyDown, .keyUp:
            if event.keyCode == kVK_Escape {
                if event.type == .keyDown { cancel() }
                return nil
            }
            // Keep native keyboard navigation and button activation available.
            let flags = event.modifierFlags.intersection([.option, .command, .control, .shift, .function])
            switch Int(event.keyCode) {
            case kVK_Tab where flags.isSubset(of: .shift):
                return event
            case kVK_Space, kVK_Return, kVK_ANSI_KeypadEnter:
                return flags.isEmpty ? event : nil
            default:
                return nil
            }
        default:
            return event
        }
    }

    private func recordModifierChange(keyCode: UInt16, flags: NSEvent.ModifierFlags) {
        guard let key = Self.keys.first(where: { $0.code == Int(keyCode) }) else { return }
        guard AppShortcutModifiers(eventFlags: flags).contains(key.modifier) else {
            pressedKeys.remove(keyCode)
            return
        }

        let hasSideFlags = Self.keys.contains {
            $0.modifier == key.modifier && flags.rawValue & UInt($0.mask) != 0
        }
        // Some keyboards only report the family flag. A flagsChanged event then
        // toggles the named physical key, starting from its state at record time.
        let isDown = hasSideFlags ? flags.rawValue & UInt(key.mask) != 0 : !pressedKeys.contains(keyCode)
        if isDown {
            if pressedKeys.insert(keyCode).inserted { draft.insert(key.modifier) }
        } else {
            pressedKeys.remove(keyCode)
        }
    }
}
