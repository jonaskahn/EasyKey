import Foundation

/// Which keyboard pipeline EasyKey uses to type Vietnamese.
///
/// `accessibility` is the legacy event-tap backend and requires Accessibility
/// permission. `nativeIME` delegates typing to the shipped InputMethodKit
/// source and never installs an event tap or synthesizes keystrokes.
public enum InputBackend: String, Codable, CaseIterable, Sendable {
    case accessibility
    case nativeIME
}
