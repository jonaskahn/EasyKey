import AppKit
import EasyEngineCore
import InputMethodKit

/// Client indirection so the controller's mutation protocol is testable without
/// a live InputMethodKit session.
protocol InputMethodTextClient: AnyObject {
    var bundleIdentifier: String? { get }
    var hideCompositionUnderline: Bool { get set }
    /// Replaces the owned mark. An empty string clears it.
    func setMarkedText(_ text: String)
    /// Inserts text at the caret, replacing the current mark.
    func insertText(_ text: String)
}

/// Adapts an `IMKTextInput` client to `InputMethodTextClient`.
final class IMKTextClientAdapter: InputMethodTextClient {
    var hideCompositionUnderline = false

    static func markedText(_ text: String, hideUnderline: Bool) -> Any {
        guard hideUnderline else { return text }
        return NSAttributedString(string: text, attributes: [.underlineStyle: 0])
    }

    private let client: IMKTextInput

    init(client: IMKTextInput) {
        self.client = client
    }

    var bundleIdentifier: String? {
        client.bundleIdentifier()
    }

    func setMarkedText(_ text: String) {
        let selection = NSRange(location: text.utf16.count, length: 0)
        let replacement = NSRange(location: NSNotFound, length: NSNotFound)
        client.setMarkedText(
            Self.markedText(text, hideUnderline: hideCompositionUnderline),
            selectionRange: selection,
            replacementRange: replacement
        )
    }

    func insertText(_ text: String) {
        let replacement = NSRange(location: NSNotFound, length: NSNotFound)
        client.insertText(text, replacementRange: replacement)
    }
}

/// Owns one InputMethodKit input session: settings, engine-backed composition,
/// and the client currently receiving text.
@MainActor
final class InputMethodSessionController {
    private let settingsReader: InputMethodSettingsReader
    private let sessionSettingsID: ObjectIdentifier
    private(set) var client: InputMethodTextClient?
    private var session: InputMethodSession
    private var settings: EasyKeySettings

    init(settingsReader: InputMethodSettingsReader) {
        self.settingsReader = settingsReader
        let settings = InputMethodSession.effectiveSettings(settingsReader.settings)
        self.settings = settings
        session = InputMethodSession(settings: settings)
        sessionSettingsID = ObjectIdentifier(settingsReader)
    }

    var isComposing: Bool {
        session.isComposing
    }

    func activate(client: InputMethodTextClient?) {
        self.client = client
        session.reset()
        let latest = InputMethodSession.effectiveSettings(settingsReader.settings)
        // Only a document that was actually read may say "the host switched
        // back to Accessibility". A read failure leaves `settings` at its
        // `.defaults` fallback, and treating that as a real preference made the
        // IME type nothing at all — the exact symptom of a stale install.
        if settingsReader.hasLoadedSnapshot, latest.system.inputBackend != .nativeIME {
            // The host switched back to Accessibility while this controller
            // was inactive; stop producing text rather than silently typing
            // through two backends.
            settings = latest
            session = InputMethodSession(settings: latest)
            self.client = nil
            return
        }
        if latest != settings {
            settings = latest
            _ = session.update(settings: latest)
        }
    }

    func deactivate() {
        commit()
        client = nil
    }

    /// Handles one event. Returns true when the key was consumed.
    func handle(_ event: KeyEvent) -> Bool {
        guard let client else { return false }
        if isIgnored(client.bundleIdentifier) {
            commit()
            return false
        }
        // Settings change mid-composition: commit with the old configuration
        // first, then adopt the new one.
        let latest = InputMethodSession.effectiveSettings(settingsReader.settings)
        if latest != settings {
            let update = session.update(settings: latest)
            settings = latest
            emit(update, to: client)
            if update.committedText != nil {
                return false
            }
        }
        let result = session.process(event)
        emit(result, to: client)
        return result.handled
    }

    func commit() {
        guard let client else {
            session.reset()
            return
        }
        emit(session.commit(), to: client)
    }

    private func emit(_ result: InputMethodResult, to client: InputMethodTextClient) {
        if let committed = result.committedText {
            client.insertText(committed)
        }
        client.hideCompositionUnderline = settings.system.hideIMECompositionUnderline
        if let marked = result.markedText {
            client.setMarkedText(marked)
        }
    }

    private func isIgnored(_ bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return false }
        return settings.compatibility.ignoredApplicationBundleIdentifiers.contains(bundleIdentifier)
    }
}
