import AppKit
import EasyEngineCore

/// Translates AppKit key events into engine key events for the native input
/// method. Unlike the event-tap adapter this never inspects surrounding text,
/// Accessibility focus, or the pasteboard.
enum InputMethodEventAdapter {
    static func keyEvent(for event: NSEvent) -> KeyEvent {
        let modifiers = event.modifierFlags
        let kind = keyKind(for: event)
        return KeyEvent(
            kind: kind,
            shift: modifiers.contains(.shift),
            capsLock: modifiers.contains(.capsLock),
            control: modifiers.contains(.control),
            option: modifiers.contains(.option),
            command: modifiers.contains(.command)
        )
    }

    /// The event is worth handing to the engine only when it carries a single
    /// character or is a supported control key. Multi-scalar input (emoji,
    /// composed input, dead keys) commits and passes through untouched.
    static func isSingleCharacterEvent(_ event: NSEvent) -> Bool {
        guard let characters = event.characters,
              characters.count == 1,
              !matchesSpecialKey(event)
        else { return false }
        return true
    }

    private static func keyKind(for event: NSEvent) -> KeyEvent.Kind {
        switch event.keyCode {
        case InputMethodKeyCode.backspace: return .backspace
        case InputMethodKeyCode.forwardDelete: return .forwardDelete
        case InputMethodKeyCode.leftArrow: return .leftArrow
        case InputMethodKeyCode.rightArrow: return .rightArrow
        case InputMethodKeyCode.upArrow: return .upArrow
        case InputMethodKeyCode.downArrow: return .downArrow
        case InputMethodKeyCode.returnOrEnter: return .return
        case InputMethodKeyCode.tab: return .tab
        case InputMethodKeyCode.escape: return .escape
        case InputMethodKeyCode.space: return .space
        default:
            guard isSingleCharacterEvent(event), let character = event.characters?.first else {
                return .other
            }
            return .character(character)
        }
    }

    private static func matchesSpecialKey(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case InputMethodKeyCode.backspace, InputMethodKeyCode.forwardDelete,
             InputMethodKeyCode.leftArrow, InputMethodKeyCode.rightArrow,
             InputMethodKeyCode.upArrow, InputMethodKeyCode.downArrow,
             InputMethodKeyCode.returnOrEnter, InputMethodKeyCode.tab,
             InputMethodKeyCode.escape:
            true
        default:
            false
        }
    }
}
