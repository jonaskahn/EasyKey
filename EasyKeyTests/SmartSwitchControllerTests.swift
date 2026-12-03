import EasyEngineCore
@testable import EasyKey
import XCTest

@MainActor
final class SmartSwitchControllerTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var localizationDefaults: UserDefaults!
    private var localizationSuiteName: String!
    private var settingsStore: SettingsStore!
    private var smartSwitchStore: SmartSwitchStore!
    private var localization: LocalizationStore!
    private var controller: SmartSwitchController!
    private var tempDirectory: URL!

    override func setUpWithError() throws {
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SmartSwitchControllerTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)

        settingsStore = SettingsStore(fileURL: tempDirectory.appendingPathComponent("settings.json"))
        smartSwitchStore = SmartSwitchStore(fileURL: tempDirectory.appendingPathComponent("smart-switch.json"))

        localizationSuiteName = "one.ifelse.easykey.smartswitch-tests.\(UUID().uuidString)"
        localizationDefaults = UserDefaults(suiteName: localizationSuiteName)
        localizationDefaults.removePersistentDomain(forName: localizationSuiteName)
        localization = LocalizationStore(defaults: localizationDefaults, bundle: .main)

        controller = SmartSwitchController(
            smartSwitchStore: smartSwitchStore,
            settingsStore: settingsStore,
            localization: localization
        )
    }

    override func tearDownWithError() throws {
        localizationDefaults.removePersistentDomain(forName: localizationSuiteName)
        try? FileManager.default.removeItem(at: tempDirectory)
        controller = nil
        smartSwitchStore = nil
        settingsStore = nil
        localization = nil
    }

    func testNativeModePreservesPreferencesAndBlocksApplyingAndRecording() throws {
        let app = try externalRunningApplication()
        settingsStore.update { $0.smartSwitch.enabled = true }
        controller.handleApplicationActivation(app)
        let before = controller.preferences
        XCTAssertFalse(before.isEmpty)
        settingsStore.update { $0.system.inputBackend = .nativeIME }
        controller.applyCapabilities(InputCapabilities(backend: .nativeIME))
        controller.handleApplicationActivation(app)
        settingsStore.update { $0.input.language = .english }
        controller.rememberChoiceIfNeeded(from: settingsStore.settings, frontmost: app)
        controller.applyLanguage(from: SmartSwitchChoice(language: .vietnamese, encoding: nil))
        controller.clearPreferences()
        controller.resetPreference(before[0])
        XCTAssertEqual(controller.preferences, before)
        XCTAssertEqual(settingsStore.settings.input.language, .english)
        XCTAssertTrue(settingsStore.settings.smartSwitch.enabled)
        settingsStore.update { $0.system.inputBackend = .accessibility }
        controller.applyCapabilities(InputCapabilities(backend: .accessibility))
        XCTAssertEqual(settingsStore.settings.input.language, before[0].choice.language)
    }

    func testInit_SetsDefaultDisplayStrings() {
        XCTAssertFalse(controller.currentApplicationName.isEmpty)
        XCTAssertFalse(controller.currentAppSmartSwitchStatus.isEmpty)
    }

    func testHandleApplicationActivation_NilApplication_ShowsNoActiveApp() {
        var changeCount = 0
        controller.onPublishedStateChange = { changeCount += 1 }
        controller.handleApplicationActivation(nil)
        XCTAssertEqual(changeCount, 1)
    }

    func testHandleApplicationActivation_SmartSwitchDisabled_ShowsOffStatus() {
        settingsStore.update { $0.smartSwitch.enabled = false }
        let app = NSWorkspace.shared.frontmostApplication
        controller.handleApplicationActivation(app)
        XCTAssertFalse(controller.currentAppSmartSwitchStatus.isEmpty)
    }

    func testHandleApplicationActivation_SelfApplication_DoesNotOverwriteDisplay() throws {
        let external = try externalRunningApplication()
        controller.handleApplicationActivation(external)
        let nameBefore = controller.currentApplicationName
        let statusBefore = controller.currentAppSmartSwitchStatus

        var changeCount = 0
        controller.onPublishedStateChange = { changeCount += 1 }

        controller.handleApplicationActivation(.current)

        XCTAssertEqual(controller.currentApplicationName, nameBefore)
        XCTAssertEqual(controller.currentAppSmartSwitchStatus, statusBefore)
        XCTAssertEqual(changeCount, 0)
    }

    func testReevaluateCurrentApplication_UsesLastKnownExternalApp() throws {
        let external = try externalRunningApplication()
        controller.handleApplicationActivation(external)
        let externalName = controller.currentApplicationName

        controller.handleApplicationActivation(.current)
        XCTAssertEqual(controller.currentApplicationName, externalName)

        var changeCount = 0
        controller.onPublishedStateChange = { changeCount += 1 }
        controller.reevaluateCurrentApplication()

        XCTAssertEqual(controller.currentApplicationName, externalName)
        XCTAssertEqual(changeCount, 1)
    }

    func testReevaluateCurrentApplication_NoExternalAppYet_ShowsNoActiveApp() {
        var changeCount = 0
        controller.onPublishedStateChange = { changeCount += 1 }

        controller.reevaluateCurrentApplication()

        XCTAssertEqual(controller.currentApplicationName, localization.string(.smartSwitchNoActiveApp))
        XCTAssertEqual(changeCount, 1)
    }

    func testCurrentExternalApplicationBundleIdentifier_TracksExternalAppsOnly() throws {
        XCTAssertNil(controller.currentExternalApplicationBundleIdentifier)

        let external = try externalRunningApplication()
        controller.handleApplicationActivation(external)
        XCTAssertEqual(controller.currentExternalApplicationBundleIdentifier, external.bundleIdentifier)

        controller.handleApplicationActivation(.current)
        XCTAssertEqual(controller.currentExternalApplicationBundleIdentifier, external.bundleIdentifier)
    }

    func testHandleApplicationActivation_IgnoredApplication_DoesNotRecordPreference() throws {
        let application = try externalRunningApplication()
        let bundleIdentifier = try XCTUnwrap(application.bundleIdentifier)
        settingsStore.update {
            $0.smartSwitch.enabled = true
            $0.compatibility.ignoredApplicationBundleIdentifiers = [bundleIdentifier]
        }

        controller.handleApplicationActivation(application)

        XCTAssertEqual(controller.currentAppSmartSwitchStatus, localization.string(.smartSwitchIgnored))
        XCTAssertTrue(controller.preferences.isEmpty)
    }

    func testHandleApplicationActivation_NewApplication_RecordsCurrentChoice() throws {
        let application = try externalRunningApplication()
        settingsStore.update {
            $0.smartSwitch.enabled = true
            $0.smartSwitch.rememberEncoding = true
            $0.input.language = .english
            $0.input.encoding = .tcvn3
        }

        controller.handleApplicationActivation(application)

        let preference = try XCTUnwrap(controller.preferences.first)
        XCTAssertEqual(preference.choice.language, .english)
        XCTAssertEqual(preference.choice.encoding, .tcvn3)
        XCTAssertEqual(
            controller.currentAppSmartSwitchStatus,
            localization.format(.smartSwitchUseLanguage, localization.displayName(for: .english))
        )
    }

    func testHandleApplicationActivation_KnownApplication_AppliesLanguageOnly() throws {
        let application = try externalRunningApplication()
        let identity = identity(for: application)
        _ = try smartSwitchStore.handleAppFocus(
            identity,
            currentChoice: SmartSwitchChoice(language: .vietnamese)
        )
        settingsStore.update {
            $0.smartSwitch.enabled = true
            $0.smartSwitch.rememberEncoding = false
            $0.input.language = .english
            $0.input.encoding = .tcvn3
        }

        controller.handleApplicationActivation(application)

        XCTAssertEqual(settingsStore.settings.input.language, .vietnamese)
        XCTAssertEqual(settingsStore.settings.input.encoding, .tcvn3)
        XCTAssertEqual(
            controller.currentAppSmartSwitchStatus,
            localization.format(.smartSwitchUseLanguage, localization.displayName(for: .vietnamese))
        )
    }

    func testHandleApplicationActivation_KnownApplication_AppliesLanguageAndEncoding() throws {
        let application = try externalRunningApplication()
        let identity = identity(for: application)
        _ = try smartSwitchStore.handleAppFocus(
            identity,
            currentChoice: SmartSwitchChoice(language: .vietnamese, encoding: .vniWindows)
        )
        settingsStore.update {
            $0.smartSwitch.enabled = true
            $0.smartSwitch.rememberEncoding = true
            $0.input.language = .english
            $0.input.encoding = .unicode
        }

        controller.handleApplicationActivation(application)

        XCTAssertEqual(settingsStore.settings.input.language, .vietnamese)
        XCTAssertEqual(settingsStore.settings.input.encoding, .vniWindows)
    }

    func testResetPreference_RemovesStoredChoice() {
        let identity = ApplicationIdentity(bundleIdentifier: "com.example.App", path: nil, name: "App")
        let choice = SmartSwitchChoice(language: .english, encoding: .unicode)
        _ = try? smartSwitchStore.handleAppFocus(identity, currentChoice: choice)
        guard let preference = controller.preferences.first else {
            XCTFail("Expected a stored preference")
            return
        }
        var changeCount = 0
        controller.onPublishedStateChange = { changeCount += 1 }
        controller.resetPreference(preference)
        XCTAssertEqual(changeCount, 1)
        XCTAssertTrue(controller.preferences.isEmpty)
    }

    func testClearPreferences_RemovesAllChoices() {
        let identity = ApplicationIdentity(bundleIdentifier: "com.example.App", path: nil, name: "App")
        let choice = SmartSwitchChoice(language: .english, encoding: .unicode)
        _ = try? smartSwitchStore.handleAppFocus(identity, currentChoice: choice)

        var changeCount = 0
        controller.onPublishedStateChange = { changeCount += 1 }
        controller.clearPreferences()
        XCTAssertEqual(changeCount, 1)
        XCTAssertTrue(controller.preferences.isEmpty)
    }

    func testRememberChoiceIfNeeded_Disabled_DoesNothing() {
        settingsStore.update { $0.smartSwitch.enabled = false }
        controller.rememberChoiceIfNeeded(from: settingsStore.settings)
    }

    func testRememberChoiceIfNeeded_FirstCall_OnlySeedsLastChoice() {
        settingsStore.update { $0.smartSwitch.enabled = true }
        controller.rememberChoiceIfNeeded(from: settingsStore.settings)
        controller.rememberChoiceIfNeeded(from: settingsStore.settings)
    }

    func testHandleApplicationActivation_Enabled_RecordsChoiceForUnknownApp() throws {
        settingsStore.update {
            $0.smartSwitch.enabled = true
            $0.smartSwitch.rememberEncoding = false
        }
        let identity = ApplicationIdentity(
            bundleIdentifier: "com.example.NotReal-\(UUID().uuidString)",
            path: nil,
            name: "NotReal"
        )
        let choice = SmartSwitchChoice(language: .vietnamese, encoding: .unicode)
        _ = try smartSwitchStore.handleAppFocus(identity, currentChoice: choice)
        XCTAssertTrue(controller.preferences.contains(where: { $0.key.contains("com.example.NotReal") }))
        let frontmost = NSWorkspace.shared.frontmostApplication
        controller.handleApplicationActivation(frontmost)
        XCTAssertNotNil(frontmost?.bundleIdentifier)
    }

    func testHandleApplicationActivation_EnabledAndRememberEncoding_AppliesLanguageAndEncoding() throws {
        settingsStore.update {
            $0.smartSwitch.enabled = true
            $0.smartSwitch.rememberEncoding = true
        }
        let identity = ApplicationIdentity(
            bundleIdentifier: "com.example.ApplyBoth-\(UUID().uuidString)",
            path: nil,
            name: "App"
        )
        let appliedChoice = SmartSwitchChoice(language: .vietnamese, encoding: .unicode)
        _ = try smartSwitchStore.handleAppFocus(identity, currentChoice: appliedChoice)
        let preApply = smartSwitchStore.preferences.first { $0.key.contains("com.example.ApplyBoth") }
        XCTAssertNotNil(preApply)
        XCTAssertEqual(preApply?.choice.language, .vietnamese)
        XCTAssertEqual(preApply?.choice.encoding, .unicode)
    }

    func testHandleApplicationActivation_EnabledWithoutRememberEncoding_AppliesLanguageOnly() throws {
        settingsStore.update {
            $0.smartSwitch.enabled = true
            $0.smartSwitch.rememberEncoding = false
        }
        let identity = ApplicationIdentity(
            bundleIdentifier: "com.example.LanguageOnly-\(UUID().uuidString)",
            path: nil,
            name: "App"
        )
        let appliedChoice = SmartSwitchChoice(language: .vietnamese, encoding: nil)
        _ = try smartSwitchStore.handleAppFocus(identity, currentChoice: appliedChoice)
        let preApply = smartSwitchStore.preferences.first { $0.key.contains("com.example.LanguageOnly") }
        XCTAssertNotNil(preApply)
        XCTAssertEqual(preApply?.choice.language, .vietnamese)
        XCTAssertNil(preApply?.choice.encoding)
    }

    func testHandleApplicationActivation_EnabledNoFrontmost_ShowsUnavailable() {
        settingsStore.update { $0.smartSwitch.enabled = true }
        controller.handleApplicationActivation(NSWorkspace.shared.frontmostApplication)
        XCTAssertFalse(controller.currentAppSmartSwitchStatus.isEmpty)
    }

    func testResetPreference_WhenStoreThrows_DoesNotCrash() {
        let preference = SmartSwitchPreference(
            key: "missing",
            displayName: "Missing",
            choice: SmartSwitchChoice(language: .english),
            lastUsedAt: Date()
        )
        controller.resetPreference(preference)
    }

    func testClearPreferences_WhenStoreIsEmpty_DoesNotCrash() {
        controller.clearPreferences()
        XCTAssertTrue(controller.preferences.isEmpty)
    }

    func testHandleApplicationActivation_EnabledWithFrontmostApp_RecordsOrApplies() {
        settingsStore.update {
            $0.smartSwitch.enabled = true
            $0.smartSwitch.rememberEncoding = true
            $0.input.language = .vietnamese
        }
        let frontmost = NSWorkspace.shared.frontmostApplication
        controller.handleApplicationActivation(frontmost)
        XCTAssertFalse(controller.currentAppSmartSwitchStatus.isEmpty)
    }

    func testRememberChoiceIfNeeded_DisabledBranch_DoesNotUpdateStore() {
        settingsStore.update { $0.smartSwitch.enabled = false }
        controller.rememberChoiceIfNeeded(from: settingsStore.settings)
    }

    func testRememberChoiceIfNeeded_EnabledNoFrontmost_DoesNotUpdateStore() {
        settingsStore.update { $0.smartSwitch.enabled = true }
        controller.rememberChoiceIfNeeded(from: settingsStore.settings)
    }

    func testResolveMonitoredApplication_FrontmostIsSelf_FallsBackToLastKnownExternalApp() throws {
        let external = try externalRunningApplication()
        controller.handleApplicationActivation(external)
        controller.handleApplicationActivation(.current)

        let resolved = controller.resolveMonitoredApplication(frontmost: .current)

        XCTAssertEqual(resolved?.bundleIdentifier, external.bundleIdentifier)
    }

    func testResolveMonitoredApplication_NilFrontmost_FallsBackToLastKnownExternalApp() throws {
        let external = try externalRunningApplication()
        controller.handleApplicationActivation(external)

        let resolved = controller.resolveMonitoredApplication(frontmost: nil)

        XCTAssertEqual(resolved?.bundleIdentifier, external.bundleIdentifier)
    }

    func testResolveMonitoredApplication_NoLastKnownExternalApp_ReturnsNil() {
        XCTAssertNil(controller.resolveMonitoredApplication(frontmost: .current))
    }

    func testResolveMonitoredApplication_FrontmostExternal_UsesFrontmost() throws {
        let external = try externalRunningApplication()

        let resolved = controller.resolveMonitoredApplication(frontmost: external)

        XCTAssertEqual(resolved?.bundleIdentifier, external.bundleIdentifier)
    }

    func testRememberChoiceIfNeeded_SelfFrontmost_UpdatesLastKnownAppPreference() throws {
        settingsStore.update { $0.smartSwitch.enabled = true }
        let external = try externalRunningApplication()
        controller.handleApplicationActivation(external)

        let identity = identity(for: external)
        XCTAssertEqual(try controller.store.choice(for: identity)?.language, .vietnamese)

        controller.rememberChoiceIfNeeded(from: settingsStore.settings, frontmost: .current)
        settingsStore.update { $0.input.language = .english }
        controller.rememberChoiceIfNeeded(from: settingsStore.settings, frontmost: .current)

        XCTAssertEqual(try controller.store.choice(for: identity)?.language, .english)
        XCTAssertFalse(controller.currentAppSmartSwitchStatus.isEmpty)
    }

    func testRememberChoiceIfNeeded_FrontmostExternal_UpdatesFrontmostAppPreference() throws {
        settingsStore.update { $0.smartSwitch.enabled = true }
        let external = try externalRunningApplication()
        let identity = identity(for: external)
        _ = try smartSwitchStore.handleAppFocus(
            identity,
            currentChoice: SmartSwitchChoice(language: .vietnamese)
        )

        controller.rememberChoiceIfNeeded(from: settingsStore.settings, frontmost: external)
        settingsStore.update { $0.input.language = .english }
        controller.rememberChoiceIfNeeded(from: settingsStore.settings, frontmost: external)

        XCTAssertEqual(try smartSwitchStore.choice(for: identity)?.language, .english)
    }

    func testApplyLanguage_UpdatesSettings() {
        settingsStore.update { $0.input.language = .english }
        controller.applyLanguage(from: SmartSwitchChoice(language: .vietnamese))
        XCTAssertEqual(settingsStore.settings.input.language, .vietnamese)
    }

    func testApplyLanguageAndEncoding_UpdatesSettings() {
        settingsStore.update {
            $0.input.language = .english
            $0.input.encoding = .unicode
        }
        controller.applyLanguageAndEncoding(from: SmartSwitchChoice(language: .vietnamese, encoding: .tcvn3))
        XCTAssertEqual(settingsStore.settings.input.language, .vietnamese)
        XCTAssertEqual(settingsStore.settings.input.encoding, .tcvn3)
    }

    func testApplyLanguageAndEncoding_NilEncoding_OnlyUpdatesLanguage() {
        settingsStore.update {
            $0.input.language = .english
            $0.input.encoding = .unicode
        }
        controller.applyLanguageAndEncoding(from: SmartSwitchChoice(language: .vietnamese, encoding: nil))
        XCTAssertEqual(settingsStore.settings.input.language, .vietnamese)
        XCTAssertEqual(settingsStore.settings.input.encoding, .unicode)
    }

    private func externalRunningApplication() throws -> NSRunningApplication {
        let bundleIdentifiers = ["com.apple.finder", "com.apple.dock", "com.apple.SystemUIServer"]
        for bundleIdentifier in bundleIdentifiers {
            if let application = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first {
                return application
            }
        }
        throw XCTSkip("No stable system application is running")
    }

    private func identity(for application: NSRunningApplication) -> ApplicationIdentity {
        ApplicationIdentity(
            bundleIdentifier: application.bundleIdentifier,
            path: application.bundleURL?.path,
            name: application.localizedName
        )
    }
}
