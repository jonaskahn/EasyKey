import Carbon.HIToolbox
import EasyEngineCore
import Foundation

/// Reads and selects keyboard input sources. Shared by the legacy backend
/// (to detect that EasyKey's native source took over) and the app-layer
/// input-method manager.
enum KeyboardInputSourceInspector {
    static func isCurrentInputSourceForeign() -> Bool {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let languages = TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages)
        else {
            return false
        }
        let languageCodes = Unmanaged<CFArray>.fromOpaque(languages).takeUnretainedValue() as NSArray
        guard let languageCodes = languageCodes as? [String] else { return false }
        return !languageCodes.contains { $0.lowercased().hasPrefix("en") }
    }

    /// The current source's `TISInputSourceID`, when macOS can report one.
    static func currentInputSourceID() -> String? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return nil }
        return inputSourceID(of: source)
    }

    /// True when EasyKey's InputMethodKit source is the active keyboard input
    /// source, regardless of the saved backend preference.
    static func isCurrentInputSourceEasyKey() -> Bool {
        currentInputSourceID() == AppIdentifiers.inputMethod
    }

    static func inputSourceID(of source: TISInputSource) -> String? {
        guard let property = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else {
            return nil
        }
        return Unmanaged<CFString>.fromOpaque(property).takeUnretainedValue() as String
    }

    /// Looks up an enabled or installed source by its `TISInputSourceID`.
    static func inputSource(withID identifier: String, includeAllInstalled: Bool = true) -> TISInputSource? {
        let filter = [kTISPropertyInputSourceID: identifier] as CFDictionary
        guard let list = TISCreateInputSourceList(filter, includeAllInstalled)?.takeRetainedValue() as? [TISInputSource] else {
            return nil
        }
        return list.first
    }

    static func isInputSourceSelected(_ identifier: String) -> Bool {
        guard let source = inputSource(withID: identifier),
              let property = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsSelected)
        else {
            return false
        }
        return Unmanaged<CFBoolean>.fromOpaque(property).takeUnretainedValue() == kCFBooleanTrue
    }

    static func isInputSourceEnabled(_ identifier: String) -> Bool {
        guard let source = inputSource(withID: identifier),
              let property = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsEnabled)
        else {
            return false
        }
        return Unmanaged<CFBoolean>.fromOpaque(property).takeUnretainedValue() == kCFBooleanTrue
    }

    /// Fallback source for leaving native mode: the most recently used
    /// ASCII-capable keyboard input source, unless it is EasyKey itself.
    static func asciiCapableFallback() -> TISInputSource? {
        if let current = TISCopyCurrentASCIICapableKeyboardInputSource()?.takeRetainedValue(),
           inputSourceID(of: current) != AppIdentifiers.inputMethod {
            return current
        }
        let filter = [
            kTISPropertyInputSourceType: kTISTypeKeyboardLayout,
            kTISPropertyInputSourceIsEnabled: true,
        ] as CFDictionary
        guard let list = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource] else {
            return nil
        }
        return list.first { inputSourceID(of: $0) != AppIdentifiers.inputMethod }
    }
}
