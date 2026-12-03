import AppKit
import EasyEngineCore
import InputMethodKit

/// InputMethodKit controller. One instance per client session; all state lives
/// in `InputMethodSessionController` so the plist can name this class directly.
@MainActor
@objc(EasyKeyInputController)
final class EasyKeyInputController: IMKInputController {
    private static let sharedReader = InputMethodSettingsReader()

    private lazy var session = InputMethodSessionController(settingsReader: Self.sharedReader)

    override func activateServer(_ sender: Any!) {
        Self.sharedReader.reload()
        session.activate(client: Self.client(from: sender))
        super.activateServer(sender)
    }

    override func deactivateServer(_ sender: Any!) {
        session.deactivate()
        super.deactivateServer(sender)
    }

    override func commitComposition(_ sender: Any!) {
        session.commit()
        super.commitComposition(sender)
    }

    private static func client(from sender: Any?) -> InputMethodTextClient? {
        guard let client = sender as? IMKTextInput else { return nil }
        return IMKTextClientAdapter(client: client)
    }

    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        guard let event else { return false }
        if session.client == nil {
            session.activate(client: Self.client(from: sender))
        }
        return session.handle(InputMethodEventAdapter.keyEvent(for: event))
    }
}
