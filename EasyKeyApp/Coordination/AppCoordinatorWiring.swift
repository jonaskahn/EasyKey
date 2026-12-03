import AppKit
import Combine
import EasyEngineCore
import EasyKeyKit

struct TranslationRuntimeSettingsObservation: Equatable {
    let preferredProviderID: TranslationProviderID?
    let defaultSourceLanguage: TranslationLanguage?
    let autoTranslateDelayMs: Int
    let openAIModelIdentifier: String
    let anthropicModelIdentifier: String
    let geminiModelIdentifier: String
    let openRouterModelIdentifier: String
    let groqModelIdentifier: String
    let openAICompatibleModelIdentifier: String
    let openAICompatibleEndpoint: String
    let anthropicCompatibleModelIdentifier: String
    let anthropicCompatibleEndpoint: String
    let deepLEndpoint: TranslationOptions.DeepLEndpoint

    init(options: TranslationOptions) {
        preferredProviderID = options.preferredProviderID
        defaultSourceLanguage = options.defaultSourceLanguage
        autoTranslateDelayMs = options.autoTranslateDelayMs
        openAIModelIdentifier = options.openAIModelIdentifier
        anthropicModelIdentifier = options.anthropicModelIdentifier
        geminiModelIdentifier = options.geminiModelIdentifier
        openRouterModelIdentifier = options.openRouterModelIdentifier
        groqModelIdentifier = options.groqModelIdentifier
        openAICompatibleModelIdentifier = options.openAICompatibleModelIdentifier
        openAICompatibleEndpoint = options.openAICompatibleEndpoint
        anthropicCompatibleModelIdentifier = options.anthropicCompatibleModelIdentifier
        anthropicCompatibleEndpoint = options.anthropicCompatibleEndpoint
        deepLEndpoint = options.deepLEndpoint
    }
}

struct TranslationPopoverSettingsObservation: Equatable {
    let isEnabled: Bool
    let showInMenuPopover: Bool
    let menuPopoverWidth: SystemOptions.MenuPopoverWidth
}

struct TranslationActivationSettingsObservation: Equatable {
    let isEnabled: Bool
    let shortcut: Shortcut
}

@MainActor
extension AppCoordinator {
    func presentSettingsWindow() {
        settingsWindowPresenter.present(settingsStore: settingsStore, coordinator: self)
    }

    func configureStatusItemController() {
        statusItemController.translationConfigurationProvider = { [weak self] in
            guard let self else { return nil }
            return translation.makePopoverConfiguration {
                self.showSettingsFromPopover(section: .translation)
            }
        }
        statusItemController.onLeftClick = { [weak self] in
            guard let self else { return }
            handleStatusItemLeftClick()
        }
        statusItemController.onPopoverClosed = { [weak self] in
            self?.translation.handleMenuPopoverClosed()
        }
        statusItemController.onAppearanceChange = { [weak self] in
            self?.updateStatusItem()
        }
        statusItemController.menuSnapshotProvider = { [weak self] in
            guard let self else {
                return .init(
                    language: .vietnamese,
                    inputMethod: .telex,
                    encoding: .unicode,
                    currentApplicationName: "",
                    currentAppSmartSwitchStatus: "",
                    keyboardPaused: false,
                    accessibilityFeaturesAvailable: true
                )
            }
            let settings = settingsStore.settings
            return .init(
                language: settings.input.language,
                inputMethod: settings.input.inputMethod,
                encoding: settings.input.encoding,
                currentApplicationName: currentApplicationName,
                currentAppSmartSwitchStatus: currentAppSmartSwitchStatus,
                keyboardPaused: keyboardPaused,
                accessibilityFeaturesAvailable: inputCapabilities.allowsAccessibilityFeatures
            )
        }
    }

    func configureWorkspaceObserver() {
        workspaceObserver.onApplicationActivated = { [weak self] application in
            guard let self else { return }
            handleApplicationActivation(application)
            applyCapabilities()
            guard inputCapabilities.allowsAccessibilityFeatures else { return }
            keyboardService.refreshPermission()
        }
        workspaceObserver.onResetSession = { [weak self] in
            guard let self, inputCapabilities.allowsAccessibilityFeatures else { return }
            keyboardService.resetSession()
        }
        workspaceObserver.onWake = { [weak self] in
            guard let self else { return }
            applyCapabilities()
            if inputCapabilities.allowsAccessibilityFeatures {
                keyboardService.resetSession()
                keyboardService.handleSystemWake()
            }
            clipboard.handleWake()
        }
    }

    func observeLocalizationChanges() {
        localizationObserver = localization.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                DispatchQueue.main.async {
                    self.refreshLocalizedChrome()
                }
            }
    }

    func refreshLocalizedChrome() {
        AppMainMenuInstaller.installIfNeeded(localization: localization)
        settingsWindowPresenter.refreshTitle()
        smartSwitchController.reevaluateCurrentApplication()
        updateStatusItem()
        statusItemController.refreshPopoverContent(coordinator: self)
    }

    func togglePopover() {
        statusItemController.togglePopover { [weak self] in
            guard let self, inputCapabilities.allowsAccessibilityFeatures else { return }
            keyboardService.refreshPermission()
        }
    }

    /// Applies the effective capabilities and reconfigures every feature that
    /// depends on the Accessibility pipeline. Called on every backend or
    /// input-source change so no legacy path can be re-entered.
    func applyCapabilities(for backend: InputBackend? = nil) {
        let requested = backend ?? settingsStore.settings.system.inputBackend
        let capabilities = InputCapabilities(
            backend: requested,
            nativeSourceSelected: inputMethodManager.currentCapabilities.nativeSourceSelected
        )
        guard capabilities != inputCapabilities else { return }
        inputCapabilities = capabilities
        applyCapabilitiesToServices(capabilities)
    }

    func applyCapabilitiesToServices(_ capabilities: InputCapabilities) {
        inputCapabilities = capabilities
        keyboardService.update(settings: settingsStore.settings)
        if !capabilities.allowsAccessibilityFeatures {
            keyboardService.stop()
            keyboardPaused = false
            // The left-click popover cannot render useful legacy controls in
            // this mode; never leave one onscreen across a backend switch.
            statusItemController.closePopover()
        }
        translation.applyCapabilities(capabilities)
        clipboard.applyCapabilities(capabilities)
        applyDoubleCmdCBinding(capabilities)
        updateStatusItem()
        statusItemController.refreshPopoverContent(coordinator: self)
    }

    /// In IME mode the app icon becomes the language switch itself: no
    /// popover, no permission prompt, no OS source change, no event tap.
    /// Right-click keeps the context menu through the controller.
    private func handleStatusItemLeftClick() {
        guard !inputCapabilities.allowsAccessibilityFeatures else {
            togglePopover()
            return
        }
        if statusItemController.isPopoverShown {
            statusItemController.closePopover()
        }
        let next: InputLanguage = settingsStore.settings.input.language == .vietnamese
            ? .english
            : .vietnamese
        setLanguage(next)
        // The separate IME process reads the settings file, so persist now.
        Task { await settingsStore.saveNow() }
    }

    func applyDoubleCmdCBinding(_ capabilities: InputCapabilities) {
        let options = settingsStore.settings.translation
        let enabled = capabilities.allowsAccessibilityFeatures
            && options.isEnabled
            && options.cmdCDoublePressEnabled
        if enabled {
            keyboardService.setCmdCDoublePressHandler(windowMs: options.cmdCDoublePressWindowMs) { [weak self] in
                self?.translation.activateFromDoubleCmdC()
            }
        } else {
            keyboardService.clearCmdCDoublePressHandler()
        }
    }

    func configureInputMethodManager() {
        inputMethodManager.onCapabilitiesChanged = { [weak self] capabilities in
            guard let self, capabilities != inputCapabilities else { return }
            inputCapabilities = capabilities
            applyCapabilitiesToServices(capabilities)
        }
        inputMethodManager.onChangeBackend = { [weak self] backend in
            guard let self else { return }
            settingsStore.update { $0.system.inputBackend = backend }
            await settingsStore.saveNow()
        }
    }

    func configureKeyboardService() {
        keyboardService.healthHandler = { [weak self] health in
            self?.keyboardHealth = health
            self?.updateStatusItem()
        }
        keyboardService.pauseHandler = { [weak self] paused in
            self?.keyboardPaused = paused
            self?.updateStatusItem()
        }
        keyboardService.languageToggleHandler = { [weak self] language in
            self?.setLanguage(language)
        }
    }

    /// Import/reset can change the saved backend outside the picker; route it
    /// through the same serialized transition once.
    func applySavedBackendChange(_ backend: InputBackend) {
        applyCapabilities(for: backend)
        guard requestedBackend != backend else { return }
        requestedBackend = backend
        inputMethodManager.selectBackend(backend)
    }

    func observeSettings() {
        var lastSettings: EasyKeySettings?
        var lastTranslationRuntimeObservation: TranslationRuntimeSettingsObservation?
        var lastTranslationPopoverObservation: TranslationPopoverSettingsObservation?
        var lastTranslationActivationObservation: TranslationActivationSettingsObservation?
        var lastSmartSwitchEnabled: Bool?
        settingsObserver = settingsStore.$settings.sink { [weak self] settings in
            guard let self else { return }
            let delta = SettingsDelta.delta(from: lastSettings ?? settings, to: settings)
            let backendChanged = lastSettings == nil
                ? false
                : (delta.systemChanged && lastSettings?.system.inputBackend != settings.system.inputBackend)
            if lastSettings == nil || delta.inputChanged || delta.typingChanged || delta.compatibilityChanged || delta.macroChanged {
                keyboardService.update(settings: settings)
            }
            if backendChanged {
                applySavedBackendChange(settings.system.inputBackend)
            }
            if lastSettings == nil || delta.inputChanged {
                macroStore.changeActiveEncoding(to: settings.input.encoding)
            }
            lastSettings = settings
            updateDockVisibility(showDockIcon: settings.system.showDockIcon)
            updateStatusItem(settings: settings)
            if launchAtLoginSetting != settings.system.launchAtLogin {
                launchAtLoginSetting = settings.system.launchAtLogin
                configureLaunchAtLogin(enabled: settings.system.launchAtLogin)
            }
            smartSwitchController.rememberChoiceIfNeeded(from: settings)
            if lastSmartSwitchEnabled != settings.smartSwitch.enabled {
                lastSmartSwitchEnabled = settings.smartSwitch.enabled
                smartSwitchController.reevaluateCurrentApplication(settings: settings)
            }
            if ignoredApplicationsSetting != settings.compatibility.ignoredApplicationBundleIdentifiers {
                ignoredApplicationsSetting = settings.compatibility.ignoredApplicationBundleIdentifiers
                smartSwitchController.reevaluateCurrentApplication(settings: settings)
            }
            if clipboardOptionsSetting != settings.clipboard {
                clipboardOptionsSetting = settings.clipboard
                clipboard.apply(settings.clipboard)
            }
            let currentTranslationRuntimeObservation = TranslationRuntimeSettingsObservation(
                options: settings.translation
            )
            if lastTranslationRuntimeObservation != currentTranslationRuntimeObservation {
                lastTranslationRuntimeObservation = currentTranslationRuntimeObservation
                translation.apply(settings)
            }
            let currentTranslationActivationObservation = TranslationActivationSettingsObservation(
                isEnabled: settings.translation.isEnabled,
                shortcut: settings.translation.shortcut
            )
            if lastTranslationActivationObservation != currentTranslationActivationObservation {
                lastTranslationActivationObservation = currentTranslationActivationObservation
                translation.applyActivationSettings(settings.translation)
            }
            let currentTranslationPopoverObservation = TranslationPopoverSettingsObservation(
                isEnabled: settings.translation.isEnabled,
                showInMenuPopover: settings.translation.showInMenuPopover,
                menuPopoverWidth: settings.system.menuPopoverWidth
            )
            if lastTranslationPopoverObservation != currentTranslationPopoverObservation {
                lastTranslationPopoverObservation = currentTranslationPopoverObservation
                refreshTranslationPopover(options: settings.translation)
            }
        }
    }

    func refreshTranslationPopover(options: TranslationOptions) {
        let configuration = translation.makePopoverConfiguration(
            options: options,
            openSettings: { [weak self] in
                self?.showSettingsFromPopover(section: .translation)
            }
        )
        statusItemController.refreshPopoverContent(coordinator: self, translation: configuration)
    }

    func handleApplicationActivation(_ application: NSRunningApplication?) {
        keyboardService.setActiveApplication(application?.bundleIdentifier)
        smartSwitchController.handleApplicationActivation(application)
    }

    func syncSmartSwitchPublishedState() {
        currentApplicationName = smartSwitchController.currentApplicationName
        currentAppSmartSwitchStatus = smartSwitchController.currentAppSmartSwitchStatus
        smartSwitchRevision = smartSwitchController.smartSwitchRevision
    }

    func updateDockVisibility(showDockIcon: Bool) {
        let desiredPolicy: NSApplication.ActivationPolicy = showDockIcon ? .regular : .accessory
        guard NSApp.activationPolicy() != desiredPolicy else { return }
        NSApp.setActivationPolicy(desiredPolicy)
    }

    func configureLaunchAtLogin(enabled: Bool) {
        loginItemController.configure(enabled: enabled)
        loginItemStatus = loginItemController.status
    }

    func updateStatusItem(settings: EasyKeySettings? = nil) {
        let settings = settings ?? settingsStore.settings
        statusItemController.update(
            settings: settings,
            keyboardHealth: keyboardHealth,
            keyboardPaused: keyboardPaused,
            nativeStatusTitle: inputCapabilities.allowsAccessibilityFeatures ? nil : inputStatusTitle
        )
    }
}
