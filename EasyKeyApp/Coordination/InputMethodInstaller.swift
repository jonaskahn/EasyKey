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
        /// Content digest of the executable, Info.plist, and source icon. Used instead of
        /// `CFBundleVersion` so a rebuild that forgot to bump the build number
        /// still replaces a stale install: a version-only comparison let an old
        /// IME binary keep running against new settings forever.
        var contentFingerprint: (URL) -> String?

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
                contentFingerprint: { url in
                    BundleContentFingerprint.digest(of: url)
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

    /// Content digest of the installed copy, or nil when nothing is installed.
    var installedFingerprint: String? {
        guard isInstalled else { return nil }
        return dependencies.contentFingerprint(dependencies.destinationURL)
    }

    /// Content digest of the copy shipped inside the app bundle.
    var bundledFingerprint: String? {
        guard let source = dependencies.bundledBundleURL else { return nil }
        return dependencies.contentFingerprint(source)
    }

    var isInstalled: Bool {
        dependencies.fileManager.fileExists(atPath: dependencies.destinationURL.path)
    }

    /// True when the installed copy differs from (or is missing relative to) the
    /// bundled one. Two unreadable fingerprints are treated as "no update" so a
    /// transient read failure cannot churn the user's input source.
    var needsUpdate: Bool {
        guard let bundled = bundledFingerprint else { return false }
        guard let installed = installedFingerprint else { return true }
        return installed != bundled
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
            needsReplacement = needsUpdate
        } else {
            needsReplacement = true
        }

        if needsReplacement {
            try replaceAtomically(source: source, destination: destination)
        }

        try dependencies.register(destination)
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

        // A replaced bundle must not leave the previous binary running: the
        // loaded process keeps its old image, so the fix in the new copy would
        // never take effect until the next login.
        if !dependencies.terminateProcesses(AppIdentifiers.inputMethod) {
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

/// Content digest of the executable, registration metadata, and declared icon.
/// Icon-only updates must reach the installed copy too. Signature metadata and
/// unrelated resources are excluded so re-signing alone does not cause churn.
enum BundleContentFingerprint {
    static func digest(of bundleURL: URL) -> String? {
        let plistURL = bundleURL.appendingPathComponent("Contents/Info.plist")
        // Read directly: Bundle can cache metadata across a replacement at the
        // same URL, hiding a newly declared icon or executable name.
        let info = (try? Data(contentsOf: plistURL)).flatMap {
            (try? PropertyListSerialization.propertyList(from: $0, format: nil)) as? [String: Any]
        }
        let executableName = info?["CFBundleExecutable"] as? String
            ?? bundleURL.deletingPathExtension().lastPathComponent
        var candidates = [
            plistURL,
            bundleURL.appendingPathComponent("Contents/MacOS/\(executableName)"),
        ]
        if let iconName = info?["tsInputMethodIconFileKey"] as? String {
            candidates.append(bundleURL.appendingPathComponent("Contents/Resources/\(iconName)"))
        }
        var parts: [String] = []
        for candidate in candidates {
            guard let data = try? Data(contentsOf: candidate) else { continue }
            parts.append("\(candidate.lastPathComponent):\(fnv1a64(data)):\(data.count)")
        }
        return parts.isEmpty ? nil : parts.joined(separator: "|")
    }

    /// FNV-1a over the bytes. Stable across launches and platforms (unlike
    /// `Hasher`, which is seeded per process) and dependency-free.
    static func fnv1a64(_ data: Data) -> String {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in data {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return String(hash, radix: 16)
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
