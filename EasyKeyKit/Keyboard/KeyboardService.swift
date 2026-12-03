import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics
import EasyEngineCore
import Foundation

/// Public facade for the keyboard event tap, Vietnamese engine pipeline, and diagnostics.
///
/// The service is the legacy Accessibility backend. It never runs while the
/// saved backend is `nativeIME` or while EasyKey's InputMethodKit source is
/// selected, and it checks both conditions before any Accessibility query,
/// focus inspection, or tap installation.
@MainActor
public final class KeyboardService {
    public enum Health: String, Equatable, Sendable {
        case stopped
        case requestingPermission
        case active
        case degraded
        case failed
    }

    public struct Diagnostic: Equatable, Sendable {
        public enum Disposition: String, Sendable {
            case passed
            case suppressed
            case bypassed
            case selfPosted
            case disabled
        }

        public let eventType: UInt32
        public let disposition: Disposition
        public let outputCount: Int
        public let bundleIdentifier: String?
        public let callbackDurationNanoseconds: UInt64
    }

    /// Injectable seams for the Accessibility, input-source, and tap calls so
    /// the native-backend gate can be proven to make zero of them.
    public struct Collaborators {
        public var isAccessibilityTrusted: () -> Bool
        public var requestAccessibilityPrompt: () -> Void
        public var isNativeInputSourceSelected: () -> Bool
        /// Nil means “use the service's own event tap / source observer”.
        public var installTap: (() -> Bool)?
        public var tearDownTap: (() -> Void)?
        public var startInputSourceObservation: ((@escaping @MainActor () -> Void) -> Void)?
        public var stopInputSourceObservation: (() -> Void)?

        public init(
            isAccessibilityTrusted: @escaping () -> Bool,
            requestAccessibilityPrompt: @escaping () -> Void,
            isNativeInputSourceSelected: @escaping () -> Bool,
            installTap: (() -> Bool)? = nil,
            tearDownTap: (() -> Void)? = nil,
            startInputSourceObservation: ((@escaping @MainActor () -> Void) -> Void)? = nil,
            stopInputSourceObservation: (() -> Void)? = nil
        ) {
            self.isAccessibilityTrusted = isAccessibilityTrusted
            self.requestAccessibilityPrompt = requestAccessibilityPrompt
            self.isNativeInputSourceSelected = isNativeInputSourceSelected
            self.installTap = installTap
            self.tearDownTap = tearDownTap
            self.startInputSourceObservation = startInputSourceObservation
            self.stopInputSourceObservation = stopInputSourceObservation
        }
    }

    public static let defaultEmergencyPauseShortcut = Shortcut(
        keyCode: 35,
        modifiers: [.control, .option, .command]
    )

    public private(set) var health: Health = .stopped
    public var healthHandler: (@MainActor @Sendable (Health) -> Void)?
    public var pauseHandler: (@MainActor @Sendable (Bool) -> Void)?
    public var languageToggleHandler: (@MainActor @Sendable (InputLanguage) -> Void)?

    private enum DesiredServiceState {
        case stopped
        case running
        case paused
    }

    private let processingQueue = DispatchQueue(label: "com.easykey.keyboard-event-processing")
    private let eventTap: KeyboardEventTap
    private let pipeline: KeyboardInputPipeline
    private let diagnosticsRecorder = KeyboardDiagnosticsRecorder()
    private let collaborators: Collaborators

    private var didRequestAccessibilityPrompt = false
    private var isPaused = false
    private var desiredState: DesiredServiceState = .stopped
    private var settingsBackend: InputBackend
    /// Cached on the main actor: TIS is not safe to query from the event-tap
    /// callback thread, and a per-keystroke query would be wasteful.
    private var nativeSourceSelected = false
    private var isObservingInputSource = false

    public convenience init(settings: EasyKeySettings = .defaults) {
        self.init(settings: settings, collaborators: .production())
    }

    public init(settings: EasyKeySettings, collaborators: Collaborators) {
        eventTap = KeyboardEventTap(eventMask: KeyboardInputPipeline.makeEventMask())
        self.collaborators = collaborators
        pipeline = KeyboardInputPipeline(settings: settings)
        settingsBackend = settings.system.inputBackend
        eventTap.bind(to: self)
        pipeline.onTogglePause = { [weak self] in self?.togglePause() }
        pipeline.onLanguageToggleRequested = { [weak self] language in
            self?.languageToggleHandler?(language)
        }
    }

    deinit {
        eventTap.tearDown()
    }

    /// True when the legacy pipeline must not run: the saved backend is the
    /// native input method, or EasyKey's source is currently selected. Uses the
    /// cached source state so the tap callback never queries TIS.
    public var isSuppressedByNativeInputMethod: Bool {
        settingsBackend == .nativeIME || nativeSourceSelected
    }

    /// Re-reads the selected input source. Main-actor only.
    func refreshNativeSourceState() {
        nativeSourceSelected = collaborators.isNativeInputSourceSelected()
    }

    public func start() {
        AppLog.info(.keyboard, "KeyboardService start requested")
        refreshNativeSourceState()
        if desiredState != .paused {
            desiredState = .running
        }
        eventTap.installWorkspaceObserversIfNeeded(
            onSleep: { [weak self] in
                self?.handleSystemSleep()
            },
            onWake: { [weak self] in
                self?.handleSystemWake()
            }
        )
        guard !isSuppressedByNativeInputMethod else {
            suppressForNativeInputMethod()
            return
        }
        startInputSourceObservationIfNeeded()
        refreshInputSource()
        setActiveApplication(NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        startIfPermitted()
    }

    public func stop() {
        AppLog.info(.keyboard, "KeyboardService stop requested")
        desiredState = .stopped
        stopInputSourceObservationIfNeeded()
        tearDownEventTap()
        setHealth(.stopped)
    }

    public func requestAccessibilityPermission() {
        refreshNativeSourceState()
        guard !isSuppressedByNativeInputMethod else {
            suppressForNativeInputMethod()
            return
        }
        guard !collaborators.isAccessibilityTrusted() else {
            startIfPermitted()
            return
        }

        setHealth(.requestingPermission)
        AppLog.notice(.keyboard, "Requesting Accessibility permission")
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        collaborators.requestAccessibilityPrompt()
    }

    public func refreshPermission() {
        guard desiredState != .stopped else { return }
        refreshNativeSourceState()
        guard !isSuppressedByNativeInputMethod else {
            suppressForNativeInputMethod()
            return
        }
        guard collaborators.isAccessibilityTrusted() else {
            AppLog.notice(.keyboard, "Accessibility not trusted — event tap torn down")
            tearDownEventTap()
            setHealth(.requestingPermission)
            return
        }
        startIfPermitted()
    }

    public func update(settings: EasyKeySettings) {
        let backendChanged = settings.system.inputBackend != settingsBackend
        settingsBackend = settings.system.inputBackend
        refreshNativeSourceState()
        processingQueue.sync {
            pipeline.update(settings: settings)
        }
        guard backendChanged || isSuppressedByNativeInputMethod else { return }
        if isSuppressedByNativeInputMethod {
            suppressForNativeInputMethod()
        }
    }

    public func update(macros: [Macro]) {
        processingQueue.sync {
            pipeline.update(macros: macros)
        }
    }

    public var isComposing: Bool {
        processingQueue.sync {
            pipeline.isComposing
        }
    }

    public func setActiveApplication(_ bundleIdentifier: String?) {
        processingQueue.sync {
            pipeline.setActiveApplication(bundleIdentifier)
        }
    }

    public func refreshInputSource() {
        let foreignInputSource = KeyboardInputPipeline.isCurrentInputSourceForeign()
        processingQueue.sync {
            pipeline.setUsesForeignInputSource(foreignInputSource)
        }
    }

    public func resetSession() {
        processingQueue.sync {
            pipeline.resetSession()
        }
    }

    public func setCmdCDoublePressHandler(windowMs: Int, handler: @escaping @MainActor () -> Void) {
        processingQueue.sync {
            pipeline.setCmdCDoublePressHandler(windowMs: windowMs, handler: handler)
        }
    }

    public func clearCmdCDoublePressHandler() {
        processingQueue.sync {
            pipeline.clearCmdCDoublePressHandler()
        }
    }

    /// Test seam: whether a Command-C double-press handler is installed.
    var hasCmdCDoublePressHandler: Bool {
        processingQueue.sync { pipeline.hasCmdCDoublePressHandler }
    }

    public func medianCallbackLatencyNanoseconds() -> UInt64? {
        processingQueue.sync { diagnosticsRecorder.medianCallbackLatencyNanoseconds }
    }

    public func togglePause() {
        setPaused(!isPaused)
    }

    public func setPaused(_ paused: Bool) {
        guard !isSuppressedByNativeInputMethod else {
            isPaused = paused
            desiredState = paused ? .paused : .running
            suppressForNativeInputMethod()
            return
        }
        guard paused != isPaused else { return }
        isPaused = paused
        desiredState = paused ? .paused : .running
        AppLog.info(.keyboard, "Keyboard pause=\(paused)")
        if paused {
            tearDownEventTap()
            setHealth(.stopped)
        } else {
            startIfPermitted()
        }
        pauseHandler?(paused)
    }

    private func handleSystemSleep() {
        AppLog.notice(.keyboard, "System sleep — tearing down event tap")
        tearDownEventTap()
        if isSuppressedByNativeInputMethod {
            setHealth(.stopped)
            return
        }
        if desiredState == .running {
            setHealth(.degraded)
        } else {
            setHealth(.stopped)
        }
    }

    public func handleSystemWake() {
        AppLog.notice(.keyboard, "System wake — refreshing permission")
        refreshNativeSourceState()
        guard !isSuppressedByNativeInputMethod else {
            suppressForNativeInputMethod()
            return
        }
        refreshInputSource()
        startIfPermitted()
    }

    private func startIfPermitted() {
        guard desiredState == .running else {
            setHealth(.stopped)
            return
        }
        guard !isSuppressedByNativeInputMethod else {
            suppressForNativeInputMethod()
            return
        }
        guard collaborators.isAccessibilityTrusted() else {
            setHealth(.requestingPermission)
            return
        }
        guard !eventTap.isInstalled else {
            setHealth(.active)
            return
        }
        let installed = collaborators.installTap?() ?? (eventTap.isInstalled || eventTap.install())
        if installed {
            setHealth(.active)
        } else {
            AppLog.error(.keyboard, "CGEvent tap install failed")
            setHealth(.failed)
        }
    }

    func handleTapEvent(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // Notification-order guard: a source change can arrive after the tap
        // installed, so re-check before any pipeline work.
        if isSuppressedByNativeInputMethod {
            suppressForNativeInputMethod()
            return Unmanaged.passUnretained(event)
        }

        let startedAt = DispatchTime.now().uptimeNanoseconds
        let keyCode = KeyboardInputPipeline.keyCode(from: event)

        if KeySynthesizer.isSelfPosted(event) {
            record(type: type, disposition: .selfPosted, outputCount: 0, startedAt: startedAt)
            return Unmanaged.passUnretained(event)
        }

        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            AppLog.notice(.keyboard, "Event tap disabled type=\(type.rawValue); recovering")
            record(type: type, disposition: .disabled, outputCount: 0, startedAt: startedAt)
            recoverTapAfterDisable()
            return Unmanaged.passUnretained(event)
        }

        let result = processingQueue.sync { () -> KeyboardProcessResult in
            let result = pipeline.process(proxy: proxy, type: type, event: event, keyCode: keyCode)
            record(
                type: type,
                disposition: result.disposition,
                outputCount: result.outputCount,
                startedAt: startedAt
            )
            return result
        }
        return result.suppressesOriginal ? nil : Unmanaged.passUnretained(event)
    }

    private func recoverTapAfterDisable() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            tearDownEventTap()
            setHealth(.degraded)
            refreshPermission()
        }
    }

    /// Tears the legacy pipeline down and keeps it down while the native
    /// input method owns typing.
    private func suppressForNativeInputMethod() {
        AppLog.info(.keyboard, "Native input method active — legacy service suppressed")
        stopInputSourceObservationIfNeeded()
        tearDownEventTap()
        resetSession()
        if health != .stopped {
            setHealth(.stopped)
        }
    }

    private func tearDownEventTap() {
        if let tearDown = collaborators.tearDownTap {
            tearDown()
        } else {
            eventTap.tearDown()
        }
    }

    private func startInputSourceObservationIfNeeded() {
        guard !isObservingInputSource else { return }
        isObservingInputSource = true
        let handler: @MainActor () -> Void = { [weak self] in self?.handleInputSourceChange() }
        if let start = collaborators.startInputSourceObservation {
            start(handler)
        } else {
            KeyboardInputSourceObservation.start(handler: handler)
        }
    }

    private func stopInputSourceObservationIfNeeded() {
        guard isObservingInputSource else { return }
        isObservingInputSource = false
        if let stop = collaborators.stopInputSourceObservation {
            stop()
        } else {
            KeyboardInputSourceObservation.stop()
        }
    }

    private func handleInputSourceChange() {
        refreshNativeSourceState()
        guard isSuppressedByNativeInputMethod else {
            refreshInputSource()
            refreshPermission()
            return
        }
        suppressForNativeInputMethod()
    }

    private func record(
        type: CGEventType,
        disposition: Diagnostic.Disposition,
        outputCount: Int,
        startedAt: UInt64
    ) {
        diagnosticsRecorder.record(
            typeRawValue: type.rawValue,
            disposition: disposition,
            outputCount: outputCount,
            bundleIdentifier: pipeline.activeApplicationBundleIdentifier,
            startedAt: startedAt
        )
    }

    private func setHealth(_ newValue: Health) {
        if health != newValue {
            AppLog.info(.keyboard, "Health \(health.rawValue) → \(newValue.rawValue)")
        }
        health = newValue
        healthHandler?(newValue)
    }
}

public extension KeyboardService.Collaborators {
    /// Production wiring: real Accessibility and TIS calls; tap install and
    /// source observation stay on the service's own objects.
    static func production() -> Self {
        Self(
            isAccessibilityTrusted: { AXIsProcessTrusted() },
            requestAccessibilityPrompt: {
                let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary)
            },
            isNativeInputSourceSelected: {
                KeyboardInputSourceInspector.isCurrentInputSourceEasyKey()
            }
        )
    }
}
