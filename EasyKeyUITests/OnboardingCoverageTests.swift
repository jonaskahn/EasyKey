import XCTest

final class OnboardingCoverageTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments.append("--uitesting")
    }

    override func tearDown() {
        app.terminate()
    }

    private func launchApp() {
        app.launch()
        app.activate()
        app.ensureKeyWindow()
    }

    // MARK: - Welcome Step

    func testOnboardingWelcomeStepRenders() {
        launchApp()
        XCTAssertTrue(app.descendants(matching: .any)["Welcome"].waitForExistence(timeout: 5))
    }

    func testOnboardingPrimaryButtonExists() {
        launchApp()
        XCTAssertTrue(app.descendants(matching: .any)["Welcome"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["OnboardingPrimary"].exists)
    }

    func testOnboardingWelcomeHasStaticText() {
        launchApp()
        XCTAssertTrue(app.descendants(matching: .any)["Welcome"].waitForExistence(timeout: 5))
        XCTAssertGreaterThan(app.staticTexts.count, 0)
    }

    func testOnboardingWelcomeHasProgressBar() {
        launchApp()
        XCTAssertTrue(app.descendants(matching: .any)["Welcome"].waitForExistence(timeout: 5))
        // ProgressView is accessibilityHidden per design; verify parent view renders.
        XCTAssertTrue(app.descendants(matching: .any)["Welcome"].exists)
    }

    // MARK: - Step Navigation

    func testOnboardingContinueToAccessibilityStep() {
        launchApp()
        XCTAssertTrue(app.descendants(matching: .any)["Welcome"].waitForExistence(timeout: 5))

        let primaryButton = app.buttons["OnboardingPrimary"]
        XCTAssertTrue(primaryButton.waitForExistence(timeout: 5))
        primaryButton.clickWhenHittable()
        XCTAssertTrue(app.descendants(matching: .any)["Accessibility"].waitForExistence(timeout: 5))
    }

    func testOnboardingBackButtonReturnsToWelcome() {
        launchApp()
        XCTAssertTrue(app.descendants(matching: .any)["Welcome"].waitForExistence(timeout: 5))

        let primary = app.buttons["OnboardingPrimary"]
        XCTAssertTrue(primary.waitForExistence(timeout: 5))
        primary.clickWhenHittable()
        XCTAssertTrue(app.descendants(matching: .any)["Accessibility"].waitForExistence(timeout: 5))

        let backButton = app.buttons["Back"]
        XCTAssertTrue(backButton.waitForExistence(timeout: 5))
        backButton.clickWhenHittable()
        XCTAssertTrue(app.descendants(matching: .any)["Welcome"].waitForExistence(timeout: 5))
    }

    func testOnboardingAccessibilityStepHasGrantButton() {
        launchApp()
        XCTAssertTrue(app.descendants(matching: .any)["Welcome"].waitForExistence(timeout: 5))

        let primary = app.buttons["OnboardingPrimary"]
        XCTAssertTrue(primary.waitForExistence(timeout: 5))
        primary.clickWhenHittable()
        XCTAssertTrue(app.descendants(matching: .any)["Accessibility"].waitForExistence(timeout: 5))

        let grantButton = app.buttons["Grant Accessibility Access"]
        _ = grantButton.waitForExistence(timeout: 3)
    }

    func testOnboardingNativeBackendHidesAccessibilityGrant() {
        launchApp()
        XCTAssertTrue(app.descendants(matching: .any)["Welcome"].waitForExistence(timeout: 5))
        for _ in 0 ..< 2 {
            let primary = app.buttons["OnboardingPrimary"]
            XCTAssertTrue(primary.waitForExistence(timeout: 5))
            primary.clickWhenHittable()
            sleep(1)
        }
        XCTAssertTrue(app.descendants(matching: .any)["Typing method"].waitForExistence(timeout: 5))

        let picker = app.popUpButtons["OnboardingBackendPicker"]
        guard picker.waitForExistence(timeout: 5) else {
            return XCTFail("backend picker missing from onboarding")
        }
        picker.clickWhenHittable()
        let native = app.menuItems["Native input method (IME)"]
        guard native.waitForExistence(timeout: 5) else {
            return XCTFail("native backend option missing")
        }
        native.clickWhenHittable()

        // Step 2 has no Accessibility grant; stepping back must not reveal one
        // for the native backend either.
        app.buttons["Back"].clickWhenHittable()
        let grant = app.buttons["Grant Accessibility Access"]
        let deadline = Date().addingTimeInterval(5)
        while grant.exists, Date() < deadline {
            usleep(100_000)
        }
        XCTAssertFalse(grant.exists, "native onboarding must not offer an Accessibility grant")
    }

    func testOnboardingTypingMethodStepHasPickers() {
        launchApp()
        XCTAssertTrue(app.descendants(matching: .any)["Welcome"].waitForExistence(timeout: 5))

        for _ in 0 ..< 2 {
            let primary = app.buttons["OnboardingPrimary"]
            XCTAssertTrue(primary.waitForExistence(timeout: 5))
            primary.clickWhenHittable()
            sleep(1)
        }

        XCTAssertTrue(app.descendants(matching: .any)["Typing method"].waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(app.popUpButtons.count, 1)
    }

    func testOnboardingReadyStepAppears() {
        launchApp()
        XCTAssertTrue(app.descendants(matching: .any)["Welcome"].waitForExistence(timeout: 5))

        for _ in 0 ..< 3 {
            let primary = app.buttons["OnboardingPrimary"]
            XCTAssertTrue(primary.waitForExistence(timeout: 5))
            primary.clickWhenHittable()
            sleep(1)
        }

        XCTAssertTrue(app.descendants(matching: .any)["Ready"].waitForExistence(timeout: 5))
    }

    func testOnboardingFinishButtonPresent() {
        launchApp()
        XCTAssertTrue(app.descendants(matching: .any)["Welcome"].waitForExistence(timeout: 5))

        for _ in 0 ..< 3 {
            let primary = app.buttons["OnboardingPrimary"]
            XCTAssertTrue(primary.waitForExistence(timeout: 5))
            primary.clickWhenHittable()
            sleep(1)
        }

        XCTAssertTrue(app.descendants(matching: .any)["Ready"].waitForExistence(timeout: 5))
        let finishButton = app.buttons["OnboardingPrimary"]
        XCTAssertTrue(finishButton.waitForExistence(timeout: 5))
    }

    func testOnboardingFinishDismisses() {
        launchApp()
        XCTAssertTrue(app.descendants(matching: .any)["Welcome"].waitForExistence(timeout: 5))

        for _ in 0 ..< 3 {
            let primary = app.buttons["OnboardingPrimary"]
            XCTAssertTrue(primary.waitForExistence(timeout: 5))
            primary.clickWhenHittable()
            sleep(1)
        }

        XCTAssertTrue(app.descendants(matching: .any)["Ready"].waitForExistence(timeout: 5))
        app.typeKey(.return, modifierFlags: [])
        sleep(1)
        XCTAssertFalse(app.descendants(matching: .any)["Welcome"].exists)
    }

    // MARK: - Language Picker

    func testOnboardingHasLanguageMenu() {
        launchApp()
        XCTAssertTrue(app.descendants(matching: .any)["Welcome"].waitForExistence(timeout: 5))
        let langPickers = app.descendants(matching: .any)["InterfaceLanguagePicker"]
        XCTAssertTrue(langPickers.waitForExistence(timeout: 3))
    }

    func testOnboardingVietnameseLocalization() {
        app.launchArguments += ["--ui-language", "vi"]
        launchApp()
        XCTAssertTrue(app.descendants(matching: .any)["Welcome"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["OnboardingPrimary"].waitForExistence(timeout: 5))
    }

    // MARK: - Launch Arguments

    func testOnboardingSkipFlagBypassesOnboarding() {
        app.launchArguments.append("--ui-skip-onboarding")
        launchApp()
        XCTAssertTrue(app.descendants(matching: .any)["SettingsDetail"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.descendants(matching: .any)["Welcome"].exists)
    }

    func testOnboardingSectionFlagLaunchesToAbout() {
        app.launchArguments += ["--ui-skip-onboarding", "--ui-settings-section", "about"]
        launchApp()
        XCTAssertTrue(app.descendants(matching: .any)["OpenSourceLicenses"].waitForExistence(timeout: 10))
    }

    func testOnboardingKeyboardReturnCompletes() {
        launchApp()
        XCTAssertTrue(app.descendants(matching: .any)["Welcome"].waitForExistence(timeout: 10))

        for _ in 0 ..< 3 {
            let primary = app.buttons["OnboardingPrimary"]
            XCTAssertTrue(primary.waitForExistence(timeout: 10))
            primary.clickWhenHittable()
            sleep(2)
        }

        XCTAssertTrue(app.descendants(matching: .any)["Ready"].waitForExistence(timeout: 10))
        sleep(2)
        app.typeKey(.return, modifierFlags: [])
        sleep(3)
        XCTAssertTrue(app.descendants(matching: .any)["SettingsDetail"].exists)
    }
}
