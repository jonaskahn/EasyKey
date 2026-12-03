import Carbon.HIToolbox
import EasyEngineCore
import Foundation

/// Public read-only view of the selected keyboard input source, for app-layer
/// features that must not touch the event-tap pipeline.
public enum EasyKeyInputSourceStatus {
    /// True when EasyKey's InputMethodKit source is the active keyboard source.
    public static func isEasyKeySelected() -> Bool {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyInputSourceID)
        else {
            return false
        }
        let identifier = Unmanaged<CFString>.fromOpaque(property).takeUnretainedValue() as String
        return identifier == AppIdentifiers.inputMethod
    }

    /// Looks up a source by `TISInputSourceID`; installed sources are included
    /// so a freshly copied bundle is found before it is enabled.
    public static func inputSource(withID identifier: String) -> TISInputSource? {
        let filter = [kTISPropertyInputSourceID: identifier] as CFDictionary
        guard let list = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource],
              let source = list.first
        else {
            return nil
        }
        return source
    }

    public static func identifier(of source: TISInputSource) -> String? {
        guard let property = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else {
            return nil
        }
        return Unmanaged<CFString>.fromOpaque(property).takeUnretainedValue() as String
    }

    public static func isSelected(_ source: TISInputSource) -> Bool {
        guard let property = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsSelected) else {
            return false
        }
        return Unmanaged<CFBoolean>.fromOpaque(property).takeUnretainedValue() == kCFBooleanTrue
    }

    public static func isEnabled(_ source: TISInputSource) -> Bool {
        guard let property = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsEnabled) else {
            return false
        }
        return Unmanaged<CFBoolean>.fromOpaque(property).takeUnretainedValue() == kCFBooleanTrue
    }

    public static func enable(_ source: TISInputSource) -> OSStatus {
        TISEnableInputSource(source)
    }

    public static func select(_ source: TISInputSource) -> OSStatus {
        TISSelectInputSource(source)
    }

    /// Selects the most recently used ASCII-capable keyboard source that is
    /// not EasyKey's input method.
    @discardableResult
    public static func selectASCIIFallback() -> Bool {
        if let current = TISCopyCurrentASCIICapableKeyboardInputSource()?.takeRetainedValue(),
           identifier(of: current) != AppIdentifiers.inputMethod {
            return TISSelectInputSource(current) == noErr
        }
        let filter = [
            kTISPropertyInputSourceType: kTISTypeKeyboardLayout,
            kTISPropertyInputSourceIsEnabled: true,
        ] as CFDictionary
        guard let list = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource] else {
            return false
        }
        return list.contains { identifier(of: $0) != AppIdentifiers.inputMethod && TISSelectInputSource($0) == noErr }
    }

    /// True when the native source is installed but a different source is
    /// selected, which means native mode cannot type yet.
    public static func isInstalledButUnselected() -> Bool {
        let filter = [kTISPropertyInputSourceID: AppIdentifiers.inputMethod] as CFDictionary
        guard let list = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource],
              let source = list.first,
              let selected = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsSelected)
        else {
            return false
        }
        return Unmanaged<CFBoolean>.fromOpaque(selected).takeUnretainedValue() != kCFBooleanTrue
    }
}
