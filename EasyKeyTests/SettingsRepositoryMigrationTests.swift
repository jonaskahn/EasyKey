@testable import EasyEngineCore
import XCTest

final class SettingsRepositoryMigrationTests: XCTestCase {
    func testUnderlinePreferenceDefaultsAndRoundTrips() throws {
        let old = try JSONDecoder().decode(SystemOptions.self, from: Data("{}".utf8))
        XCTAssertFalse(old.hideIMECompositionUnderline)
        var updated = old
        updated.hideIMECompositionUnderline = true
        XCTAssertEqual(try JSONDecoder().decode(SystemOptions.self, from: JSONEncoder().encode(updated)), updated)
    }

    func testSettingsMigration_BumpsSchemaVersion() throws {
        let json: [String: Any] = ["schemaVersion": 1]
        let data = try JSONSerialization.data(withJSONObject: json)

        let migratedData = SettingsMigration.migrate(data)
        let migratedJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: migratedData) as? [String: Any])

        XCTAssertEqual(migratedJSON["schemaVersion"] as? Int, EasyKeySettings.currentSchemaVersion)
    }

    func testSchema11DocumentWithoutBackendDecodesToAccessibility() throws {
        var settings = EasyKeySettings.defaults
        settings.schemaVersion = 11
        settings.typing.quickTelexConsonants = true
        var json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any]
        )
        var system = try XCTUnwrap(json["system"] as? [String: Any])
        system.removeValue(forKey: "inputBackend")
        json["system"] = system
        let data = try JSONSerialization.data(withJSONObject: json)

        let decoded = try XCTUnwrap(SettingsRepository.decode(data))
        XCTAssertEqual(decoded.system.inputBackend, .accessibility)
        XCTAssertTrue(decoded.typing.quickTelexConsonants, "unrelated preferences survive migration")
    }

    func testNativeBackendRoundTripsThroughRepository() throws {
        var settings = EasyKeySettings.defaults
        settings.system.inputBackend = .nativeIME
        let data = try JSONEncoder().encode(settings)
        let decoded = try XCTUnwrap(SettingsRepository.decode(data))
        XCTAssertEqual(decoded.system.inputBackend, .nativeIME)
    }

    func testFutureSchemaIsRejected() throws {
        var settings = EasyKeySettings.defaults
        settings.schemaVersion = EasyKeySettings.currentSchemaVersion + 1
        let data = try JSONEncoder().encode(settings)
        XCTAssertNil(SettingsRepository.decode(data))
    }

    // MARK: - 12 → 13 default-shortcut migration

    func testSchema12UntouchedDefaultsMigrateToOptionShiftShortcuts() throws {
        let decoded = try XCTUnwrap(SettingsRepository.decode(schema12Data()))

        XCTAssertEqual(decoded.schemaVersion, 13)
        XCTAssertEqual(decoded.translation.shortcut, Shortcut(keyCode: 9, modifiers: [.option, .shift]))
        XCTAssertEqual(decoded.clipboard.shortcut, Shortcut(keyCode: 8, modifiers: [.option, .shift]))
        XCTAssertEqual(decoded.input.language, .english, "unrelated settings survive migration")
        XCTAssertTrue(decoded.typing.quickTelexConsonants, "unrelated settings survive migration")
        XCTAssertTrue(decoded.translation.isEnabled, "unrelated translation settings survive migration")
        XCTAssertTrue(decoded.clipboard.isCaptureEnabled)
        XCTAssertEqual(decoded.clipboard.maximumEntryCount, 42)
        XCTAssertEqual(decoded.translation.autoTranslateDelayMs, 1000)
    }

    func testSchema12CustomizedShortcutsArePreserved() throws {
        let customTranslation = Shortcut(keyCode: 1, modifiers: [.command, .option])
        let customClipboard = Shortcut(keyCode: 6, modifiers: [.control])
        let data = try schema12Data { json in
            self.setShortcut(customTranslation, root: "translation", in: &json)
            self.setShortcut(customClipboard, root: "clipboard", in: &json)
        }

        let decoded = try XCTUnwrap(SettingsRepository.decode(data))

        XCTAssertEqual(decoded.translation.shortcut, customTranslation)
        XCTAssertEqual(decoded.clipboard.shortcut, customClipboard)
    }

    func testSchema12DisabledAndModifierOnlyShortcutsArePreserved() throws {
        let data = try schema12Data { json in
            self.setShortcut(.none, root: "translation", in: &json)
            self.setShortcut(.modifiersOnly([.control, .shift]), root: "clipboard", in: &json)
        }

        let decoded = try XCTUnwrap(SettingsRepository.decode(data))

        XCTAssertEqual(decoded.translation.shortcut, .none)
        XCTAssertEqual(decoded.clipboard.shortcut, .modifiersOnly([.control, .shift]))
    }

    func testMissingRootSectionsDecodeWithNewDefaults() throws {
        let data = Data(#"{"schemaVersion": 12}"#.utf8)

        let decoded = try XCTUnwrap(SettingsRepository.decode(data))

        XCTAssertEqual(decoded.translation.shortcut, Shortcut(keyCode: 9, modifiers: [.option, .shift]))
        XCTAssertEqual(decoded.clipboard.shortcut, Shortcut(keyCode: 8, modifiers: [.option, .shift]))
    }

    func testMissingTranslationShortcutUsesNewDefault() throws {
        let data = try schema12Data { json in
            var translation = try XCTUnwrap(json["translation"] as? [String: Any])
            translation.removeValue(forKey: "shortcut")
            json["translation"] = translation
        }

        let decoded = try XCTUnwrap(SettingsRepository.decode(data))

        XCTAssertEqual(decoded.translation.shortcut, Shortcut(keyCode: 9, modifiers: [.option, .shift]))
    }

    func testSchema13OldDefaultsAreNotRewritten() throws {
        var settings = EasyKeySettings.defaults
        settings.translation.shortcut = Shortcut(keyCode: 8, modifiers: [.option])
        settings.clipboard.shortcut = Shortcut(keyCode: 9, modifiers: [.option])

        let decoded = try XCTUnwrap(SettingsRepository.decode(JSONEncoder().encode(settings)))

        XCTAssertEqual(decoded.translation.shortcut, Shortcut(keyCode: 8, modifiers: [.option]))
        XCTAssertEqual(decoded.clipboard.shortcut, Shortcut(keyCode: 9, modifiers: [.option]))
    }

    func testMigrationLeavesUnrelatedJSONValuesUntouched() throws {
        let data = try schema12Data { json in
            var system = try XCTUnwrap(json["system"] as? [String: Any])
            system["grayMenuIcon"] = true
            json["system"] = system
        }

        let migrated = SettingsMigration.migrate(data)
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: migrated) as? [String: Any]
        )
        let system = try XCTUnwrap(object["system"] as? [String: Any])
        let clipboard = try XCTUnwrap(object["clipboard"] as? [String: Any])

        XCTAssertEqual(system["grayMenuIcon"] as? Bool, true)
        XCTAssertEqual(clipboard["maximumEntryCount"] as? Int, 42)
    }

    /// A schema-12 document whose shortcuts are still the pre-13 defaults.
    private func schema12Data(
        _ mutate: ((inout [String: Any]) throws -> Void)? = nil
    ) throws -> Data {
        var settings = EasyKeySettings.defaults
        settings.schemaVersion = 12
        settings.translation.shortcut = Shortcut(keyCode: 8, modifiers: [.option])
        settings.translation.isEnabled = true
        settings.translation.autoTranslateDelayMs = 1000
        settings.clipboard.shortcut = Shortcut(keyCode: 9, modifiers: [.option])
        settings.clipboard.isCaptureEnabled = true
        settings.clipboard.maximumEntryCount = 42
        settings.input.language = .english
        settings.typing.quickTelexConsonants = true
        var json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any]
        )
        try mutate?(&json)
        return try JSONSerialization.data(withJSONObject: json)
    }

    private func setShortcut(_ shortcut: Shortcut, root: String, in json: inout [String: Any]) {
        guard var section = json[root] as? [String: Any],
              let encoded = try? JSONEncoder().encode(shortcut),
              let value = try? JSONSerialization.jsonObject(with: encoded)
        else { return }
        section["shortcut"] = value
        json[root] = section
    }
}
