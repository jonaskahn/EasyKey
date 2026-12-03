import EasyEngineCore
@testable import EasyKey
import XCTest

/// Records the mutations an input controller issues, standing in for a live
/// `IMKTextInput` session.
@MainActor
private final class RecordingClient: InputMethodTextClient {
    var bundleIdentifier: String?
    private(set) var mark = ""
    private(set) var committed = ""
    private(set) var operations: [String] = []

    init(bundleIdentifier: String? = nil) {
        self.bundleIdentifier = bundleIdentifier
    }

    func setMarkedText(_ text: String) {
        mark = text
        operations.append("mark:\(text)")
    }

    func insertText(_ text: String) {
        committed += text
        mark = ""
        operations.append("insert:\(text)")
    }

    var text: String {
        committed + mark
    }
}

@MainActor
final class InputMethodControllerTests: XCTestCase {
    private func makeController(
        settings: EasyKeySettings = .defaults,
        in directory: URL
    ) async throws -> (InputMethodSessionController, InputMethodSettingsReader) {
        let url = directory.appendingPathComponent("settings.json")
        let repository = SettingsRepository(fileURL: url)
        repository.update { $0 = settings }
        await repository.saveNow()
        let reader = InputMethodSettingsReader(fileURL: url)
        reader.reload()
        return (InputMethodSessionController(settingsReader: reader), reader)
    }

    private var temporaryDirectory: URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("InputMethodControllerTests-\(UUID().uuidString)", isDirectory: true)
    }

    func testTypingProducesMarkedThenCommittedText() async throws {
        let directory = temporaryDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var settings = EasyKeySettings.defaults
        settings.input.inputMethod = .telex
        settings.system.inputBackend = .nativeIME
        let (controller, _) = try await makeController(settings: settings, in: directory)
        let client = RecordingClient()
        controller.activate(client: client)
        for character in "vieejt" {
            _ = controller.handle(KeyEvent(kind: .character(character)))
        }
        XCTAssertEqual(client.mark, "việt")
        XCTAssertTrue(controller.handle(KeyEvent(kind: .space)))
        XCTAssertEqual(client.committed, "việt ")
        XCTAssertEqual(client.mark, "")
    }

    func testUTF16SelectionAndSupplementaryTextAreNotTruncated() async throws {
        let directory = temporaryDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var settings = EasyKeySettings.defaults
        settings.input.inputMethod = .telex
        settings.system.inputBackend = .nativeIME
        let (controller, _) = try await makeController(settings: settings, in: directory)
        let client = RecordingClient()
        controller.activate(client: client)
        for character in "vieejt" {
            _ = controller.handle(KeyEvent(kind: .character(character)))
        }
        // "việt" is three UTF-16 units with a precomposed ệ; the adapter must
        // not measure it in Character counts for the client range.
        XCTAssertEqual(client.mark.utf16.count, 4)
        let emoji = "👍🏽"
        _ = controller.handle(KeyEvent(kind: .character(Character(emoji))))
        XCTAssertEqual(client.committed, "việt")
        XCTAssertEqual(client.mark, "")
    }

    func testMissingClientPassesThroughWithoutMutation() async throws {
        let directory = temporaryDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var settings = EasyKeySettings.defaults
        settings.system.inputBackend = .nativeIME
        let (controller, _) = try await makeController(settings: settings, in: directory)
        XCTAssertFalse(controller.handle(KeyEvent(kind: .character("v"))))
    }

    func testIgnoredApplicationPassesThrough() async throws {
        let directory = temporaryDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var settings = EasyKeySettings.defaults
        settings.input.inputMethod = .telex
        settings.system.inputBackend = .nativeIME
        settings.compatibility.ignoredApplicationBundleIdentifiers = ["com.example.ignored"]
        let (controller, _) = try await makeController(settings: settings, in: directory)
        let client = RecordingClient(bundleIdentifier: "com.example.ignored")
        controller.activate(client: client)
        XCTAssertFalse(controller.handle(KeyEvent(kind: .character("v"))))
        XCTAssertEqual(client.text, "")
    }

    func testTwoClientsDoNotShareComposition() async throws {
        let directory = temporaryDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var settings = EasyKeySettings.defaults
        settings.input.inputMethod = .telex
        settings.system.inputBackend = .nativeIME
        let (controller, _) = try await makeController(settings: settings, in: directory)

        let first = RecordingClient()
        controller.activate(client: first)
        for character in "vieejt" {
            _ = controller.handle(KeyEvent(kind: .character(character)))
        }
        controller.deactivate()
        let firstText = first.text

        let second = RecordingClient()
        controller.activate(client: second)
        for character in "nam" {
            _ = controller.handle(KeyEvent(kind: .character(character)))
        }
        XCTAssertEqual(first.text, firstText, "second client must not insert into the first")
        XCTAssertFalse(second.text.contains("việt"))
    }

    func testDeactivationCommitsWithoutDuplicating() async throws {
        let directory = temporaryDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var settings = EasyKeySettings.defaults
        settings.input.inputMethod = .telex
        settings.system.inputBackend = .nativeIME
        let (controller, _) = try await makeController(settings: settings, in: directory)
        let client = RecordingClient()
        controller.activate(client: client)
        for character in "vieejt" {
            _ = controller.handle(KeyEvent(kind: .character(character)))
        }
        controller.deactivate()
        controller.deactivate()
        XCTAssertEqual(client.committed, "việt")
    }

    func testAccessibilityBackendProducesNoText() async throws {
        let directory = temporaryDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let (controller, _) = try await makeController(settings: .defaults, in: directory)
        let client = RecordingClient()
        controller.activate(client: client)
        XCTAssertFalse(controller.handle(KeyEvent(kind: .character("v"))))
        XCTAssertEqual(client.text, "")
    }
}
