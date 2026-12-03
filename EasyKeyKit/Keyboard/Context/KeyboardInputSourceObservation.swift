import Carbon.HIToolbox
import Foundation

/// Observes macOS keyboard input-source changes. One observation is enough for
/// the whole app; the handler runs on the main actor.
@MainActor
public enum KeyboardInputSourceObservation {
    private static var token: NSObjectProtocol?

    public static func start(handler: @escaping @MainActor () -> Void) {
        stop()
        token = DistributedNotificationCenter.default.addObserver(
            forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                handler()
            }
        }
    }

    public static func stop() {
        if let token {
            DistributedNotificationCenter.default.removeObserver(token)
        }
        token = nil
    }
}
