@testable import EasyEngineCore
import XCTest

final class SettingsRepositoryMigrationTests: XCTestCase {
    func testSettingsMigration_BumpsSchemaVersion() throws {
        let json: [String: Any] = ["schemaVersion": 1]
        let data = try JSONSerialization.data(withJSONObject: json)

        let migratedData = SettingsMigration.migrate(data)
        let migratedJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: migratedData) as? [String: Any])

        XCTAssertEqual(migratedJSON["schemaVersion"] as? Int, EasyKeySettings.currentSchemaVersion)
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
}
