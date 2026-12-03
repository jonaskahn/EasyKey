import Foundation

/// Applies per-version schema migrations to persisted settings. Each step owns
/// exactly one version bump; sections it does not touch pass through unchanged.
enum SettingsMigration {
    /// Translation used Option+V and clipboard history Option+C before 13.
    /// Only untouched defaults are rewritten: a customized shortcut keeps its
    /// key/modifiers, and a schema-13 user may deliberately pick an old combo.
    private static let legacyTranslationShortcut = Shortcut(keyCode: 8, modifiers: [.option])
    private static let legacyClipboardShortcut = Shortcut(keyCode: 9, modifiers: [.option])
    private static let currentTranslationShortcut = Shortcut(keyCode: 9, modifiers: [.option, .shift])
    private static let currentClipboardShortcut = Shortcut(keyCode: 8, modifiers: [.option, .shift])

    static func migrate(_ data: Data) -> Data {
        guard let json = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any],
              var schemaVersion = json["schemaVersion"] as? Int
        else {
            return data
        }

        var currentDict = json
        while schemaVersion < EasyKeySettings.currentSchemaVersion {
            currentDict = migrateStep(currentDict, from: schemaVersion, to: schemaVersion + 1)
            schemaVersion += 1
            currentDict["schemaVersion"] = schemaVersion
        }

        return (try? JSONSerialization.data(withJSONObject: currentDict, options: [.prettyPrinted, .sortedKeys])) ?? data
    }

    private static func migrateStep(_ dict: [String: Any], from _: Int, to: Int) -> [String: Any] {
        guard to == 13 else { return dict }
        return migrateShortcutDefaults(dict)
    }

    /// Version 13 moved translation to Option+Shift+V and clipboard history to
    /// Option+Shift+C so both stay clear of the plain Option letters.
    private static func migrateShortcutDefaults(_ dict: [String: Any]) -> [String: Any] {
        var dict = dict
        dict["translation"] = rewriteShortcut(
            in: dict["translation"],
            from: legacyTranslationShortcut,
            to: currentTranslationShortcut
        )
        dict["clipboard"] = rewriteShortcut(
            in: dict["clipboard"],
            from: legacyClipboardShortcut,
            to: currentClipboardShortcut
        )
        return dict
    }

    /// Rewrites `shortcut` inside a root section only when it decodes to the
    /// exact legacy default. Missing sections and missing/malformed shortcuts
    /// are returned unchanged so normal decoding defaults still apply.
    private static func rewriteShortcut(in section: Any?, from legacy: Shortcut, to replacement: Shortcut) -> Any? {
        guard let section = section as? [String: Any],
              let shortcutValue = section["shortcut"],
              let legacyData = try? JSONSerialization.data(withJSONObject: shortcutValue),
              let existing = try? JSONDecoder().decode(Shortcut.self, from: legacyData),
              existing == legacy,
              let replacementData = try? JSONEncoder().encode(replacement),
              let replacementValue = try? JSONSerialization.jsonObject(with: replacementData)
        else {
            return section
        }
        var updated = section
        updated["shortcut"] = replacementValue
        return updated
    }
}
