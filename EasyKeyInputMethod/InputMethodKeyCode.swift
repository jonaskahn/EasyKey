import AppKit
import Carbon.HIToolbox
import Foundation

/// Named virtual key codes used by the input-method adapter. Mirrors Carbon's
/// `kVK_*` constants rather than a second magic-number list.
enum InputMethodKeyCode {
    static let returnOrEnter = UInt16(kVK_Return)
    static let tab = UInt16(kVK_Tab)
    static let space = UInt16(kVK_Space)
    static let escape = UInt16(kVK_Escape)

    static let backspace = UInt16(kVK_Delete)
    static let forwardDelete = UInt16(kVK_ForwardDelete)

    static let leftArrow = UInt16(kVK_LeftArrow)
    static let rightArrow = UInt16(kVK_RightArrow)
    static let downArrow = UInt16(kVK_DownArrow)
    static let upArrow = UInt16(kVK_UpArrow)
}
