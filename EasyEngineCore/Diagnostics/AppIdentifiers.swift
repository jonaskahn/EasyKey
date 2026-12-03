import Foundation

/// Centralized bundle and target identifiers used across the application.
public enum AppIdentifiers {
    public static let main = "one.ifelse.easykey"
    public static var loginHelper: String {
        main + ".LoginHelper"
    }

    /// Standalone InputMethodKit bundle shipped inside the app and installed per
    /// user into `~/Library/Input Methods/`.
    public static let inputMethod = "one.ifelse.inputmethod.EasyKey"
    public static let inputMethodConnection = "EasyKeyInputMethod_Connection"
}
