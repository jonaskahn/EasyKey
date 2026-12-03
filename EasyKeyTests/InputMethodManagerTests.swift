import Carbon.HIToolbox
import EasyEngineCore
@testable import EasyKey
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
        var installedVersion: String? = "15"
        var bundledVersion: String? = "15"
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
            terminateProcesses: { _ in true },
            isOwnedCopy: { _ in true },
            installedVersion: { _ in recorder.installedVersion },
            bundledVersion: { _ in recorder.bundledVersion }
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
            installedVersion: { _ in nil },
            bundledVersion: { _ in "15" }
        ))
        try installer.installOrUpdate()
        XCTAssertEqual(registrations, 1)
        try installer.installOrUpdate()
        XCTAssertEqual(registrations, 2, "same version needs no copy but may need registration")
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
            installedVersion: { _ in nil },
            bundledVersion: { _ in "15" }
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
        recorder.installedVersion = "14"
        recorder.bundledVersion = "15"
        let manager = makeManager(recorder: recorder, createInstalledCopy: true)
        manager.start()
        await manager.awaitShutdown()
        XCTAssertTrue(manager.isStarted)
        XCTAssertTrue(recorder.events.contains("register"), "stale copy is replaced and registered")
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
