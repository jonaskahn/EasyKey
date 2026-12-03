import Carbon.HIToolbox
import EasyEngineCore
import Foundation

/// UI tests must never install or select a real input source. This manager
/// substitutes TIS and installer collaborators so the picker and status UI can
/// be exercised without touching the test user's keyboard sources.
enum UITestInputMethodManager {
    @MainActor
    static func make() -> InputMethodManager {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("EasyKeyUITests-InputMethod", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let installer = InputMethodInstaller(dependencies: InputMethodInstaller.Dependencies(
            bundledBundleURL: directory.appendingPathComponent("source.app"),
            destinationURL: directory.appendingPathComponent("installed.app"),
            fileManager: .default,
            register: { _ in },
            verifySignature: { _ in },
            terminateProcesses: { _ in true },
            isOwnedCopy: { _ in true },
            installedVersion: { _ in nil },
            bundledVersion: { _ in "15" }
        ))
        return InputMethodManager(
            dependencies: InputMethodManager.Dependencies(
                installer: installer,
                isSourceInstalled: { true },
                isSourceSelected: { false },
                isSourceEnabled: { true },
                enableSource: { noErr },
                selectSource: { noErr },
                selectASCIIFallback: { true },
                persistBackend: { _ in },
                startSourceObservation: { _ in },
                stopSourceObservation: {},
                currentBackend: { .accessibility }
            )
        )
    }
}
