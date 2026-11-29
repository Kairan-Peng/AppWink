import AppKit
import ApplicationServices
import AppWinkCore

private let hideConfirmationDelay: TimeInterval = 0.05
private let hideConfirmationAttempts = 6

func appendDecisionTrace(_ line: String) {
    guard let path = ProcessInfo.processInfo.environment["APPWINK_DECISION_TRACE_FILE"],
          !path.isEmpty,
          let data = "\(line)\n".data(using: .utf8) else {
        return
    }

    if !FileManager.default.fileExists(atPath: path) {
        FileManager.default.createFile(atPath: path, contents: nil)
    }

    guard let fileHandle = FileHandle(forWritingAtPath: path) else {
        return
    }

    defer {
        try? fileHandle.close()
    }

    do {
        try fileHandle.seekToEnd()
        try fileHandle.write(contentsOf: data)
    } catch {
        return
    }
}

private func describeApplicationToggleDecision(_ decision: ApplicationToggleDecision) -> String {
    switch decision {
    case .hide:
        return "hide"
    case .systemEquivalentActivate:
        return "systemEquivalentActivate"
    }
}

/// 描述一次应用切换动作最终呈现给用户的结果。
enum ApplicationToggleResult {
    case activated(String)
    case hidden(String)

    var message: String {
        switch self {
        case .activated(let name):
            return LocalizationManager.shared.string(for: .activated).replacingOccurrences(of: "%@", with: name)
        case .hidden(let name):
            return LocalizationManager.shared.string(for: .hidden).replacingOccurrences(of: "%@", with: name)
        }
    }
}

/// 窗口切换过程中可能出现的业务级错误，用于统一给 UI 反馈友好提示。
enum ApplicationToggleError: LocalizedError {
    case applicationUnavailable(String)
    case launchFailed(String)
    case activationFailed(String)
    case hideFailed(String)

    var errorDescription: String? {
        switch self {
        case .applicationUnavailable(let name):
            return LocalizationManager.shared.string(for: .applicationUnavailable).replacingOccurrences(of: "%@", with: name)
        case .launchFailed(let name):
            return LocalizationManager.shared.string(for: .launchFailed).replacingOccurrences(of: "%@", with: name)
        case .activationFailed(let name):
            return LocalizationManager.shared.string(for: .activationFailed).replacingOccurrences(of: "%@", with: name)
        case .hideFailed(let name):
            return LocalizationManager.shared.string(for: .hideFailed).replacingOccurrences(of: "%@", with: name)
        }
    }
}

@MainActor
/// 负责探测应用状态并执行激活或隐藏的核心运行时服务。
final class ApplicationToggleService: ApplicationToggleServicing {
    private let decisionPolicy: ApplicationToggleDecisionPolicy
    private let systemEquivalentActivator: SystemEquivalentActivator
    private let performanceDiagnosticsRecorder: PerformanceDiagnosticsRecorder

    init(
        decisionPolicy: ApplicationToggleDecisionPolicy = ApplicationToggleDecisionPolicy(),
        systemEquivalentActivator: SystemEquivalentActivator? = nil,
        performanceDiagnosticsRecorder: PerformanceDiagnosticsRecorder = .shared
    ) {
        self.decisionPolicy = decisionPolicy
        self.performanceDiagnosticsRecorder = performanceDiagnosticsRecorder
        self.systemEquivalentActivator = systemEquivalentActivator ?? SystemEquivalentActivator(
            performanceDiagnosticsRecorder: performanceDiagnosticsRecorder
        )
    }

    /// 在 trigger 时刻冻结 runtime 决策，供上层选择立即执行还是下一轮 runloop 再执行。
    func prepareToggle(
        application: ManagedApplication,
        frontmostProcessIdentifier: pid_t? = nil,
        invocationSource: ToggleInvocationSource = .manual
    ) -> PreparedApplicationToggle {
        let baseMetadata = toggleMetadata(
            application: application,
            invocationSource: invocationSource
        )

        return performanceDiagnosticsRecorder.measure(
            category: .hotkey,
            name: "prepareToggle",
            metadata: baseMetadata
        ) {
            makePreparedToggle(
                application: application,
                frontmostProcessIdentifier: frontmostProcessIdentifier,
                invocationSource: invocationSource,
                baseMetadata: baseMetadata
            )
        }
    }

    private func makePreparedToggle(
        application: ManagedApplication,
        frontmostProcessIdentifier: pid_t?,
        invocationSource: ToggleInvocationSource,
        baseMetadata: [String: String]
    ) -> PreparedApplicationToggle {
        let appName = localizedDisplayName(for: application)

        guard let url = application.resolvedURL() else {
            performanceDiagnosticsRecorder.recordEvent(
                category: .hotkey,
                name: "prepareToggleUnavailable",
                metadata: baseMetadata.merging(["failureCategory": "applicationUnavailable"]) { _, new in new }
            )
            return PreparedApplicationToggle(executionTiming: .immediate) { completion in
                completion(.failure(.applicationUnavailable(appName)))
            }
        }

        let runningApplications: [NSRunningApplication] = performanceDiagnosticsRecorder.measure(
            category: .hotkey,
            name: "runningApplicationLookup",
            metadata: baseMetadata
        ) {
            self.runningApplications(for: application)
        }
        let frontmostTarget = frontmostApplication(
            in: runningApplications,
            frontmostProcessIdentifier: frontmostProcessIdentifier
        )
        let runningApplication = frontmostTarget ?? runningApplications.first
        let isTargetRunning = runningApplication != nil
        let bundleIdentifier = effectiveBundleIdentifier(
            for: application,
            runningApplication: runningApplication
        )
        let isFinder = isFinderApplication(
            application: application,
            runningApplication: runningApplication
        )
        var runtimeMetadata = baseMetadata
        runtimeMetadata["bundleIdentifier"] = bundleIdentifier ?? "nil"
        runtimeMetadata["isFinder"] = String(isFinder)
        runtimeMetadata["isTargetRunning"] = String(isTargetRunning)
        runtimeMetadata["runningApplicationCount"] = String(runningApplications.count)

        let hasApplicationWindow: Bool = performanceDiagnosticsRecorder.measure(
            category: .hotkey,
            name: "presentationProbeSnapshot",
            metadata: runtimeMetadata
        ) {
            guard let frontmostTarget else {
                return false
            }
            return self.hasApplicationWindow(for: frontmostTarget, isFinder: isFinder)
        }
        let decision = performanceDiagnosticsRecorder.measure(
            category: .hotkey,
            name: "decisionPolicy",
            metadata: runtimeMetadata
        ) {
            decisionPolicy.decision(
                isTargetFrontmost: frontmostTarget != nil,
                hasApplicationWindow: hasApplicationWindow
            )
        }
        let executionTiming: PreparedApplicationToggleExecutionTiming =
            decision == .systemEquivalentActivate ? .nextRunLoop : .immediate

        appendDecisionTrace(
            "toggleDecision app=\(appName) bundle=\(bundleIdentifier ?? "nil") invocation=\(String(describing: invocationSource)) running=\(isTargetRunning) frontmost=\(frontmostTarget != nil) isFinder=\(isFinder) hasApplicationWindow=\(hasApplicationWindow) decision=\(describeApplicationToggleDecision(decision))"
        )

        return PreparedApplicationToggle(executionTiming: executionTiming) { completion in
            switch decision {
            case .hide:
                self.hideFrontmostApplication(
                    runningApplication: frontmostTarget,
                    application: application,
                    invocationSource: invocationSource,
                    completion: completion
                )
            case .systemEquivalentActivate:
                self.performSystemEquivalentActivation(
                    applicationURL: url,
                    appName: appName,
                    bundleIdentifier: bundleIdentifier,
                    invocationSource: invocationSource,
                    wasRunning: isTargetRunning,
                    completion: completion
                )
            }
        }
    }

    private func isFinderApplication(
        application: ManagedApplication,
        runningApplication: NSRunningApplication?
    ) -> Bool {
        (runningApplication?.bundleIdentifier ?? application.bundleIdentifier) == "com.apple.finder"
    }

    private func performSystemEquivalentActivation(
        applicationURL: URL,
        appName: String,
        bundleIdentifier: String?,
        invocationSource: ToggleInvocationSource,
        wasRunning: Bool,
        completion: @escaping @MainActor (Result<ApplicationToggleResult, ApplicationToggleError>) -> Void
    ) {
        let metadata = toggleMetadata(
            appName: appName,
            bundleIdentifier: bundleIdentifier,
            invocationSource: invocationSource
        ).merging([
            "wasRunning": String(wasRunning),
        ]) { _, new in new }
        performanceDiagnosticsRecorder.recordEvent(
            category: .hotkey,
            name: "systemEquivalentActivationRequest",
            metadata: metadata
        )
        systemEquivalentActivator.activate(applicationURL: applicationURL) { result in
            Task { @MainActor in
                switch result {
                case .activated:
                    completion(.success(.activated(appName)))
                case .failed:
                    completion(.failure(wasRunning ? .activationFailed(appName) : .launchFailed(appName)))
                }
            }
        }
    }

    /// 优先通过 bundle identifier 查找运行实例，找不到时再退化到 bundle URL 比对。
    func runningApplications(for application: ManagedApplication) -> [NSRunningApplication] {
        if let bundleIdentifier = application.bundleIdentifier, !bundleIdentifier.isEmpty {
            let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
            if !apps.isEmpty {
                return apps
            }
        }

        guard let resolvedURL = application.resolvedURL()?.standardizedFileURL else {
            return []
        }

        return NSWorkspace.shared.runningApplications.filter { runningApplication in
            runningApplication.bundleURL?.standardizedFileURL == resolvedURL
        }
    }

    private func toggleMetadata(
        application: ManagedApplication,
        invocationSource: ToggleInvocationSource
    ) -> [String: String] {
        toggleMetadata(
            appName: application.displayName,
            bundleIdentifier: application.bundleIdentifier,
            invocationSource: invocationSource
        )
    }

    private func localizedDisplayName(for application: ManagedApplication) -> String {
        application.localizedDisplayName(for: LocalizationManager.shared.currentLanguage)
    }

    private func toggleMetadata(
        appName: String,
        bundleIdentifier: String?,
        invocationSource: ToggleInvocationSource
    ) -> [String: String] {
        var metadata = [
            "appDisplayName": appName,
            "invocationSource": invocationSource == .hotKey ? "hotKey" : "manual",
        ]
        if let bundleIdentifier, !bundleIdentifier.isEmpty {
            metadata["bundleIdentifier"] = bundleIdentifier
        }
        return metadata
    }

    private func copyAXAttribute(
        _ attribute: String,
        from element: AXUIElement,
        visibilityGroup: String? = nil
    ) -> (status: AXError, value: CFTypeRef?) {
        var metadata = ["attribute": attribute]
        if let visibilityGroup {
            metadata["visibilityGroup"] = visibilityGroup
        }

        let intervalToken = performanceDiagnosticsRecorder.beginInterval(
            category: .systemQuery,
            name: "axCopyAttribute",
            metadata: metadata
        )
        var rawValue: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(
            element,
            attribute as CFString,
            &rawValue)

        if intervalToken != nil, status != .success {
            performanceDiagnosticsRecorder.recordEvent(
                category: .systemQuery,
                name: "axCopyAttribute.failure",
                metadata: metadata.merging(["statusCode": String(status.rawValue)]) { _, new in new }
            )
        }
        performanceDiagnosticsRecorder.endInterval(intervalToken)

        return (status, rawValue)
    }

    private func copyWindowInfo(
        option: CGWindowListOption,
        visibilityGroup: String? = nil
    ) -> [[String: Any]]? {
        var metadata = ["option": String(option.rawValue)]
        if let visibilityGroup {
            metadata["visibilityGroup"] = visibilityGroup
        }

        let intervalToken = performanceDiagnosticsRecorder.beginInterval(
            category: .systemQuery,
            name: "windowListCopy",
            metadata: metadata
        )
        let windowInfoList = CGWindowListCopyWindowInfo(
            option,
            kCGNullWindowID
        ) as? [[String: Any]]

        if intervalToken != nil, windowInfoList == nil {
            performanceDiagnosticsRecorder.recordEvent(
                category: .systemQuery,
                name: "windowListCopy.failure",
                metadata: metadata
            )
        }
        performanceDiagnosticsRecorder.endInterval(intervalToken)

        return windowInfoList
    }

    /// Freeze the focused instance at keypress so probing and hiding use the same PID.
    func frontmostApplication(
        in runningApplications: [NSRunningApplication],
        frontmostProcessIdentifier: pid_t?
    ) -> NSRunningApplication? {
        if let pid = frontmostProcessIdentifier ?? NSWorkspace.shared.frontmostApplication?.processIdentifier {
            return runningApplications.first { $0.processIdentifier == pid }
        }

        return runningApplications.first(where: isAccessibilityFrontmost)
            ?? runningApplications.first(where: \.isActive)
    }

    private func hideFrontmostApplication(
        runningApplication: NSRunningApplication?,
        application: ManagedApplication,
        invocationSource: ToggleInvocationSource,
        completion: @escaping @MainActor (Result<ApplicationToggleResult, ApplicationToggleError>) -> Void
    ) {
        let appName = localizedDisplayName(for: application)

        guard let runningApplication else {
            completion(.failure(.applicationUnavailable(appName)))
            return
        }

        let didRequestHide = runningApplication.hide()
        performanceDiagnosticsRecorder.recordEvent(
            category: .hotkey,
            name: "hideRequest",
            metadata: toggleMetadata(
                application: application,
                invocationSource: invocationSource
            ).merging([
                "bundleIdentifier": runningApplication.bundleIdentifier ?? application.bundleIdentifier ?? "nil",
                "hideReturn": String(didRequestHide),
            ]) { _, new in new }
        )

        appendDecisionTrace(
            "hideFrontmostApplication request app=\(appName) pid=\(runningApplication.processIdentifier) hideReturn=\(didRequestHide) hidden=\(runningApplication.isHidden) active=\(runningApplication.isActive)"
        )

        confirmHiddenState(
            runningApplication: runningApplication,
            appName: appName,
            invocationSource: invocationSource,
            didRequestHide: didRequestHide,
            remainingAttempts: hideConfirmationAttempts,
            completion: completion)
    }

    private func confirmHiddenState(
        runningApplication: NSRunningApplication,
        appName: String,
        invocationSource: ToggleInvocationSource,
        didRequestHide: Bool,
        remainingAttempts: Int,
        completion: @escaping @MainActor (Result<ApplicationToggleResult, ApplicationToggleError>) -> Void
    ) {
        performanceDiagnosticsRecorder.recordEvent(
            category: .hotkey,
            name: "hideConfirmationAttempt",
            metadata: toggleMetadata(
                appName: appName,
                bundleIdentifier: runningApplication.bundleIdentifier,
                invocationSource: invocationSource
            ).merging([
                "remainingAttempts": String(remainingAttempts),
                "isHidden": String(runningApplication.isHidden),
            ]) { _, new in new }
        )

        if runningApplication.isHidden {
            appendDecisionTrace(
                "hideFrontmostApplication confirmed app=\(appName) pid=\(runningApplication.processIdentifier) hideReturn=\(didRequestHide) remainingAttempts=\(remainingAttempts)"
            )
            completion(.success(.hidden(appName)))
            return
        }

        guard remainingAttempts > 0 else {
            appendDecisionTrace(
                "hideFrontmostApplication failed app=\(appName) pid=\(runningApplication.processIdentifier) hideReturn=\(didRequestHide) hidden=\(runningApplication.isHidden) active=\(runningApplication.isActive) frontmost=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "nil")"
            )
            completion(.failure(.hideFailed(appName)))
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + hideConfirmationDelay) { [weak self] in
            guard let self else {
                return
            }

            self.confirmHiddenState(
                runningApplication: runningApplication,
                appName: appName,
                invocationSource: invocationSource,
                didRequestHide: didRequestHide,
                remainingAttempts: remainingAttempts - 1,
                completion: completion)
        }
    }

    private func effectiveBundleIdentifier(
        for application: ManagedApplication,
        runningApplication: NSRunningApplication?
    ) -> String? {
        if let bundleIdentifier = application.bundleIdentifier,
           !bundleIdentifier.isEmpty {
            return bundleIdentifier
        }

        if let bundleIdentifier = runningApplication?.bundleIdentifier,
           !bundleIdentifier.isEmpty {
            return bundleIdentifier
        }

        return nil
    }

    private func windowFrame(for window: AXUIElement) -> CGRect? {
        let positionResult = copyAXAttribute(kAXPositionAttribute, from: window)
        let sizeResult = copyAXAttribute(kAXSizeAttribute, from: window)

        guard positionResult.status == .success,
              sizeResult.status == .success,
              let positionValue = positionResult.value,
              let sizeValue = sizeResult.value,
              CFGetTypeID(positionValue) == AXValueGetTypeID(),
              CFGetTypeID(sizeValue) == AXValueGetTypeID() else {
            return nil
        }

        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(
            unsafeDowncast(positionValue, to: AXValue.self),
            .cgPoint,
            &origin),
            AXValueGetValue(
                unsafeDowncast(sizeValue, to: AXValue.self),
                .cgSize,
                &size) else {
            return nil
        }

        return CGRect(origin: origin, size: size)
    }

    private func hasApplicationWindow(for application: NSRunningApplication, isFinder: Bool) -> Bool {
        let pid = application.processIdentifier
        var axWindowCount: Int?
        var auxiliaryFrames: [CGRect] = []
        if isAccessibilityPermissionGranted() {
            let result = copyAXAttribute(kAXWindowsAttribute, from: AXUIElementCreateApplication(pid))
            if result.status == .success, let windows = result.value as? [AXUIElement] {
                axWindowCount = windows.count
                for window in windows {
                    let subrole = copyAXAttribute(kAXSubroleAttribute, from: window).value as? String
                    if AppPresentationProbe.isApplicationWindow(
                        subrole: subrole, isFinder: isFinder, hasCloseButton: hasWindowCloseButton(window)
                    ) {
                        return true
                    }
                    if let frame = windowFrame(for: window) {
                        auxiliaryFrames.append(frame)
                    }
                }
            }
        }

        let bridge = WindowSpaceBridge.live
        let windows = copyWindowInfo(
            option: [.optionAll, .excludeDesktopElements],
            visibilityGroup: isFinder ? "finder" : "nonFinder"
        ) ?? []
        return AppPresentationProbe().hasWindowServerWindow(
            in: windows,
            pid: pid,
            isFinder: isFinder,
            auxiliaryFrames: auxiliaryFrames,
            axWindowCount: axWindowCount,
            currentSpaceIDs: axWindowCount != nil ? bridge.currentSpaceIDs() : [],
            spacesForWindow: bridge.spaceIDs(containing:)
        )
    }

    /// 辅助功能能提供比 `NSRunningApplication.isActive` 更可靠的前台判断。
    private func isAccessibilityFrontmost(_ runningApplication: NSRunningApplication) -> Bool {
        guard isAccessibilityPermissionGranted() else {
            return false
        }

        let appElement = AXUIElementCreateApplication(runningApplication.processIdentifier)
        let result = copyAXAttribute(kAXFrontmostAttribute, from: appElement)

        guard result.status == .success,
              let value = result.value as? NSNumber else {
            return false
        }

        return value.boolValue
    }

    private func hasWindowCloseButton(_ window: AXUIElement) -> Bool {
        let result = copyAXAttribute(kAXCloseButtonAttribute, from: window)

        return result.status == .success && result.value != nil
    }

    /// 权限检查封装成单点，便于未来替换为带缓存或埋点的实现。
    private func isAccessibilityPermissionGranted() -> Bool {
        AccessibilityPermissionChecker.isGranted()
    }
}
