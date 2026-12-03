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
    }

    private func makeManager(
        recorder: Recorder,
        initialBackend: InputBackend = .accessibility,
        selectSucceeds: Bool = true
    ) -> InputMethodManager {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("InputMethodManagerTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let source = directory.appendingPathComponent("source.app", isDirectory: true)
        try? FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let installer = InputMethodInstaller(dependencies: InputMethodInstaller.Dependencies(
            bundledBundleURL: source,
            destinationURL: directory.appendingPathComponent("installed.app"),
            fileManager: .default,
            register: { _ in recorder.events.append("register") },
            verifySignature: { _ in },
            terminateProcesses: { _ in true },
            isOwnedCopy: { _ in true },
            installedVersion: { _ in "15" },
            bundledVersion: { _ in "15" }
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
                recorder.sourceSelected = false
                return true
            },
            persistBackend: { backend in recorder.events.append("persist:\(backend.rawValue)") },
            startSourceObservation: { _ in },
            stopSourceObservation: {},
            currentBackend: { initialBackend }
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
}
