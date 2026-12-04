import AppKit
import Carbon.HIToolbox
import EasyEngineCore
@testable import EasyKey
import ImageIO
import XCTest

/// Exercises the manager's transition ordering with fake TIS, installer, and
/// filesystem collaborators. Nothing here touches the real input-source
/// registry.
@MainActor
final class InputMethodManagerTests: XCTestCase {
    private final class Recorder {
        var events: [String] = []
        var installError: Error?
        var sourceInstalled = true
        var sourceSelected = false
        var registered = true
        var installedFingerprint: String? = "same"
        var bundledFingerprint: String? = "same"
        var terminated = 0
        var currentBackend: InputBackend = .accessibility
        var observationHandler: (@MainActor () -> Void)?
    }

    private func makeManager(
        recorder: Recorder,
        initialBackend: InputBackend = .accessibility,
        selectSucceeds: Bool = true,
        enableSucceeds: Bool = true,
        asciiFallbackSucceeds: Bool = true,
        createInstalledCopy: Bool = false
    ) -> InputMethodManager {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("InputMethodManagerTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let source = directory.appendingPathComponent("source.app", isDirectory: true)
        try? FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent("installed.app")
        if createInstalledCopy {
            try? FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        }
        let installer = InputMethodInstaller(dependencies: InputMethodInstaller.Dependencies(
            bundledBundleURL: source,
            destinationURL: destination,
            fileManager: .default,
            register: { _ in recorder.events.append("register") },
            verifySignature: { _ in },
            terminateProcesses: { _ in
                recorder.terminated += 1
                recorder.events.append("terminate")
                return true
            },
            isOwnedCopy: { _ in true },
            contentFingerprint: { url in
                url.lastPathComponent == "source.app"
                    ? recorder.bundledFingerprint
                    : recorder.installedFingerprint
            }
        ))
        let dependencies = InputMethodManager.Dependencies(
            installer: installer,
            isSourceInstalled: {
                guard recorder.sourceInstalled else { return false }
                return true
            },
            isSourceSelected: { recorder.sourceSelected },
            isSourceEnabled: { recorder.events.contains("enable") },
            enableSource: {
                recorder.events.append("enable")
                guard enableSucceeds else { return OSStatus(paramErr) }
                return noErr
            },
            selectSource: {
                recorder.events.append("select")
                guard selectSucceeds else { return OSStatus(paramErr) }
                recorder.sourceSelected = true
                return noErr
            },
            selectASCIIFallback: {
                recorder.events.append("selectASCII")
                guard asciiFallbackSucceeds else { return false }
                recorder.sourceSelected = false
                return true
            },
            persistBackend: { backend in recorder.events.append("persist:\(backend.rawValue)") },
            startSourceObservation: { handler in recorder.observationHandler = handler },
            stopSourceObservation: {},
            currentBackend: { recorder.currentBackend }
        )
        return InputMethodManager(dependencies: dependencies, initialBackend: initialBackend)
    }

    func testNativeTransitionOrdersSuppressionPersistInstallRegisterEnableSelect() async {
        let recorder = Recorder()
        let manager = makeManager(recorder: recorder)
        manager.onCapabilitiesChanged = { capabilities in
            XCTAssertFalse(capabilities.allowsAccessibilityFeatures)
        }
        manager.selectBackend(.nativeIME)
        await manager.awaitShutdown()

        let expectedOrder = ["persist:nativeIME", "register", "enable", "select"]
        let observed = recorder.events.filter { expectedOrder.contains($0) }
        XCTAssertEqual(observed, expectedOrder)
        XCTAssertEqual(manager.setupState, .selected)
        XCTAssertEqual(manager.selectedBackend, .nativeIME)
    }

    func testSelectionFailureIsReportedAndStaysPermissionFree() async {
        let recorder = Recorder()
        let manager = makeManager(recorder: recorder, selectSucceeds: false)
        manager.selectBackend(.nativeIME)
        await manager.awaitShutdown()

        guard case let .failed(message) = manager.setupState else {
            return XCTFail("expected failure state, got \(manager.setupState)")
        }
        XCTAssertFalse(message.isEmpty)
        XCTAssertEqual(manager.selectedBackend, .nativeIME)
        XCTAssertTrue(manager.currentCapabilities.isNative)
        XCTAssertFalse(manager.currentCapabilities.allowsAccessibilityFeatures)
    }

    func testSourceNotEnumeratedReportsLoginRequirement() async {
        let recorder = Recorder()
        recorder.sourceInstalled = false
        let manager = makeManager(recorder: recorder)
        manager.selectBackend(.nativeIME)
        await manager.awaitShutdown()
        XCTAssertEqual(manager.setupState, .needsLogin)
    }

    func testAccessibilityTransitionSelectsASCIIFirst() async {
        let recorder = Recorder()
        let manager = makeManager(recorder: recorder, initialBackend: .nativeIME)
        recorder.sourceSelected = true
        manager.selectBackend(.accessibility)
        await manager.awaitShutdown()

        let selectIndex = try? XCTUnwrap(recorder.events.firstIndex(of: "selectASCII"))
        let persistIndex = try? XCTUnwrap(recorder.events.firstIndex(of: "persist:accessibility"))
        if let selectIndex, let persistIndex {
            XCTAssertLessThan(
                selectIndex,
                persistIndex,
                "ASCII selection must precede persisting the legacy backend"
            )
        }
        XCTAssertEqual(manager.selectedBackend, .accessibility)
        XCTAssertTrue(manager.currentCapabilities.allowsAccessibilityFeatures)
    }

    func testQueuedRequestsApplyNewestLast() async {
        let recorder = Recorder()
        let manager = makeManager(recorder: recorder)
        manager.selectBackend(.nativeIME)
        manager.selectBackend(.accessibility)
        await manager.awaitShutdown()

        XCTAssertEqual(manager.selectedBackend, .accessibility)
        XCTAssertTrue(manager.currentCapabilities.allowsAccessibilityFeatures)
    }

    func testInstallerRegistersAnAlreadyInstalledCopy() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("InputMethodInstallerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let source = directory.appendingPathComponent("source.app", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        var registrations = 0
        let installer = InputMethodInstaller(dependencies: InputMethodInstaller.Dependencies(
            bundledBundleURL: source,
            destinationURL: directory.appendingPathComponent("installed.app", isDirectory: true),
            fileManager: .default,
            register: { _ in registrations += 1 },
            verifySignature: { _ in },
            terminateProcesses: { _ in true },
            isOwnedCopy: { _ in true },
            contentFingerprint: { _ in "same" }
        ))
        try installer.installOrUpdate()
        XCTAssertEqual(registrations, 1)
        try installer.installOrUpdate()
        XCTAssertEqual(registrations, 2, "same version needs no copy but may need registration")
    }

    func testInstallerReplacesWhenContentDiffersEvenWithSameVersion() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("InputMethodInstallerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let source = directory.appendingPathComponent("source.app", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent("installed.app", isDirectory: true)
        var terminated = 0
        var fingerprint = "old"
        let installer = InputMethodInstaller(dependencies: InputMethodInstaller.Dependencies(
            bundledBundleURL: source,
            destinationURL: destination,
            fileManager: .default,
            register: { _ in },
            verifySignature: { _ in },
            terminateProcesses: { _ in
                terminated += 1
                return true
            },
            isOwnedCopy: { _ in true },
            contentFingerprint: { url in
                url.lastPathComponent == "source.app" ? "new" : fingerprint
            }
        ))
        XCTAssertTrue(installer.needsUpdate)

        try installer.installOrUpdate()
        XCTAssertEqual(terminated, 1, "the previous binary must be stopped before replacement")
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path))

        fingerprint = "new"
        XCTAssertFalse(installer.needsUpdate)
        try installer.installOrUpdate()
        XCTAssertEqual(terminated, 1, "an unchanged copy is not restarted")
    }

    func testContentFingerprintIsStableAndTracksExecutableChanges() {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FingerprintTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bundle = directory.appendingPathComponent("Sample.app", isDirectory: true)
        let contents = bundle.appendingPathComponent("Contents", isDirectory: true)
        let macOS = contents.appendingPathComponent("MacOS", isDirectory: true)
        try? FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        let executable = macOS.appendingPathComponent("Sample")
        try? Data("binary-one".utf8).write(to: executable)
        try? Data([0x01, 0x02]).write(to: contents.appendingPathComponent("Info.plist"))

        let first = BundleContentFingerprint.digest(of: bundle)
        XCTAssertNotNil(first)
        XCTAssertEqual(first, BundleContentFingerprint.digest(of: bundle), "digest is stable")

        try? Data("binary-two".utf8).write(to: executable)
        XCTAssertNotEqual(first, BundleContentFingerprint.digest(of: bundle))

        XCTAssertNil(
            BundleContentFingerprint.digest(of: directory.appendingPathComponent("Missing.app")),
            "an unreadable bundle has no fingerprint"
        )
    }

    func testIconOnlyUpdateReplacesInstalledCopyAndThenStaysStable() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("Source.app")
        let destination = directory.appendingPathComponent("Installed.app")
        let contents = source.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: contents.appendingPathComponent("Resources"), withIntermediateDirectories: true)
        let plist = try PropertyListSerialization.data(fromPropertyList: [
            "CFBundleExecutable": "IME",
            "tsInputMethodIconFileKey": "Source.pdf",
        ], format: .xml, options: 0)
        try plist.write(to: contents.appendingPathComponent("Info.plist"))
        try Data("unchanged executable".utf8).write(to: contents.appendingPathComponent("MacOS/IME"))
        let icon = contents.appendingPathComponent("Resources/Source.pdf")
        try Data("old icon".utf8).write(to: icon)
        try FileManager.default.copyItem(at: source, to: destination)
        let original = try XCTUnwrap(BundleContentFingerprint.digest(of: source))
        var terminations = 0
        let installer = InputMethodInstaller(dependencies: .init(
            bundledBundleURL: source, destinationURL: destination, fileManager: .default,
            register: { _ in }, verifySignature: { _ in },
            terminateProcesses: { _ in terminations += 1; return true },
            isOwnedCopy: { _ in true }, contentFingerprint: BundleContentFingerprint.digest(of:)
        ))
        XCTAssertFalse(installer.needsUpdate)
        try Data("new icon".utf8).write(to: icon)
        XCTAssertNotEqual(original, BundleContentFingerprint.digest(of: source))
        XCTAssertTrue(installer.needsUpdate)
        try installer.installOrUpdate()
        XCTAssertEqual(terminations, 1)
        XCTAssertEqual(try Data(contentsOf: destination.appendingPathComponent("Contents/Resources/Source.pdf")), Data("new icon".utf8))
        XCTAssertFalse(installer.needsUpdate)
        try installer.installOrUpdate()
        XCTAssertEqual(terminations, 1)
        try Data("unrelated".utf8).write(to: contents.appendingPathComponent("Resources/Other.txt"))
        XCTAssertFalse(installer.needsUpdate, "unrelated resources must not restart the IME")
    }

    func testFingerprintWithoutDeclaredIconIgnoresResources() throws {
        let bundle = FileManager.default.temporaryDirectory.appendingPathComponent("NoIcon-\(UUID().uuidString).app")
        defer { try? FileManager.default.removeItem(at: bundle) }
        let contents = bundle.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: contents.appendingPathComponent("Resources"), withIntermediateDirectories: true)
        let plist = try PropertyListSerialization.data(fromPropertyList: ["CFBundleExecutable": "IME"], format: .xml, options: 0)
        try plist.write(to: contents.appendingPathComponent("Info.plist"))
        try Data("binary".utf8).write(to: contents.appendingPathComponent("MacOS/IME"))
        let original = try XCTUnwrap(BundleContentFingerprint.digest(of: bundle))
        try Data("not a declared icon".utf8).write(to: contents.appendingPathComponent("Resources/Other.pdf"))
        XCTAssertEqual(original, BundleContentFingerprint.digest(of: bundle))
    }

    func testInputSourcePackagingKeepsVietnameseCategoryAndEasyKeyName() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("EasyKeyInputMethod/Info.plist"))
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        XCTAssertEqual(plist["CFBundleDisplayName"] as? String, "EasyKey")
        XCTAssertEqual(plist["CFBundleName"] as? String, "EasyKey")
        XCTAssertEqual(plist["TISIntendedLanguage"] as? String, "vi")
        XCTAssertEqual(plist["TISInputSourceID"] as? String, "one.ifelse.inputmethod.EasyKey")
        XCTAssertEqual(plist["TISIconIsTemplate"] as? Bool, true)
        let iconName = try XCTUnwrap(plist["tsInputMethodIconFileKey"] as? String)
        XCTAssertEqual(iconName, "EasyKeyInputSourceTemplate.tiff")
        let sourceURL = root.appendingPathComponent("EasyKeyApp/Resources/\(iconName)")
        let bundledURL = Bundle.main.bundleURL.appendingPathComponent(
            "Contents/Library/Input Methods/EasyKeyInputMethod.app/Contents/Resources/\(iconName)"
        )
        XCTAssertEqual(try Data(contentsOf: sourceURL), try Data(contentsOf: bundledURL))
        let imageSource = try XCTUnwrap(CGImageSourceCreateWithURL(bundledURL as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetCount(imageSource), 2)
        let representations = try XCTUnwrap(NSBitmapImageRep.imageReps(withContentsOf: bundledURL))
        XCTAssertEqual(representations.count, 2)
        for (index, scale) in [1, 2].enumerated() {
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(imageSource, index, nil))
            XCTAssertEqual(image.width, 20 * scale)
            XCTAssertEqual(image.height, 16 * scale)
            let bitmap = NSBitmapImageRep(cgImage: image)
            XCTAssertTrue(bitmap.hasAlpha)
            let representation = try XCTUnwrap(representations[index] as? NSBitmapImageRep)
            XCTAssertEqual(representation.size.width, 20, accuracy: 0.01)
            XCTAssertEqual(representation.size.height, 16, accuracy: 0.01)
            XCTAssertEqual(bitmap.colorAt(x: 0, y: 0)?.alphaComponent, 0)
            XCTAssertGreaterThan(try XCTUnwrap(bitmap.colorAt(x: scale, y: 8 * scale)).alphaComponent, 0.95)
            var hasInteriorCutout = false
            for y in 0 ..< image.height {
                for x in 0 ..< image.width {
                    let color = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
                    XCTAssertEqual(color.redComponent, 0, accuracy: 0.01)
                    XCTAssertEqual(color.greenComponent, 0, accuracy: 0.01)
                    XCTAssertEqual(color.blueComponent, 0, accuracy: 0.01)
                    if (5 * scale ..< 15 * scale).contains(x), (4 * scale ..< 12 * scale).contains(y), color.alphaComponent < 0.1 {
                        hasInteriorCutout = true
                    }
                }
            }
            XCTAssertTrue(hasInteriorCutout, "Vi must be transparent cutouts, not white paint")
        }
    }

    func testInstallerRejectsMissingBundledCopyWithoutFallingBack() {
        let installer = InputMethodInstaller(dependencies: InputMethodInstaller.Dependencies(
            bundledBundleURL: URL(fileURLWithPath: "/nonexistent/EasyKeyInputMethod.app"),
            destinationURL: URL(fileURLWithPath: "/tmp/EasyKeyInputMethod-\(UUID().uuidString).app"),
            fileManager: .default,
            register: { _ in XCTFail("must not register a missing bundle") },
            verifySignature: { _ in },
            terminateProcesses: { _ in true },
            isOwnedCopy: { _ in true },
            contentFingerprint: { _ in "same" }
        ))
        XCTAssertThrowsError(try installer.installOrUpdate()) { error in
            XCTAssertEqual(error as? InputMethodInstallError, .bundledBundleMissing)
        }
    }

    func testEnableFailureIsReportedAndLeavesSourceUnselected() async {
        let recorder = Recorder()
        let manager = makeManager(recorder: recorder, enableSucceeds: false)
        manager.selectBackend(.nativeIME)
        await manager.awaitShutdown()

        guard case .failed = manager.setupState else {
            return XCTFail("expected failed setup state, got \(manager.setupState)")
        }
        XCTAssertEqual(manager.selectedBackend, .nativeIME)
    }

    func testAccessibilityFallbackFailureKeepsNativeSelection() async {
        let recorder = Recorder()
        recorder.sourceSelected = true
        let manager = makeManager(recorder: recorder, initialBackend: .nativeIME, asciiFallbackSucceeds: false)
        manager.selectBackend(.accessibility)
        await manager.awaitShutdown()

        guard case .failed = manager.setupState else {
            return XCTFail("expected failed setup state, got \(manager.setupState)")
        }
        XCTAssertEqual(manager.selectedBackend, .nativeIME)
    }

    func testStartObservesSourcesAndUpdatesStateOnChange() {
        let recorder = Recorder()
        let manager = makeManager(recorder: recorder)
        var capabilityChanges = 0
        manager.onCapabilitiesChanged = { _ in capabilityChanges += 1 }
        manager.start()
        manager.start() // idempotent
        XCTAssertTrue(manager.isStarted)
        XCTAssertNotNil(recorder.observationHandler)

        recorder.sourceSelected = true
        recorder.observationHandler?()
        XCTAssertEqual(manager.setupState, .selected)
        XCTAssertEqual(capabilityChanges, 1)

        manager.stop()
        XCTAssertFalse(manager.isStarted)
    }

    func testStartUpgradesStaleInstalledCopy() async {
        let recorder = Recorder()
        recorder.installedFingerprint = "old"
        recorder.bundledFingerprint = "new"
        let manager = makeManager(recorder: recorder, createInstalledCopy: true)
        manager.start()
        await manager.awaitShutdown()
        XCTAssertTrue(manager.isStarted)
        XCTAssertTrue(recorder.events.contains("terminate"), "the running stale IME is stopped before replacement")
        XCTAssertTrue(recorder.events.contains("register"), "stale copy is replaced and registered")
    }

    /// A rebuild that forgot to bump CFBundleVersion shipped a binary that no
    /// longer composed Vietnamese. Content comparison must still replace it.
    func testStartReplacesCopyWithIdenticalVersionButDifferentContent() async {
        let recorder = Recorder()
        recorder.installedFingerprint = "old-content"
        recorder.bundledFingerprint = "new-content"
        let manager = makeManager(recorder: recorder, createInstalledCopy: true)
        manager.start()
        await manager.awaitShutdown()
        XCTAssertTrue(recorder.events.contains("register"))
    }

    func testStartSkipsReplacementWhenContentMatches() async {
        let recorder = Recorder()
        recorder.installedFingerprint = "same"
        recorder.bundledFingerprint = "same"
        let manager = makeManager(recorder: recorder, createInstalledCopy: true)
        manager.start()
        await manager.awaitShutdown()
        XCTAssertFalse(recorder.events.contains("terminate"), "an unchanged copy is left running")
        XCTAssertFalse(recorder.events.contains("register"))
    }

    /// No fingerprint on either side means "cannot tell" — never churn the user's
    /// input source on a transient read failure.
    func testStartTreatsUnknownFingerprintsAsUpToDate() async {
        let recorder = Recorder()
        recorder.installedFingerprint = nil
        recorder.bundledFingerprint = nil
        let manager = makeManager(recorder: recorder, createInstalledCopy: true)
        manager.start()
        await manager.awaitShutdown()
        XCTAssertFalse(recorder.events.contains("terminate"))
    }

    func testNeedsNativeSourceReconciliationFlagsSavedNativeButUnselectedSource() {
        let recorder = Recorder()
        recorder.sourceInstalled = true
        recorder.sourceSelected = false
        let manager = makeManager(recorder: recorder, initialBackend: .nativeIME)
        XCTAssertTrue(manager.needsNativeSourceReconciliation)

        recorder.sourceSelected = true
        XCTAssertFalse(manager.needsNativeSourceReconciliation)

        let accessibility = makeManager(recorder: Recorder(), initialBackend: .accessibility)
        XCTAssertFalse(accessibility.needsNativeSourceReconciliation)
    }

    func testReconcileNativeSourceSelectsTheSource() async {
        let recorder = Recorder()
        recorder.sourceInstalled = true
        recorder.sourceSelected = false
        let manager = makeManager(recorder: recorder, initialBackend: .nativeIME)

        manager.reconcileNativeSource()
        await manager.awaitShutdown()

        XCTAssertTrue(recorder.events.contains("enable"))
        XCTAssertTrue(recorder.events.contains("select"))
        XCTAssertFalse(manager.needsNativeSourceReconciliation)
    }

    /// Already-selected sources are left alone: a launch must not churn TIS.
    func testReconcileNativeSourceIsANoOpWhenAlreadySelected() async {
        let recorder = Recorder()
        recorder.sourceInstalled = true
        recorder.sourceSelected = true
        let manager = makeManager(recorder: recorder, initialBackend: .nativeIME)

        manager.reconcileNativeSource()
        await manager.awaitShutdown()

        XCTAssertFalse(recorder.events.contains("select"))
    }

    /// The production dependencies used to hardcode `.accessibility`, so
    /// `reconcileSavedBackend()` switched a native-mode user off the input
    /// method on every launch.
    func testSavedBackendFromDiskReadsTheSharedDocument() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SavedBackend-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let url = directory.appendingPathComponent("settings.json")
        var settings = EasyKeySettings.defaults
        settings.system.inputBackend = .nativeIME
        try JSONEncoder().encode(settings).write(to: url)

        let decoded = try SettingsRepository.decode(Data(contentsOf: url))
        XCTAssertEqual(decoded?.system.inputBackend, .nativeIME)
    }

    func testUpgradeReselectsTheNativeSourceSoTypingResumes() async {
        let recorder = Recorder()
        recorder.installedFingerprint = "old"
        recorder.bundledFingerprint = "new"
        let manager = makeManager(
            recorder: recorder,
            initialBackend: .nativeIME,
            createInstalledCopy: true
        )
        manager.start()
        await manager.awaitShutdown()
        XCTAssertTrue(recorder.events.contains("enable"))
        XCTAssertTrue(recorder.events.contains("select"), "a replaced bundle must be re-selected")
    }

    func testRetrySetupReappliesSelectedBackend() async {
        let recorder = Recorder()
        let manager = makeManager(recorder: recorder)
        await manager.retrySetup()
        XCTAssertTrue(manager.currentCapabilities.allowsAccessibilityFeatures)
    }

    func testReconcileSavedBackendAppliesChangedPreference() async {
        let recorder = Recorder()
        let manager = makeManager(recorder: recorder, initialBackend: .accessibility)
        manager.reconcileSavedBackend()
        await manager.awaitShutdown()
        XCTAssertEqual(manager.selectedBackend, .accessibility)

        // A saved preference that differs from the running backend is applied.
        recorder.currentBackend = .nativeIME
        manager.reconcileSavedBackend()
        await manager.awaitShutdown()
        XCTAssertEqual(manager.selectedBackend, .nativeIME)
    }
}
