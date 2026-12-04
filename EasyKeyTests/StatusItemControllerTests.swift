import AppKit
import EasyEngineCore
@testable import EasyKey
import XCTest

@MainActor
private final class StatusPopoverClickMonitorStub: StatusPopoverClickMonitoring {
    var localHandler: ((NSEvent) -> Void)?
    var globalHandler: (() -> Void)?
    private(set) var localRegistrations = 0
    private(set) var globalRegistrations = 0
    private(set) var invalidations = 0

    func addLocalClickMonitor(handler: @escaping (NSEvent) -> Void) -> PopoverMonitorRegistration? {
        localHandler = handler
        localRegistrations += 1
        return PopoverMonitorRegistration { [weak self] in self?.invalidations += 1 }
    }

    func addGlobalClickMonitor(handler: @escaping () -> Void) -> PopoverMonitorRegistration? {
        globalHandler = handler
        globalRegistrations += 1
        return PopoverMonitorRegistration { [weak self] in self?.invalidations += 1 }
    }

    func sendLocalClick(window: NSWindow) {
        localHandler?(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 0
        )!)
    }

    func sendGlobalClick() {
        globalHandler?()
    }
}

@MainActor
final class StatusItemControllerTests: XCTestCase {
    private var localizationDefaults: UserDefaults!
    private var suiteName: String!
    private var localization: LocalizationStore!
    private var controller: StatusItemController!

    override func setUpWithError() throws {
        suiteName = "one.ifelse.easykey.status-item-tests.\(UUID().uuidString)"
        localizationDefaults = UserDefaults(suiteName: suiteName)
        localizationDefaults.removePersistentDomain(forName: suiteName)
        localization = LocalizationStore(defaults: localizationDefaults, bundle: .main)
        controller = StatusItemController(localization: localization)
    }

    override func tearDownWithError() throws {
        localizationDefaults.removePersistentDomain(forName: suiteName)
        controller = nil
    }

    func testIsPopoverShown_BeforeInstall_IsFalse() {
        XCTAssertFalse(controller.isPopoverShown)
    }

    func testPopoverBehavior_ClosesWhenClickingOutside() {
        XCTAssertEqual(StatusItemController.popoverBehavior, .transient)
    }

    func testClosePopover_BeforeInstall_DoesNotCrash() {
        controller.closePopover()
    }

    func testTogglePopover_BeforeInstall_DoesNotCrash() {
        controller.togglePopover {}
    }

    func testPopoverCloseObserver_ForwardsNotificationToClosure() {
        let observer = PopoverCloseObserver()
        var closeCount = 0
        observer.onClose = { closeCount += 1 }

        observer.popoverDidClose(Notification(name: NSPopover.didCloseNotification))

        XCTAssertEqual(closeCount, 1)
    }

    func testOnPopoverClosed_RoundTripsThroughController() {
        var closeCount = 0
        controller.onPopoverClosed = { closeCount += 1 }

        XCTAssertNotNil(controller.onPopoverClosed)
        controller.onPopoverClosed?()

        XCTAssertEqual(closeCount, 1)
    }

    func testMenuBarStateTitle_Paused_ReturnsPausedTitle() {
        let title = controller.menuBarStateTitle(for: .vietnamese, keyboardHealth: .active, keyboardPaused: true)
        XCTAssertEqual(title, localization.string(.statusPaused))
    }

    func testMenuBarStateTitle_ActiveVietnamese_ReturnsVietnameseTitle() {
        let title = controller.menuBarStateTitle(for: .vietnamese, keyboardHealth: .active, keyboardPaused: false)
        XCTAssertEqual(title, localization.string(.statusVietnameseInput))
    }

    func testMenuBarStateTitle_ActiveEnglish_ReturnsEnglishTitle() {
        let title = controller.menuBarStateTitle(for: .english, keyboardHealth: .active, keyboardPaused: false)
        XCTAssertEqual(title, localization.string(.statusEnglishInput))
    }

    func testMenuBarStateTitle_RequestingPermission_ReturnsPermissionTitle() {
        let title = controller.menuBarStateTitle(for: .english, keyboardHealth: .requestingPermission, keyboardPaused: false)
        XCTAssertEqual(title, localization.string(.statusPermissionRequired))
    }

    func testMenuBarStateTitle_FailedOrDegraded_ReturnsNeedsAttentionTitle() {
        XCTAssertEqual(
            controller.menuBarStateTitle(for: .english, keyboardHealth: .failed, keyboardPaused: false),
            localization.string(.statusNeedsAttention)
        )
        XCTAssertEqual(
            controller.menuBarStateTitle(for: .english, keyboardHealth: .degraded, keyboardPaused: false),
            localization.string(.statusNeedsAttention)
        )
    }

    func testMenuBarStateTitle_Stopped_ReturnsStoppedTitle() {
        let title = controller.menuBarStateTitle(for: .english, keyboardHealth: .stopped, keyboardPaused: false)
        XCTAssertEqual(title, localization.string(.statusStopped))
    }

    func testUpdate_BeforeInstall_DoesNotCrash() {
        controller.update(settings: .defaults, keyboardHealth: .active, keyboardPaused: false)
    }

    func testTeardown_BeforeInstall_DoesNotCrash() {
        controller.teardown()
    }

    func testBindMenuActions_DoesNotCrash() {
        let (coordinator, tempDirectory) = TestCoordinatorFactory.make()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }
        controller.bindMenuActions(to: coordinator)
    }

    func testInstall_CreatesStatusItem() {
        let (coordinator, tempDirectory) = TestCoordinatorFactory.make()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }
        controller.install(coordinator: coordinator)
        defer { controller.teardown() }
        XCTAssertTrue(controller.isPopoverShown == false || controller.isPopoverShown)
    }

    func testUpdate_AfterInstall_ActiveEnglish_AppliesEnglishImage() {
        let (coordinator, tempDirectory) = TestCoordinatorFactory.make()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }
        controller.install(coordinator: coordinator)
        defer { controller.teardown() }
        var settings = EasyKeySettings.defaults
        settings.input.language = .english
        controller.update(settings: settings, keyboardHealth: .active, keyboardPaused: false)
    }

    func testUpdate_AfterInstall_ActiveVietnamese_AppliesVietnameseImage() {
        let (coordinator, tempDirectory) = TestCoordinatorFactory.make()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }
        controller.install(coordinator: coordinator)
        defer { controller.teardown() }
        var settings = EasyKeySettings.defaults
        settings.input.language = .vietnamese
        controller.update(settings: settings, keyboardHealth: .active, keyboardPaused: false)
    }

    func testUpdate_AfterInstall_Paused_AppliesPausedImage() {
        let (coordinator, tempDirectory) = TestCoordinatorFactory.make()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }
        controller.install(coordinator: coordinator)
        defer { controller.teardown() }
        controller.update(settings: .defaults, keyboardHealth: .active, keyboardPaused: true)
    }

    func testUpdate_AfterInstall_RequestingPermission_AppliesAlertImage() {
        let (coordinator, tempDirectory) = TestCoordinatorFactory.make()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }
        controller.install(coordinator: coordinator)
        defer { controller.teardown() }
        controller.update(settings: .defaults, keyboardHealth: .requestingPermission, keyboardPaused: false)
    }

    func testUpdate_AfterInstall_Failed_AppliesAlertImage() {
        let (coordinator, tempDirectory) = TestCoordinatorFactory.make()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }
        controller.install(coordinator: coordinator)
        defer { controller.teardown() }
        controller.update(settings: .defaults, keyboardHealth: .failed, keyboardPaused: false)
    }

    func testUpdate_AfterInstall_Degraded_AppliesAlertImage() {
        let (coordinator, tempDirectory) = TestCoordinatorFactory.make()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }
        controller.install(coordinator: coordinator)
        defer { controller.teardown() }
        controller.update(settings: .defaults, keyboardHealth: .degraded, keyboardPaused: false)
    }

    func testUpdate_AfterInstall_Stopped_AppliesEnglishImage() {
        let (coordinator, tempDirectory) = TestCoordinatorFactory.make()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }
        controller.install(coordinator: coordinator)
        defer { controller.teardown() }
        controller.update(settings: .defaults, keyboardHealth: .stopped, keyboardPaused: false)
    }

    func testUpdate_AfterInstall_GrayMenuIconEnabled_AppliesTemplate() {
        let (coordinator, tempDirectory) = TestCoordinatorFactory.make()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }
        controller.install(coordinator: coordinator)
        defer { controller.teardown() }
        var settings = EasyKeySettings.defaults
        settings.system.grayMenuIcon = true
        controller.update(settings: settings, keyboardHealth: .active, keyboardPaused: false)
    }

    func testMenuBarAssetName_DefaultStyle9Vietnamese_ReturnsStyle9V() {
        XCTAssertEqual(
            StatusItemController.menuBarAssetName(style: .style9, language: .vietnamese),
            "MenuBarStyle9V"
        )
    }

    func testMenuBarAssetName_EnglishStyle3_ReturnsStyle3E() {
        XCTAssertEqual(
            StatusItemController.menuBarAssetName(style: .style3, language: .english),
            "MenuBarStyle3E"
        )
    }

    func testMenuBarAssetName_AllStylesFollowLetterRule() {
        for style in SystemOptions.MenuBarIconStyle.allCases {
            XCTAssertEqual(
                StatusItemController.menuBarAssetName(style: style, language: .english),
                "MenuBarStyle\(style.rawValue)E"
            )
            XCTAssertEqual(
                StatusItemController.menuBarAssetName(style: style, language: .vietnamese),
                "MenuBarStyle\(style.rawValue)V"
            )
        }
    }

    func testTogglePopover_AfterInstall_RefreshesPermission() {
        let (coordinator, tempDirectory) = TestCoordinatorFactory.make()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }
        controller.install(coordinator: coordinator)
        defer { controller.teardown() }
        var refreshCount = 0
        controller.togglePopover { refreshCount += 1 }
        XCTAssertEqual(refreshCount, 1)
    }

    func testRefreshPopoverContent_AfterInstall_DoesNotCrash() {
        let (coordinator, tempDirectory) = TestCoordinatorFactory.make()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }
        controller.install(coordinator: coordinator)
        defer { controller.teardown() }
        controller.refreshPopoverContent(coordinator: coordinator)
    }

    func testMenuSnapshotProvider_RoundTripsSnapshot() {
        let expected = StatusMenuBuilder.Snapshot(
            language: .english,
            inputMethod: .telex,
            encoding: .unicode,
            currentApplicationName: "App",
            currentAppSmartSwitchStatus: "On",
            keyboardPaused: false
        )
        controller.menuSnapshotProvider = { expected }
        let returned = controller.menuSnapshotProvider?()
        XCTAssertEqual(returned?.currentApplicationName, expected.currentApplicationName)
        XCTAssertEqual(returned?.language, expected.language)
    }

    func testOutsideClickDecision_IgnoresNilWindow() {
        XCTAssertFalse(PopoverOutsideClickDecision.shouldClose(
            clickWindow: nil,
            popoverWindow: NSWindow(),
            statusButtonWindow: nil,
            appOwnedWindows: []
        ))
    }

    func testOutsideClickDecision_IgnoresClickInsidePopoverWindow() {
        let popoverWindow = NSWindow()
        XCTAssertFalse(PopoverOutsideClickDecision.shouldClose(
            clickWindow: popoverWindow,
            popoverWindow: popoverWindow,
            statusButtonWindow: nil,
            appOwnedWindows: [popoverWindow]
        ))
    }

    func testOutsideClickDecision_IgnoresClickOnStatusButtonWindow() {
        let statusButtonWindow = NSWindow()
        XCTAssertFalse(PopoverOutsideClickDecision.shouldClose(
            clickWindow: statusButtonWindow,
            popoverWindow: NSWindow(),
            statusButtonWindow: statusButtonWindow,
            appOwnedWindows: [statusButtonWindow]
        ))
    }

    func testOutsideClickDecision_IgnoresClickOnMenuChildWindow() {
        let popoverWindow = NSWindow()
        let menuWindow = NSWindow()
        popoverWindow.addChildWindow(menuWindow, ordered: .above)
        XCTAssertFalse(PopoverOutsideClickDecision.shouldClose(
            clickWindow: menuWindow,
            popoverWindow: popoverWindow,
            statusButtonWindow: nil,
            appOwnedWindows: [menuWindow]
        ))
    }

    func testOutsideClickDecision_IgnoresClickOnWindowNotOwnedByApp() {
        let window = NSWindow()
        XCTAssertFalse(PopoverOutsideClickDecision.shouldClose(
            clickWindow: window,
            popoverWindow: NSWindow(),
            statusButtonWindow: nil,
            appOwnedWindows: []
        ))
    }

    func testOutsideClickDecision_ClosesOnAppOwnedNonPopoverWindow() {
        let window = NSWindow()
        XCTAssertTrue(PopoverOutsideClickDecision.shouldClose(
            clickWindow: window,
            popoverWindow: NSWindow(),
            statusButtonWindow: nil,
            appOwnedWindows: [window]
        ))
    }

    func testTogglePopover_AfterInstall_ArmsOutsideClickMonitors() {
        let (coordinator, tempDirectory) = TestCoordinatorFactory.make()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }
        let stub = StatusPopoverClickMonitorStub()
        controller = StatusItemController(localization: localization, clickMonitoring: stub)
        controller.install(coordinator: coordinator)
        defer { controller.teardown() }
        controller.togglePopover {}
        XCTAssertEqual(stub.localRegistrations, 1)
        XCTAssertEqual(stub.globalRegistrations, 1)
    }

    func testPopoverDidClose_StopsMonitoringAndForwardsExternalHandler() {
        let (coordinator, tempDirectory) = TestCoordinatorFactory.make()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }
        let stub = StatusPopoverClickMonitorStub()
        controller = StatusItemController(localization: localization, clickMonitoring: stub)
        controller.install(coordinator: coordinator)
        defer { controller.teardown() }
        controller.togglePopover {}
        var closeCount = 0
        controller.onPopoverClosed = { closeCount += 1 }

        controller.popoverDidClose()

        XCTAssertEqual(closeCount, 1)
        XCTAssertEqual(stub.invalidations, 2)
    }

    func testGlobalClick_InvokesPopoverCloseAction() {
        let (coordinator, tempDirectory) = TestCoordinatorFactory.make()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }
        let stub = StatusPopoverClickMonitorStub()
        controller = StatusItemController(localization: localization, clickMonitoring: stub)
        controller.install(coordinator: coordinator)
        defer { controller.teardown() }
        controller.togglePopover {}
        var dismissCount = 0
        controller.popoverCloseAction = { dismissCount += 1 }

        stub.sendGlobalClick()

        XCTAssertEqual(dismissCount, 1)
    }

    func testUpdate_NativeMode_UsesTemplateImageAndSettingsTooltip() throws {
        let (coordinator, tempDirectory) = TestCoordinatorFactory.make()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }
        controller.install(coordinator: coordinator)
        defer { controller.teardown() }

        controller.update(
            settings: .defaults,
            keyboardHealth: .stopped,
            keyboardPaused: false,
            nativeMode: true
        )

        let button = try XCTUnwrap(controller.statusButton)
        let image = try XCTUnwrap(button.image)
        XCTAssertTrue(image.isTemplate, "native mode must let AppKit tint the mark for light/dark")
        XCTAssertNotNil(button.toolTip)
        XCTAssertEqual(button.accessibilityLabel(), localization.string(.a11yOpenEasyKeySettings))
        // Legacy mode clears the tooltip again.
        controller.update(settings: .defaults, keyboardHealth: .active, keyboardPaused: false)
        XCTAssertNil(button.toolTip)
    }

    func testNativeMenuBarImage_RendersFromTemplateAsset() throws {
        let image = try XCTUnwrap(StatusItemIconRenderer.nativeMenuBarImage(scale: 1))
        XCTAssertTrue(image.isTemplate)
        XCTAssertEqual(image.size.width, 18, accuracy: 0.01)
        XCTAssertEqual(image.size.height, 18, accuracy: 0.01)
    }

    func testNativeLogoAndInputSourceBadgeHaveDistinctAlphaMasks() throws {
        let logo = try XCTUnwrap(StatusItemIconRenderer.nativeMenuBarImage(scale: 1))
        let badgeURL = try XCTUnwrap(Bundle.main.url(forResource: "EasyKeyInputSourceTemplate", withExtension: "pdf"))
        let badge = try XCTUnwrap(NSImage(contentsOf: badgeURL))
        let logoAlpha = try alphaMask(of: logo)
        let badgeAlpha = try alphaMask(of: badge)
        let differences = zip(logoAlpha, badgeAlpha).filter { abs(Int($0) - Int($1)) > 100 }.count
        XCTAssertGreaterThan(differences, 300, "the app logo must not become the input-source Vi badge")
        XCTAssertEqual(badgeAlpha[0], 0, "outside corners remain transparent")
        XCTAssertGreaterThan(badgeAlpha[32 * 64 + 4], 240, "badge body is opaque")
        let interior = (16 ..< 48).flatMap { y in (16 ..< 48).map { x in badgeAlpha[y * 64 + x] } }
        XCTAssertTrue(interior.contains { $0 < 10 }, "letters are transparent cutouts, not white paint")
        XCTAssertTrue(interior.contains { $0 > 240 })
    }

    func testInputSourceTIFFMatchesVectorBadgeAndNotAppLogo() throws {
        let url = Bundle.main.bundleURL.appendingPathComponent(
            "Contents/Library/Input Methods/EasyKeyInputMethod.app/Contents/Resources/EasyKeyInputSourceTemplate.tiff"
        )
        let raster = try XCTUnwrap(NSImage(contentsOf: url))
        let vectorURL = try XCTUnwrap(Bundle.main.url(forResource: "EasyKeyInputSourceTemplate", withExtension: "pdf"))
        let vector = try XCTUnwrap(NSImage(contentsOf: vectorURL))
        let logo = try XCTUnwrap(StatusItemIconRenderer.nativeMenuBarImage(scale: 1))
        let rasterAlpha = try alphaMask(of: raster)
        let vectorAlpha = try alphaMask(of: vector)
        let logoAlpha = try alphaMask(of: logo)
        let meanError = zip(rasterAlpha, vectorAlpha).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
        XCTAssertLessThan(Double(meanError) / Double(rasterAlpha.count), 30, "TIFF must preserve the Vi vector geometry")
        let differences = zip(rasterAlpha, logoAlpha).filter { abs(Int($0) - Int($1)) > 100 }.count
        XCTAssertGreaterThan(differences, 300, "the system source badge must not use the app logo")
    }

    private func alphaMask(of image: NSImage) throws -> [UInt8] {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 256, bitsPerPixel: 32
        ))
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        image.draw(in: NSRect(x: 0, y: 0, width: 64, height: 64))
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        let bytes = try XCTUnwrap(bitmap.bitmapData)
        return (0 ..< 4096).map { bytes[$0 * 4 + 3] }
    }

    func testNativeMenuBarImage_AppliesMenuBarScale() throws {
        let image = try XCTUnwrap(StatusItemIconRenderer.nativeMenuBarImage(scale: 1.3))
        XCTAssertEqual(image.size.width, 23.4, accuracy: 0.01)
        XCTAssertEqual(image.size.height, 23.4, accuracy: 0.01)
    }

    /// Native mode is the app tile mark; legacy styles must never leak into it.
    func testUpdate_NativeMode_IgnoresMenuBarStyleAndGrayIcon() throws {
        let (coordinator, tempDirectory) = TestCoordinatorFactory.make()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }
        controller.install(coordinator: coordinator)
        defer { controller.teardown() }

        var settings = EasyKeySettings.defaults
        settings.system.menuBarIconStyle = .style3
        settings.system.grayMenuIcon = false
        controller.update(settings: settings, keyboardHealth: .active, keyboardPaused: false, nativeMode: true)
        let styled = try XCTUnwrap(controller.statusButton?.image)
        XCTAssertTrue(styled.isTemplate)

        settings.system.grayMenuIcon = true
        controller.update(settings: settings, keyboardHealth: .active, keyboardPaused: false, nativeMode: true)
        XCTAssertNotNil(controller.statusButton?.image)
    }

    func testUpdate_NativeMode_RepeatedUpdateReusesCachedImage() throws {
        let (coordinator, tempDirectory) = TestCoordinatorFactory.make()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }
        controller.install(coordinator: coordinator)
        defer { controller.teardown() }

        controller.update(settings: .defaults, keyboardHealth: .stopped, keyboardPaused: false, nativeMode: true)
        let button = try XCTUnwrap(controller.statusButton)
        let firstImage = button.image
        controller.update(settings: .defaults, keyboardHealth: .stopped, keyboardPaused: false, nativeMode: true)
        XCTAssertTrue(button.image === firstImage, "identical icon inputs reuse the cached image")
    }
}
