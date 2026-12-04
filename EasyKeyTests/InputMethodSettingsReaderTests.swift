import EasyEngineCore
import XCTest

@MainActor
final class InputMethodSettingsReaderTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("InputMethodSettingsReaderTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private var settingsURL: URL {
        directory.appendingPathComponent("settings.json")
    }

    private func write(_ settings: EasyKeySettings) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(settings).write(to: settingsURL, options: .atomic)
    }

    func testInitialSnapshotReadsExistingFile() throws {
        var settings = EasyKeySettings.defaults
        settings.input.encoding = .tcvn3
        try write(settings)
        let reader = InputMethodSettingsReader(fileURL: settingsURL)
        XCTAssertEqual(reader.settings.input.encoding, .tcvn3)
    }

    func testAtomicReplacementPublishesChange() async throws {
        var settings = EasyKeySettings.defaults
        try write(settings)
        let reader = InputMethodSettingsReader(fileURL: settingsURL)
        reader.start()
        defer { reader.stop() }

        settings.input.encoding = .vniWindows
        try write(settings)
        // The directory watcher fires on the next run-loop turn.
        let deadline = Date().addingTimeInterval(2)
        while reader.settings.input.encoding != .vniWindows, Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertEqual(reader.settings.input.encoding, .vniWindows)
    }

    func testMalformedReplacementRetainsLastValidSnapshot() throws {
        var settings = EasyKeySettings.defaults
        settings.input.encoding = .cp1258
        try write(settings)
        let reader = InputMethodSettingsReader(fileURL: settingsURL)
        try Data("not json".utf8).write(to: settingsURL, options: .atomic)
        reader.reload()
        XCTAssertEqual(reader.settings.input.encoding, .cp1258)
    }

    func testSchema12DocumentLoadsWithMigratedShortcutDefaults() throws {
        var legacy = EasyKeySettings.defaults
        legacy.schemaVersion = 12
        legacy.translation.shortcut = Shortcut(keyCode: 8, modifiers: [.option])
        legacy.clipboard.shortcut = Shortcut(keyCode: 9, modifiers: [.option])
        try write(legacy)

        let reader = InputMethodSettingsReader(fileURL: settingsURL)

        XCTAssertEqual(reader.settings.translation.shortcut, Shortcut(keyCode: 9, modifiers: [.option, .shift]))
        XCTAssertEqual(reader.settings.clipboard.shortcut, Shortcut(keyCode: 8, modifiers: [.option, .shift]))
    }

    func testFutureSchemaRetainsLastValidSnapshot() throws {
        var settings = EasyKeySettings.defaults
        settings.input.encoding = .tcvn3
        try write(settings)
        let reader = InputMethodSettingsReader(fileURL: settingsURL)

        var future = EasyKeySettings.defaults
        future.schemaVersion = EasyKeySettings.currentSchemaVersion + 1
        future.input.encoding = .vniWindows
        try write(future)
        reader.reload()
        XCTAssertEqual(reader.settings.input.encoding, .tcvn3)
    }

    func testMissingFileUsesDefaultsThenKeepsSnapshot() throws {
        let reader = InputMethodSettingsReader(fileURL: settingsURL)
        XCTAssertEqual(reader.settings, .defaults)
        XCTAssertFalse(reader.hasLoadedSnapshot, "the .defaults fallback is not a real document")

        var settings = EasyKeySettings.defaults
        settings.input.encoding = .cp1258
        try write(settings)
        reader.reload()
        XCTAssertTrue(reader.hasLoadedSnapshot)
        try FileManager.default.removeItem(at: settingsURL)
        reader.reload()
        XCTAssertEqual(reader.settings.input.encoding, .cp1258)
        XCTAssertTrue(reader.hasLoadedSnapshot, "a retained snapshot still counts as loaded")
    }

    func testMalformedDocumentNeverReportsALoadedSnapshot() throws {
        try Data("not json".utf8).write(to: settingsURL, options: .atomic)
        let reader = InputMethodSettingsReader(fileURL: settingsURL)
        XCTAssertFalse(reader.hasLoadedSnapshot)
        XCTAssertEqual(reader.settings, .defaults)
    }

    func testStopPreventsFurtherDelivery() async throws {
        var settings = EasyKeySettings.defaults
        try write(settings)
        let reader = InputMethodSettingsReader(fileURL: settingsURL)
        var deliveries = 0
        reader.onChange = { _ in deliveries += 1 }
        reader.start()
        reader.stop()

        settings.input.encoding = .vniWindows
        try write(settings)
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(deliveries, 0)
        XCTAssertEqual(reader.settings.input.encoding, .unicode)
    }

    func testBackendPreferenceRoundTrips() throws {
        var settings = EasyKeySettings.defaults
        settings.system.inputBackend = .nativeIME
        try write(settings)
        let reader = InputMethodSettingsReader(fileURL: settingsURL)
        XCTAssertEqual(reader.settings.system.inputBackend, .nativeIME)
    }
}
