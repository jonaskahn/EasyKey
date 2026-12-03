import EasyEngineCore
import XCTest

/// Drives `InputMethodSession` through a keystroke stream and records the exact
/// mark/commit mutations a client would receive.
@MainActor
final class InputMethodSessionTests: XCTestCase {
    private struct Recorded: Equatable {
        var handled: Bool
        var marked: String?
        var committed: String?
    }

    private struct Harness {
        var session: InputMethodSession
        var log: [Recorded] = []
        var text = ""

        init(settings: EasyKeySettings = Self.telex()) {
            session = InputMethodSession(settings: settings)
        }

        static func telex(
            method: InputMethod = .telex,
            language: InputLanguage = .vietnamese,
            encoding: EncodingTable = .unicode
        ) -> EasyKeySettings {
            var settings = EasyKeySettings.defaults
            settings.input.inputMethod = method
            settings.input.language = language
            settings.input.encoding = encoding
            return settings
        }

        mutating func apply(_ result: InputMethodResult) -> Bool {
            log.append(Recorded(handled: result.handled, marked: result.markedText, committed: result.committedText))
            // Mirrors a client: a commit replaces the mark, then any new mark
            // is placed at the caret.
            if let committed = result.committedText {
                text = String(text.dropLast(marked.count)) + committed
                marked = ""
            }
            if let markedText = result.markedText {
                text = String(text.dropLast(marked.count)) + markedText
                marked = markedText
            }
            return result.handled
        }

        private var marked = ""

        mutating func type(_ keys: String) -> Bool {
            var handled = true
            for character in keys {
                handled = apply(session.process(KeyEvent(kind: .character(character))))
            }
            return handled
        }

        mutating func press(_ kind: KeyEvent.Kind) -> Bool {
            apply(session.process(KeyEvent(kind: kind)))
        }

        /// Models the client inserting the physical key after a pass-through.
        mutating func press(_ kind: KeyEvent.Kind, passingThrough literal: String) -> Bool {
            let handled = apply(session.process(KeyEvent(kind: kind)))
            if !handled {
                text += literal
            }
            return handled
        }

        mutating func commit() -> Bool {
            apply(session.commit())
        }
    }

    func testTelexCompositionAndSpaceCommitExactlyOnce() {
        var harness = Harness()
        harness.type("vieejt")
        XCTAssertEqual(harness.log.last?.marked, "việt")
        XCTAssertTrue(harness.press(.space))
        XCTAssertEqual(harness.log.last?.committed, "việt ")
        XCTAssertEqual(harness.text, "việt ")
        // The client's mark was replaced by the commit, never re-marked.
        XCTAssertNil(harness.log.last?.marked)
    }

    func testSimpleTelexAndVNIProduceExpectedSpelling() {
        var simple = Harness(settings: Harness.telex(method: .simpleTelex))
        simple.type("tieengs")
        simple.press(.space)
        XCTAssertEqual(simple.text, "tiếng ")

        var vni = Harness(settings: Harness.telex(method: .vni))
        vni.type("a1")
        XCTAssertEqual(vni.log.last?.marked, "á")
        vni.press(.space)
        XCTAssertEqual(vni.text, "á ")
    }

    func testInvalidVNIToneSuppressesKeyWithoutEditing() {
        var harness = Harness(settings: Harness.telex(method: .vni))
        harness.type("ac")
        let before = harness.log.count
        XCTAssertTrue(harness.type("2"))
        XCTAssertEqual(harness.log.count, before + 1)
        XCTAssertTrue(harness.log.last?.handled == true)
        XCTAssertNil(harness.log.last?.marked, "no-op edits keep the existing mark")
        harness.press(.space)
        XCTAssertEqual(harness.text, "ac ")
    }

    func testRestoreInvalidWordProducesCorrectedSpelling() {
        var harness = Harness()
        harness.type("resstore")
        harness.press(.space)
        XCTAssertEqual(harness.text, "restore ")
    }

    func testTechnicalTokenStaysLiteralAndDelimiterPassesThrough() {
        var harness = Harness()
        harness.type("/aws")
        XCTAssertEqual(harness.log.last?.marked, "/aws")
        // End of a literal token: commit the accumulated text, let "/" through
        // once, and never duplicate it.
        XCTAssertFalse(harness.press(.space, passingThrough: " "))
        XCTAssertEqual(harness.text, "/aws ")
        XCTAssertEqual(harness.log.last?.committed, "/aws", "the literal token commits exactly once")
    }

    func testBackspaceToEmptyThenBackspacePassesThrough() {
        var harness = Harness()
        harness.type("a")
        XCTAssertTrue(harness.press(.backspace))
        XCTAssertEqual(harness.log.last?.marked, "")
        XCTAssertFalse(harness.press(.backspace))
    }

    func testReturnCommitsWordAndPassesWithoutNewline() {
        var harness = Harness()
        harness.type("vieejt")
        XCTAssertFalse(harness.press(.return))
        XCTAssertEqual(harness.text, "việt")
        XCTAssertFalse(harness.text.contains("\n"))
    }

    func testTabCommitsWordAndPassesWithoutTab() {
        var harness = Harness()
        harness.type("vieejt")
        XCTAssertFalse(harness.press(.tab))
        XCTAssertEqual(harness.text, "việt")
        XCTAssertFalse(harness.text.contains("\t"))
    }

    func testNavigationAndModifiedKeysCommitThenPass() {
        for kind in [KeyEvent.Kind.leftArrow, .rightArrow, .escape, .forwardDelete] {
            var harness = Harness()
            harness.type("vieejt")
            XCTAssertFalse(harness.press(kind), "\(kind) must reach the client")
            XCTAssertEqual(harness.text, "việt")
        }

        var command = Harness()
        command.type("vieejt")
        let result = command.session.process(
            KeyEvent(kind: .character("c"), command: true)
        )
        XCTAssertFalse(result.handled)
        XCTAssertEqual(result.committedText, "việt")
    }

    func testUppercaseShiftIsComposed() {
        var harness = Harness()
        harness.apply(harness.session.process(KeyEvent(kind: .character("V"), shift: true)))
        harness.type("ieejt")
        harness.press(.space)
        XCTAssertEqual(harness.text, "Việt ")
    }

    func testMultiCharacterInputIsNotTruncated() {
        var harness = Harness()
        harness.type("vieejt")
        let emoji = "👍🏽"
        let result = harness.session.process(KeyEvent(kind: .character(Character(emoji))))
        XCTAssertEqual(result.committedText, "việt")
        // A multi-scalar character is not silently narrowed to its first scalar.
        XCTAssertFalse(result.handled)
    }

    func testCombiningEncodingCommitsDecomposedText() {
        var harness = Harness(settings: Harness.telex(encoding: .unicodeCombining))
        harness.type("vieejt")
        harness.press(.space)
        XCTAssertEqual(harness.text, "vie\u{0323}\u{0302}t ", "combining output stays decomposed")
    }

    func testRepeatedCommitNeverDuplicatesText() {
        var harness = Harness()
        harness.type("vieejt")
        harness.commit()
        harness.commit()
        harness.session.reset()
        harness.commit()
        XCTAssertEqual(harness.text, "việt")
    }

    func testConfigurationChangeCommitsOldTextFirst() {
        var harness = Harness()
        harness.type("vieejt")
        var changed = EasyKeySettings.defaults
        changed.input.inputMethod = .vni
        let result = harness.session.update(settings: changed)
        XCTAssertEqual(result.committedText, "việt")
        XCTAssertEqual(harness.session.isComposing, false)
    }

    func testSavedEnglishStillComposesVietnamese() {
        for method in [InputMethod.telex, .vni] {
            var harness = Harness(settings: Harness.telex(method: method, language: .english))
            harness.type(method == .telex ? "vieejt" : "vie65t")
            harness.press(.space)
            XCTAssertEqual(harness.text, "việt ")
        }
    }

    func testLanguageChangeDoesNotCommitOrResetComposition() {
        var harness = Harness()
        harness.type("vie")
        let changed = Harness.telex(language: .english)
        let result = harness.session.update(settings: changed)
        XCTAssertNil(result.committedText)
        XCTAssertNil(result.markedText)
        XCTAssertTrue(harness.session.isComposing)
        harness.type("ejt")
        harness.press(.space)
        XCTAssertEqual(harness.text, "việt ")
    }
}
