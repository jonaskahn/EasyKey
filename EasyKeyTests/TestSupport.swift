import AppKit
import EasyEngineCore
@testable import EasyKey
import EasyKeyKit
import Foundation

@MainActor
final class TestTranslationCapture: TranslationActivationCapturing {
    var previousApplication: NSRunningApplication?
    var result = SelectedTextCaptureResult(text: "", source: .blank, accessibilityResult: .absent)
    var onCapture: (() -> Void)?
    private(set) var captureCount = 0

    func capture() -> SelectedTextCaptureResult {
        captureCount += 1
        onCapture?()
        return result
    }
}

final class TestTranslationHotKeyRegistrar: TranslationHotKeyRegistering {
    var shouldRegister = true
    private(set) var registerCount = 0
    private(set) var unregisterCount = 0
    private(set) var shutdownCount = 0
    private(set) var handler: (@MainActor () -> Void)?

    func register(
        keyCode _: UInt32,
        modifiers _: UInt32,
        identity _: TranslationHotKeyIdentity,
        handler: @escaping @MainActor () -> Void
    ) -> Bool {
        registerCount += 1
        guard shouldRegister else { return false }
        self.handler = handler
        return true
    }

    func unregister(identity _: TranslationHotKeyIdentity) {
        unregisterCount += 1
        handler = nil
    }

    func shutdown() {
        shutdownCount += 1
        handler = nil
    }
}

@MainActor
enum TestInputMethodFakes {
    /// Fake manager with no filesystem replacement and no real TIS calls.
    ///
    /// The boolean knobs let tests drive the manager into each visible setup
    /// state (selected, needs-login, installed-but-unselected, failed) without
    /// touching Text Input Sources.
    static func makeManager(
        initialBackend: InputBackend = .accessibility,
        sourceInstalled: Bool = true,
        sourceSelected: Bool = false,
        sourceEnabled: Bool = true,
        selectSucceeds: Bool = true,
        bundledCopyExists: Bool = true,
        observation: @escaping (@escaping @MainActor () -> Void) -> Void = { _ in }
    ) -> InputMethodManager {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("InputMethodFake-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bundledURL = directory.appendingPathComponent("source.app")
        if bundledCopyExists {
            try? FileManager.default.createDirectory(at: bundledURL, withIntermediateDirectories: true)
        }
        let installer = InputMethodInstaller(dependencies: InputMethodInstaller.Dependencies(
            bundledBundleURL: bundledURL,
            destinationURL: directory.appendingPathComponent("installed.app"),
            fileManager: .default,
            register: { _ in },
            verifySignature: { _ in },
            terminateProcesses: { _ in true },
            isOwnedCopy: { _ in true },
            installedVersion: { _ in nil },
            bundledVersion: { _ in "15" }
        ))
        let selected = MutableBool(sourceSelected)
        let enabled = MutableBool(sourceEnabled)
        return InputMethodManager(
            dependencies: InputMethodManager.Dependencies(
                installer: installer,
                isSourceInstalled: { sourceInstalled },
                isSourceSelected: { selected.value },
                isSourceEnabled: { enabled.value },
                enableSource: {
                    enabled.value = true
                    return noErr
                },
                selectSource: {
                    guard selectSucceeds else { return OSStatus(paramErr) }
                    selected.value = true
                    return noErr
                },
                selectASCIIFallback: {
                    selected.value = false
                    return true
                },
                persistBackend: { _ in },
                startSourceObservation: observation,
                stopSourceObservation: {},
                currentBackend: { initialBackend }
            ),
            initialBackend: initialBackend
        )
    }
}

/// Reference box so the fake manager's Text Input Sources closures observe
/// mutations made after the dependency closures were captured.
@MainActor
final class MutableBool {
    var value: Bool
    init(_ value: Bool) {
        self.value = value
    }
}

enum TestCoordinatorFactory {
    @MainActor
    static func make(
        inputMethodManager: InputMethodManager? = nil
    ) -> (coordinator: AppCoordinator, tempDirectory: URL) {
        let tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AppCoordinatorTests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)

        let settingsStore = SettingsStore(fileURL: tempDirectory.appendingPathComponent("settings.json"))
        let macroStore = MacroStore(fileURL: tempDirectory.appendingPathComponent("macros.json"))
        let smartSwitchStore = SmartSwitchStore(fileURL: tempDirectory.appendingPathComponent("smart-switch.json"))
        let localizationSuiteName = "one.ifelse.easykey.coordinator-tests.\(UUID().uuidString)"
        let localizationDefaults = UserDefaults(suiteName: localizationSuiteName)!
        localizationDefaults.removePersistentDomain(forName: localizationSuiteName)
        let localization = LocalizationStore(defaults: localizationDefaults, bundle: .main)
        let translationDependencies = AppTranslationRuntime.Dependencies(
            credentialStore: InMemoryTranslationCredentialStore(),
            platformCapability: TranslationPlatformCapability(supportsAppleTranslation: false),
            capture: TestTranslationCapture(),
            hotKeyRegistrar: TestTranslationHotKeyRegistrar(),
            disclosurePrompt: { _ in true },
            panelPresenter: nil,
            speech: nil
        )
        let clipboard = ClipboardServices(
            options: settingsStore.settings.clipboard,
            applicationSupportDirectory: tempDirectory,
            localization: localization,
            keyProvider: InMemoryClipboardKeyStore()
        )

        let coordinator = AppCoordinator(
            settingsStore: settingsStore,
            localization: localization,
            keyboardService: KeyboardService(settings: settingsStore.settings),
            macroStore: macroStore,
            smartSwitchStore: smartSwitchStore,
            statusItemController: StatusItemController(localization: localization),
            settingsWindowPresenter: SettingsWindowPresenter(localization: localization),
            loginItemController: LoginItemController(),
            workspaceObserver: WorkspaceObserver(),
            updateService: UpdateService(bundle: .main),
            clipboardServices: clipboard,
            translationDependencies: translationDependencies,
            inputMethodManager: inputMethodManager ?? TestInputMethodFakes.makeManager(
                initialBackend: settingsStore.settings.system.inputBackend
            )
        )
        return (coordinator, tempDirectory)
    }
}
