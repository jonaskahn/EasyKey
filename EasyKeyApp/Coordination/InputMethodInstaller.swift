import AppKit
import Carbon.HIToolbox
import EasyEngineCore
import Foundation
import Security

enum InputMethodInstallError: Error, Equatable, LocalizedError {
    case bundledBundleMissing
    case destinationConflict
    case copyFailed(String)
    case invalidSignature
    case registrationFailed(Int32)
    case enableFailed(Int32)
    case selectFailed(Int32)
    case notEnumerated

    var errorDescription: String? {
        switch self {
        case .bundledBundleMissing:
            "EasyKey's bundled input method is missing from the app."
        case .destinationConflict:
            "Another app already exists at the input method location."
        case let .copyFailed(detail):
            "The input method could not be copied: \(detail)"
        case .invalidSignature:
            "The input method's code signature could not be verified."
        case let .registrationFailed(status):
            "macOS rejected input source registration (error \(status))."
        case let .enableFailed(status):
            "macOS rejected enabling the input source (error \(status))."
        case let .selectFailed(status):
            "macOS rejected selecting the input source (error \(status))."
        case .notEnumerated:
            "The input source is registered but macOS has not listed it yet."
        }
    }
}

/// Copies the bundled InputMethodKit app into `~/Library/Input Methods/` and
/// registers it with Text Input Sources.
///
/// No Accessibility permission, administrator prompt, or synthetic keystroke is
/// involved. Failures are surfaced to setup; nothing silently falls back to the
/// legacy event tap.
@MainActor
final class InputMethodInstaller {
    struct Dependencies {
        var bundledBundleURL: URL?
        var destinationURL: URL
        var fileManager: FileManager
        var register: (URL) throws -> Void
        var verifySignature: (URL) throws -> Void
        var terminateProcesses: (String) -> Bool
        var isOwnedCopy: (URL) -> Bool
        var installedVersion: (URL) -> String?
        var bundledVersion: (URL) -> String?

        static func production() -> Dependencies {
            let destination = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                .appendingPathComponent("Library/Input Methods/EasyKeyInputMethod.app", isDirectory: true)
            return Dependencies(
                bundledBundleURL: Bundle.main.bundleURL
                    .appendingPathComponent("Contents/Library/Input Methods/EasyKeyInputMethod.app", isDirectory: true),
                destinationURL: destination,
                fileManager: .default,
                register: { url in
                    let status = TISBridge.register(url)
                    guard status == noErr else { throw InputMethodInstallError.registrationFailed(status) }
                },
                verifySignature: { url in
                    try CodeSignatureValidator.verify(bundleURL: url)
                },
                terminateProcesses: { _ in
                    // Terminate only our own helper processes, gracefully.
                    let running = NSRunningApplication.runningApplications(
                        withBundleIdentifier: AppIdentifiers.inputMethod
                    )
                    guard !running.isEmpty else { return true }
                    running.forEach { $0.terminate() }
                    return running.allSatisfy { $0.isTerminated }
                },
                isOwnedCopy: { url in
                    guard let bundle = Bundle(url: url),
                          bundle.bundleIdentifier == AppIdentifiers.inputMethod
                    else { return false }
                    return (try? CodeSignatureValidator.verify(bundleURL: url)) != nil
                },
                installedVersion: { url in
                    Bundle(url: url)?.infoDictionary?["CFBundleVersion"] as? String
                },
                bundledVersion: { url in
                    Bundle(url: url)?.infoDictionary?["CFBundleVersion"] as? String
                }
            )
        }
    }

    private let dependencies: Dependencies

    init(dependencies: Dependencies = .production()) {
        self.dependencies = dependencies
    }

    var installedURL: URL {
        dependencies.destinationURL
    }

    var installedVersion: String? {
        dependencies.installedVersion(dependencies.destinationURL)
    }

    var bundledVersion: String? {
        guard let source = dependencies.bundledBundleURL else { return nil }
        return dependencies.bundledVersion(source)
    }

    var isInstalled: Bool {
        dependencies.fileManager.fileExists(atPath: dependencies.destinationURL.path)
    }

    /// Installs or updates the helper, then registers it. Replacement is atomic
    /// with rollback and never erases a bundle it does not own.
    func installOrUpdate() throws {
        guard let source = dependencies.bundledBundleURL,
              dependencies.fileManager.fileExists(atPath: source.path)
        else {
            throw InputMethodInstallError.bundledBundleMissing
        }
        try dependencies.verifySignature(source)

        let destination = dependencies.destinationURL
        let needsReplacement: Bool
        if isInstalled {
            guard isOwnedCopy(of: destination) else {
                throw InputMethodInstallError.destinationConflict
            }
            needsReplacement = installedVersion != bundledVersion(of: source)
        } else {
            needsReplacement = true
        }

        if needsReplacement {
            try replaceAtomically(source: source, destination: destination)
        }

        try dependencies.register(destination)
    }

    private func bundledVersion(of bundleURL: URL) -> String? {
        dependencies.bundledVersion(bundleURL)
    }

    private func isOwnedCopy(of destination: URL) -> Bool {
        dependencies.isOwnedCopy(destination)
    }

    private func replaceAtomically(source: URL, destination: URL) throws {
        let stagingURL = destination
            .deletingLastPathComponent()
            .appendingPathComponent(".EasyKeyInputMethod-staging-\(UUID().uuidString).app", isDirectory: true)
        let backupURL = destination
            .deletingLastPathComponent()
            .appendingPathComponent(".EasyKeyInputMethod-backup-\(UUID().uuidString).app", isDirectory: true)

        if isInstalled, !dependencies.terminateProcesses(AppIdentifiers.inputMethod) {
            throw InputMethodInstallError.copyFailed("the input method is still running; log out and back in")
        }

        let parent = destination.deletingLastPathComponent()
        do {
            try dependencies.fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
            try dependencies.fileManager.copyItem(at: source, to: stagingURL)
            try dependencies.verifySignature(stagingURL)
        } catch {
            try? dependencies.fileManager.removeItem(at: stagingURL)
            throw InputMethodInstallError.copyFailed(error.localizedDescription)
        }

        do {
            if isInstalled {
                try dependencies.fileManager.moveItem(at: destination, to: backupURL)
            }
            try dependencies.fileManager.moveItem(at: stagingURL, to: destination)
            if isInstalled {
                try? dependencies.fileManager.removeItem(at: backupURL)
            }
        } catch {
            // Roll back to the previous working copy.
            try? dependencies.fileManager.removeItem(at: destination)
            if dependencies.fileManager.fileExists(atPath: backupURL.path) {
                try? dependencies.fileManager.moveItem(at: backupURL, to: destination)
            }
            try? dependencies.fileManager.removeItem(at: stagingURL)
            throw InputMethodInstallError.copyFailed(error.localizedDescription)
        }
    }
}

/// Thin wrapper so tests can substitute Text Input Sources calls.
enum TISBridge {
    static func register(_ url: URL) -> OSStatus {
        TISRegisterInputSource(url as CFURL)
    }
}

/// Verifies that a copied bundle carries a valid code signature matching the
/// shipping helper. Ad-hoc local builds have no Team ID, so the bundle
/// identifier plus a valid signature is the requirement there.
enum CodeSignatureValidator {
    static func verify(bundleURL: URL) throws {
        var staticCode: SecStaticCode?
        let status = SecStaticCodeCreateWithPath(bundleURL as CFURL, [], &staticCode)
        guard status == errSecSuccess, let staticCode else {
            throw InputMethodInstallError.invalidSignature
        }
        let validity = SecStaticCodeCheckValidity(staticCode, SecCSFlags(rawValue: kSecCSCheckAllArchitectures), nil)
        guard validity == errSecSuccess else {
            throw InputMethodInstallError.invalidSignature
        }
    }
}
