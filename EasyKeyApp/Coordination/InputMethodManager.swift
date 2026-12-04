import AppKit
import Carbon.HIToolbox
import Combine
import EasyEngineCore
import EasyKeyKit
import Foundation

/// Owns the native input-method lifecycle: installation, Text Input Sources
/// selection, and the source observers that keep EasyKey's two backends from
/// running at once.
///
/// Backend changes are serialized through `chain`; callers cannot overlap two
/// TIS selections or two bundle replacements.
@MainActor
final class InputMethodManager: ObservableObject {
    enum SetupState: Equatable {
        case notInstalled
        case installedButUnselected
        case selected
        case updating
        case needsLogin
        case failed(String)
    }

    struct Dependencies {
        var installer: InputMethodInstaller
        var isSourceInstalled: () -> Bool
        var isSourceSelected: () -> Bool
        var isSourceEnabled: () -> Bool
        var enableSource: () -> OSStatus
        var selectSource: () -> OSStatus
        var selectASCIIFallback: () -> Bool
        var persistBackend: (InputBackend) async -> Void
        var startSourceObservation: (@escaping @MainActor () -> Void) -> Void
        var stopSourceObservation: () -> Void
        var currentBackend: () -> InputBackend

        /// Production resolves every collaborator from the live system. The
        /// saved backend comes from the same settings document the app and the
        /// IME share; a constant here made `reconcileSavedBackend()` read
        /// "accessibility" and switch a native-mode user away from the input
        /// method on every launch.
        @MainActor static func production(
            savedBackend: @escaping () -> InputBackend = InputMethodManager.savedBackendFromDisk
        ) -> Dependencies {
            let identifier = AppIdentifiers.inputMethod
            return Dependencies(
                installer: InputMethodInstaller(),
                isSourceInstalled: {
                    EasyKeyInputSourceStatus.inputSource(withID: identifier) != nil
                },
                isSourceSelected: {
                    guard let source = EasyKeyInputSourceStatus.inputSource(withID: identifier) else { return false }
                    return EasyKeyInputSourceStatus.isSelected(source)
                },
                isSourceEnabled: {
                    guard let source = EasyKeyInputSourceStatus.inputSource(withID: identifier) else { return false }
                    return EasyKeyInputSourceStatus.isEnabled(source)
                },
                enableSource: {
                    guard let source = EasyKeyInputSourceStatus.inputSource(withID: identifier) else {
                        return OSStatus(paramErr)
                    }
                    return EasyKeyInputSourceStatus.enable(source)
                },
                selectSource: {
                    guard let source = EasyKeyInputSourceStatus.inputSource(withID: identifier) else {
                        return OSStatus(paramErr)
                    }
                    return EasyKeyInputSourceStatus.select(source)
                },
                selectASCIIFallback: {
                    EasyKeyInputSourceStatus.selectASCIIFallback()
                },
                persistBackend: { _ in },
                startSourceObservation: { handler in
                    KeyboardInputSourceObservation.start(handler: handler)
                },
                stopSourceObservation: {
                    KeyboardInputSourceObservation.stop()
                },
                currentBackend: savedBackend
            )
        }
    }

    @Published private(set) var setupState: SetupState = .notInstalled
    @Published private(set) var isTransitioning = false
    @Published private(set) var selectedBackend: InputBackend

    /// Test seam: forces a setup state so views that render it can be covered
    /// without driving real Text Input Sources transitions.
    func setSetupStateForTesting(_ state: SetupState) {
        setupState = state
    }

    /// Set by the coordinator: the single writer for the backend preference.
    var onChangeBackend: ((InputBackend) async -> Void)?
    /// Set by the coordinator: apply capability and lifecycle changes.
    var onCapabilitiesChanged: ((InputCapabilities) -> Void)?

    private let dependencies: Dependencies
    private var chain: Task<Void, Never>?
    private var queuedRequest: InputBackend?
    private var isObserving = false
    private var started = false

    init(dependencies: Dependencies? = nil, initialBackend: InputBackend = .accessibility) {
        let dependencies = dependencies ?? .production()
        self.dependencies = dependencies
        selectedBackend = initialBackend
    }

    var installer: InputMethodInstaller {
        dependencies.installer
    }

    var isStarted: Bool {
        started
    }

    var currentCapabilities: InputCapabilities {
        InputCapabilities(
            backend: selectedBackend,
            nativeSourceSelected: dependencies.isSourceSelected()
        )
    }

    func start() {
        guard !started else { return }
        started = true
        refreshSetupState()
        // Repair a stale or missing installed copy. The comparison is over
        // bundle content, not CFBundleVersion: a rebuild that kept the same
        // build number otherwise left an old binary running forever, which is
        // how an IME that no longer composes Vietnamese survived an update.
        if dependencies.installer.isInstalled, dependencies.installer.needsUpdate {
            enqueue { [weak self] in
                await self?.updateInstalledCopy()
            }
        }
        if !isObserving {
            isObserving = true
            dependencies.startSourceObservation { [weak self] in
                self?.sourceDidChange()
            }
        }
    }

    /// Saved backend is native but the source is not what macOS is typing with.
    /// Without this the host suppresses the Accessibility tap and the IME types
    /// nothing, so the user sees "native is selected" and no Vietnamese.
    var needsNativeSourceReconciliation: Bool {
        selectedBackend == .nativeIME
            && dependencies.isSourceInstalled()
            && !dependencies.isSourceSelected()
    }

    /// Re-enables and re-selects EasyKey's source when the saved backend is
    /// native but macOS is typing with something else.
    ///
    /// Queued through the same chain as every other transition so it cannot
    /// interleave with `reconcileSavedBackend()`; whichever runs last wins, and
    /// both are idempotent when the source is already selected.
    func reconcileNativeSource() {
        guard needsNativeSourceReconciliation else { return }
        enqueue { [weak self] in
            guard let self, needsNativeSourceReconciliation else { return }
            _ = dependencies.enableSource()
            _ = dependencies.selectSource()
            refreshSetupState()
            onCapabilitiesChanged?(currentCapabilities)
        }
    }

    func stop() {
        guard started else { return }
        started = false
        queuedRequest = nil
        chain?.cancel()
        chain = nil
        isTransitioning = false
        if isObserving {
            isObserving = false
            dependencies.stopSourceObservation()
        }
    }

    /// Awaits the in-flight transition so shutdown cannot race a bundle swap.
    func awaitShutdown() async {
        await chain?.value
    }

    /// Switches backends. Requests queue behind the running transition and the
    /// newest one wins.
    func selectBackend(_ backend: InputBackend) {
        queuedRequest = backend
        guard chain == nil else { return }
        enqueue { [weak self] in
            guard let self else { return }
            while let next = queuedRequest {
                queuedRequest = nil
                await applyBackend(next)
            }
        }
    }

    func retrySetup() async {
        enqueue { [weak self] in
            await self?.applyBackend(self?.selectedBackend ?? .accessibility)
        }
    }

    /// Backends are keyed by the saved preference; import/reset can change it
    /// without a picker interaction.
    func reconcileSavedBackend() {
        let saved = dependencies.currentBackend()
        guard saved != selectedBackend, chain == nil else { return }
        enqueue { [weak self] in
            guard let self else { return }
            await applyBackend(saved)
        }
    }

    // MARK: - Transition

    private func enqueue(_ operation: @escaping @MainActor () async -> Void) {
        let previous = chain
        isTransitioning = true
        let task = Task { @MainActor in
            _ = await previous?.value
            guard !Task.isCancelled else { return }
            await operation()
        }
        chain = task
        Task { @MainActor in
            await task.value
            if self.chain == task {
                self.chain = nil
                self.isTransitioning = false
            }
        }
    }

    private func applyBackend(_ backend: InputBackend) async {
        onCapabilitiesChanged?(
            InputCapabilities(backend: backend, nativeSourceSelected: dependencies.isSourceSelected())
        )
        switch backend {
        case .nativeIME:
            await applyNativeBackend()
        case .accessibility:
            await applyAccessibilityBackend()
        }
    }

    private func applyNativeBackend() async {
        setupState = .updating
        await dependencies.persistBackend(.nativeIME)
        selectedBackend = .nativeIME
        onCapabilitiesChanged?(currentCapabilities)

        do {
            try dependencies.installer.installOrUpdate()
        } catch {
            setupState = .failed(error.localizedDescription)
            onCapabilitiesChanged?(currentCapabilities)
            return
        }
        guard dependencies.isSourceInstalled() else {
            setupState = .needsLogin
            onCapabilitiesChanged?(currentCapabilities)
            return
        }
        if !dependencies.isSourceEnabled() {
            let status = dependencies.enableSource()
            guard status == noErr else {
                setupState = .failed(InputMethodInstallError.enableFailed(status).localizedDescription)
                onCapabilitiesChanged?(currentCapabilities)
                return
            }
        }
        let status = dependencies.selectSource()
        guard status == noErr, dependencies.isSourceSelected() else {
            setupState = .failed(
                status == noErr
                    ? InputMethodInstallError.notEnumerated.localizedDescription
                    : InputMethodInstallError.selectFailed(status).localizedDescription
            )
            onCapabilitiesChanged?(currentCapabilities)
            return
        }
        setupState = .selected
        onCapabilitiesChanged?(currentCapabilities)
    }

    private func applyAccessibilityBackend() async {
        setupState = .updating
        if dependencies.isSourceSelected() {
            guard dependencies.selectASCIIFallback(), !dependencies.isSourceSelected() else {
                setupState = .failed("Select another keyboard input source to leave EasyKey's input method.")
                onCapabilitiesChanged?(currentCapabilities)
                return
            }
        }
        selectedBackend = .accessibility
        await dependencies.persistBackend(.accessibility)
        refreshSetupState()
        onCapabilitiesChanged?(currentCapabilities)
    }

    private func updateInstalledCopy() async {
        setupState = .updating
        do {
            try dependencies.installer.installOrUpdate()
        } catch {
            setupState = .failed(error.localizedDescription)
            return
        }
        // Replacing the bundle terminates the running IME, and macOS does not
        // resume the previous source on its own. Re-enable and re-select so the
        // user keeps typing Vietnamese without opening System Settings.
        if selectedBackend == .nativeIME {
            _ = dependencies.enableSource()
            _ = dependencies.selectSource()
        }
        refreshSetupState()
        onCapabilitiesChanged?(currentCapabilities)
    }

    private func sourceDidChange() {
        refreshSetupState()
        onCapabilitiesChanged?(currentCapabilities)
    }

    private func refreshSetupState() {
        if dependencies.isSourceSelected() {
            setupState = .selected
        } else if dependencies.installer.isInstalled || dependencies.isSourceInstalled() {
            setupState = .installedButUnselected
        } else {
            setupState = .notInstalled
        }
    }

    /// Reads the saved backend from the shared settings document without
    /// creating a writer. `reconcileSavedBackend()` uses this so a launch can
    /// tell "native was saved" from the straight-Accessibility default.
    @MainActor static func savedBackendFromDisk() -> InputBackend {
        guard let data = try? Data(contentsOf: SettingsRepository.defaultFileURL),
              let settings = SettingsRepository.decode(data)
        else {
            return .accessibility
        }
        return settings.system.inputBackend
    }
}
