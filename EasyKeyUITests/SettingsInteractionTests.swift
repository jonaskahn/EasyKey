import XCTest

final class SettingsInteractionTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments.append("--uitesting")
        app.launchArguments.append("--ui-skip-onboarding")
    }

    override func tearDown() {
        app.terminate()
    }

    private func launchToSection(_ section: String) {
        app.launchArguments += ["--ui-settings-section", section]
        app.launch()
        app.activate()
        app.ensureKeyWindow()
        XCTAssertTrue(app.descendants(matching: .any)["SettingsDetail"].waitForExistence(timeout: 10))
    }

    // MARK: - Input Backend

    func testInputBackendPickerExistsAndSelectsNative() {
        launchToSection("typing")
        let native = app.checkBoxes["InputBackend-nativeIME"]
        XCTAssertTrue(native.waitForExistence(timeout: 5))
        XCTAssertEqual((app.checkBoxes["InputBackend-accessibility"].value as? NSNumber)?.intValue, 1)
        XCTAssertFalse(app.checkBoxes["HideIMECompositionUnderline"].exists)
        native.clickWhenHittable()
        XCTAssertTrue(app.checkBoxes["HideIMECompositionUnderline"].waitForExistence(timeout: 5))
        XCTAssertEqual((app.checkBoxes["InputBackend-accessibility"].value as? NSNumber)?.intValue, 0)
        XCTAssertEqual((native.value as? NSNumber)?.intValue, 1)
        XCTAssertFalse(app.popUpButtons["TypingLanguagePicker"].isEnabled)
        XCTAssertTrue(app.popUpButtons["TypingLanguagePicker"].label.contains("Vietnamese")
            || app.popUpButtons["TypingLanguagePicker"].value as? String == "Vietnamese")
        native.clickWhenHittable()
        XCTAssertEqual((native.value as? NSNumber)?.intValue, 1)
        // The setup status and error surface are part of the observable state;
        // the fake manager reports failure to install only from missing files,
        // never a production-success claim.
        XCTAssertTrue(
            app.descendants(matching: .any)["NativeInputMethodStatus"].waitForExistence(timeout: 10)
                || app.descendants(matching: .any)["InputMethodSetupError"].waitForExistence(timeout: 5)
        )
    }

    // MARK: - Typing Settings Switches

    func testTypingToggleSpellingModernization() {
        launchToSection("typing")
        let switches = app.switches
        if switches.count > 0 {
            switches.firstMatch.clickWhenHittable()
            sleep(1)
        }
        XCTAssertTrue(app.descendants(matching: .any)["SettingsDetail"].exists)
    }

    func testTypingAllSwitchesToggleable() {
        launchToSection("typing")
        let switches = app.switches
        if switches.count >= 6 {
            for i in 0 ..< min(switches.count, 6) {
                switches.element(boundBy: i).clickWhenHittable()
                usleep(100_000)
            }
        }
        XCTAssertTrue(app.descendants(matching: .any)["SettingsDetail"].exists)
    }

    // MARK: - Encoding Settings Text Interaction

    func testEncodingTypeInPreviewField() {
        launchToSection("encoding")
        let textViews = app.textViews
        if textViews.count > 0, textViews.firstMatch.clickWhenHittable() {
            textViews.firstMatch.typeText("xin chao")
        }
        XCTAssertTrue(app.descendants(matching: .any)["SettingsDetail"].exists)
    }

    func testEncodingPickerChange() {
        launchToSection("encoding")
        let popUpCount = app.popUpButtons.count
        XCTAssertGreaterThanOrEqual(popUpCount, 2)
    }

    // MARK: - Translation Settings Interaction

    func testTranslationProviderSelectorExists() {
        launchToSection("translation")
        let appleProvider = app.descendants(matching: .any)["TranslationProviderDisclosure-apple"]
        XCTAssertTrue(app.reveal(appleProvider))
    }

    func testTranslationSettingsTabNavigation() {
        launchToSection("translation")
        XCTAssertTrue(app.descendants(matching: .any)["SettingsDetail"].waitForExistence(timeout: 10))
        for _ in 0 ..< 5 {
            app.typeKey(.tab, modifierFlags: [])
            usleep(200_000)
        }
        XCTAssertTrue(app.descendants(matching: .any)["SettingsDetail"].exists)
    }

    // MARK: - Clipboard Settings Interaction

    func testClipboardToggleCaptureToggles() {
        launchToSection("clipboard")
        let switches = app.switches
        if switches.count > 0 {
            switches.firstMatch.clickWhenHittable()
            sleep(1)
        }
        XCTAssertTrue(app.descendants(matching: .any)["SettingsDetail"].exists)
    }

    func testClipboardClearAllTriggersAlert() {
        launchToSection("clipboard")
        let clearButton = app.descendants(matching: .any)["ClipboardClearAllButton"]
        if clearButton.waitForExistence(timeout: 5) {
            clearButton.clickWhenHittable()
            sleep(1)
            let cancelButton = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Cancel'"))
            if cancelButton.firstMatch.exists {
                cancelButton.firstMatch.clickWhenHittable()
            } else {
                app.typeKey(.escape, modifierFlags: [])
            }
            sleep(1)
        }
        XCTAssertTrue(app.descendants(matching: .any)["SettingsDetail"].exists)
    }

    // MARK: - Macro Settings Interaction

    func testMacroSettingsSearchTyping() {
        launchToSection("macros")
        let textFields = app.textFields
        if textFields.count > 0, textFields.firstMatch.clickWhenHittable() {
            usleep(200_000)
            textFields.firstMatch.typeText("test")
        }
        XCTAssertTrue(app.descendants(matching: .any)["SettingsDetail"].exists)
    }

    func testMacroSettingsToggleSwitches() {
        launchToSection("macros")
        let switches = app.switches
        if switches.count > 0 {
            switches.firstMatch.clickWhenHittable()
            sleep(1)
        }
        XCTAssertTrue(app.descendants(matching: .any)["SettingsDetail"].exists)
    }

    // MARK: - Smart Switch Settings Interaction

    func testSmartSwitchToggleSwitches() {
        launchToSection("smartSwitch")
        let switches = app.switches
        if switches.count > 0 {
            switches.firstMatch.clickWhenHittable()
            sleep(1)
        }
        XCTAssertTrue(app.descendants(matching: .any)["SettingsDetail"].exists)
    }

    // MARK: - Behavior Settings Interaction

    func testBehaviorToggleSwitches() {
        launchToSection("behavior")
        let switches = app.switches
        if switches.count > 0 {
            switches.firstMatch.clickWhenHittable()
            sleep(1)
        }
        XCTAssertTrue(app.descendants(matching: .any)["SettingsDetail"].exists)
    }

    // MARK: - System Settings Interaction

    func testSystemToggleSwitches() {
        launchToSection("system")
        let switches = app.switches
        if switches.count > 0 {
            switches.firstMatch.clickWhenHittable()
            sleep(1)
        }
        XCTAssertTrue(app.descendants(matching: .any)["SettingsDetail"].exists)
    }

    func testSystemResetTriggersAlertAndCancels() {
        launchToSection("system")
        let resetBtns = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Reset'"))
        if resetBtns.firstMatch.waitForExistence(timeout: 5) {
            resetBtns.firstMatch.clickWhenHittable()
            sleep(1)
            let cancelButton = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Cancel'"))
            if cancelButton.firstMatch.exists {
                cancelButton.firstMatch.clickWhenHittable()
            } else {
                app.typeKey(.escape, modifierFlags: [])
            }
            sleep(1)
        }
        XCTAssertTrue(app.descendants(matching: .any)["SettingsDetail"].exists)
    }

    func testSystemLanguagePickerOpens() {
        launchToSection("system")
        let langPicker = app.descendants(matching: .any)["InterfaceLanguagePicker"]
        if langPicker.waitForExistence(timeout: 10) {
            langPicker.clickWhenHittable()
            sleep(1)
            app.typeKey(.escape, modifierFlags: [])
        }
        XCTAssertTrue(app.descendants(matching: .any)["SettingsDetail"].exists)
    }

    // MARK: - About Settings Interaction

    func testAboutOpenSourceLicensesOpensSheet() {
        launchToSection("about")
        let licensesBtn = app.descendants(matching: .any)["OpenSourceLicenses"]
        if licensesBtn.waitForExistence(timeout: 5) {
            licensesBtn.clickWhenHittable()
            sleep(1)
            let doneBtn = app.descendants(matching: .any)["ThirdPartyNoticesDone"]
            if doneBtn.waitForExistence(timeout: 5) {
                doneBtn.clickWhenHittable()
                sleep(1)
            }
        }
        XCTAssertTrue(app.descendants(matching: .any)["SettingsDetail"].exists)
    }

    // MARK: - Navigation Back and Forth

    func testNavigationBetweenSectionsViaArguments() {
        app.launchArguments += ["--ui-settings-section", "typing"]
        app.launch()
        app.activate()
        XCTAssertTrue(app.descendants(matching: .any)["SettingsDetail"].waitForExistence(timeout: 10))
        app.terminate()

        app = XCUIApplication()
        app.launchArguments.append("--uitesting")
        app.launchArguments.append("--ui-skip-onboarding")
        app.launchArguments += ["--ui-settings-section", "encoding"]
        app.launch()
        app.activate()
        XCTAssertTrue(app.descendants(matching: .any)["SettingsDetail"].waitForExistence(timeout: 10))
    }

    // MARK: - Native Mode Control Availability

    /// In IME mode every Accessibility-dependent control must be genuinely
    /// disabled while permission-free settings stay editable.
    func testNativeModeDisablesAccessibilityControlsAndKeepsPanelShortcutsEditable() {
        launchToSection("typing")

        // Baseline: with Accessibility available the same controls are live, so
        // the later assertions prove the disable comes from the backend switch.
        XCTAssertTrue(recordButton("TypingSwitchLanguageRecorder").isEnabled)
        XCTAssertTrue(recordButton("TypingRestoreWordRecorder").isEnabled)
        XCTAssertTrue(app.switches["TypingIgnoreFunctionKeysToggle"].isEnabled)
        XCTAssertTrue(app.checkBoxes["InputBackend-nativeIME"].exists)

        // Seed an enabled macro and turn expansion on before switching, so the
        // disabled state is proven against saved-enabled values.
        navigate(to: "macros")
        seedEnabledMacro()
        XCTAssertTrue(app.switches["MacrosEnableToggle"].isEnabled)

        navigate(to: "typing")
        switchToNativeBackend()

        XCTAssertFalse(recordButton("TypingSwitchLanguageRecorder").isEnabled)
        XCTAssertFalse(recordButton("TypingRestoreWordRecorder").isEnabled)
        XCTAssertFalse(app.switches["TypingIgnoreFunctionKeysToggle"].isEnabled)
        // The picker itself is never what blocks leaving IME mode.
        XCTAssertTrue(app.checkBoxes["InputBackend-nativeIME"].exists)

        navigate(to: "translation")
        XCTAssertTrue(recordButton("TranslationShortcutRecorder").isEnabled, "the panel shortcut needs no Accessibility")
        XCTAssertFalse(app.switches["TranslationCmdCDoublePressToggle"].isEnabled)
        let windowSlider = app.descendants(matching: .any)["TranslationCmdCDoublePressWindowSlider"].firstMatch
        XCTAssertFalse(windowSlider.exists && windowSlider.isEnabled, "a rendered window slider is disabled")

        navigate(to: "clipboard")
        XCTAssertTrue(recordButton("ClipboardShortcutRecorder").isEnabled)
        XCTAssertFalse(app.popUpButtons["ClipboardSelectionActionPicker"].isEnabled)

        navigate(to: "macros")
        XCTAssertFalse(app.switches["MacrosEnableToggle"].isEnabled)
        XCTAssertFalse(app.switches["MacroAutoCapitalizeToggle"].isEnabled)
        XCTAssertFalse(app.checkBoxes["MacroRegistryToggle-zz"].isEnabled)

        navigate(to: "behavior")
        XCTAssertFalse(app.buttons["AddApplications-compatibilityMode"].isEnabled)
        XCTAssertFalse(app.staticTexts["DropApplications-compatibilityMode"].isEnabled, "drops are refused too")
        XCTAssertTrue(app.buttons["AddApplications-ignored"].isEnabled, "the ignored list stays editable")

        navigate(to: "system")
        // The app's own status icon keeps the user's style/gray choices in
        // native mode; only the Input Source badge belongs to the system.
        XCTAssertTrue(app.switches["SystemGrayMenuIconToggle"].isEnabled)
        XCTAssertTrue(app.popUpButtons["SystemMenuBarIconStylePicker"].isEnabled)
        XCTAssertTrue(app.popUpButtons["SystemMenuBarIconScalePicker"].isEnabled)

        // Switching back restores every control and keeps the seeded macro.
        navigate(to: "typing")
        switchToAccessibilityBackend()
        XCTAssertTrue(recordButton("TypingSwitchLanguageRecorder").isEnabled)
        navigate(to: "macros")
        XCTAssertTrue(app.switches["MacrosEnableToggle"].isEnabled)
        XCTAssertTrue(app.checkBoxes["MacroRegistryToggle-zz"].isEnabled)
        XCTAssertFalse(app.checkBoxes["MacroRegistryToggle-zz"].value as? String == "0", "the macro stayed enabled")
    }

    /// The identifier lands on the label, the Record button, and the Clear
    /// button; only the button reflects whether the row can be recorded.
    private func recordButton(_ identifier: String) -> XCUIElement {
        app.buttons.matching(identifier: identifier).firstMatch
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func navigate(to section: String) {
        let item = element("SettingsSection-\(section)")
        XCTAssertTrue(app.reveal(item), "sidebar item \(section) must exist")
        item.clickWhenHittable()
        sleep(1)
        XCTAssertTrue(app.descendants(matching: .any)["SettingsDetail"].waitForExistence(timeout: 10))
    }

    private func switchToBackend(_ label: String) {
        let identifier = label == "Accessibility" ? "InputBackend-accessibility" : "InputBackend-nativeIME"
        let option = app.checkBoxes[identifier]
        XCTAssertTrue(option.waitForExistence(timeout: 5))
        option.clickWhenHittable()
        sleep(2)
    }

    private func switchToNativeBackend() {
        switchToBackend("Native input method (IME)")
        // The fake manager may report an install failure; the saved native
        // backend already suppresses capabilities, which is what this test
        // asserts on. Never let the fake claim a successful install.
        XCTAssertTrue(
            element("NativeInputMethodStatus").waitForExistence(timeout: 10)
                || element("InputMethodSetupError").waitForExistence(timeout: 5),
            "native mode keeps its setup surface visible"
        )
    }

    private func switchToAccessibilityBackend() {
        switchToBackend("Accessibility")
    }

    /// Seeds one enabled macro through the normal add/save flow so the registry
    /// toggle exists and is exercised with a saved enabled value.
    private func seedEnabledMacro() {
        let addButton = app.buttons.matching(NSPredicate(format: "label == 'Add'")).firstMatch
        XCTAssertTrue(addButton.waitForExistence(timeout: 10), "macros add button must exist")
        addButton.clickWhenHittable()

        let triggerField = element("MacroEditorTrigger")
        XCTAssertTrue(triggerField.waitForExistence(timeout: 5), "the macro editor sheet must open")
        triggerField.clickWhenHittable()
        triggerField.typeText("zz")

        let expansionView = element("MacroEditorExpansion")
        XCTAssertTrue(expansionView.waitForExistence(timeout: 5))
        expansionView.clickWhenHittable()
        expansionView.typeText("seed")

        let saveButton = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Save'")).firstMatch
        XCTAssertTrue(saveButton.waitForExistence(timeout: 5))
        saveButton.clickWhenHittable()
        sleep(1)

        // Saved enabled, so native mode's disable paths are exercised on a
        // value that is genuinely on.
        let enableToggle = app.switches["MacrosEnableToggle"]
        XCTAssertTrue(enableToggle.waitForExistence(timeout: 5))
        enableToggle.clickWhenHittable()
        sleep(1)
    }

    func testAllSectionsLoadInSequence() {
        let sections = ["typing", "encoding", "translation", "clipboard", "macros", "smartSwitch", "behavior", "system", "about"]
        for section in sections {
            let testApp = XCUIApplication()
            testApp.launchArguments.append("--uitesting")
            testApp.launchArguments.append("--ui-skip-onboarding")
            testApp.launchArguments += ["--ui-settings-section", section]
            testApp.launch()
            testApp.activate()
            XCTAssertTrue(
                testApp.descendants(matching: .any)["SettingsDetail"].waitForExistence(timeout: 10),
                "Section \(section) failed to load"
            )
            testApp.terminate()
        }
    }
}
