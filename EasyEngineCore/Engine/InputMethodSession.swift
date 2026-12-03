import Foundation

/// Native input-method composition session.
///
/// The controller owns marked text; this type owns the engine and a private
/// reduction of the engine's edit stream so the exact client text can be
/// reproduced without reading `currentBuffer` (which clears at word boundaries
/// and is empty for literal technical tokens).
public struct InputMethodResult: Equatable, Sendable {
    /// Whether the key was consumed by the input method.
    public var handled: Bool
    /// Replacement marked text; `nil` means “leave the mark untouched”, an
    /// empty string clears it.
    public var markedText: String?
    /// Text to insert at the caret, replacing the mark. Emitted before
    /// `markedText` when both are present.
    public var committedText: String?

    public init(handled: Bool, markedText: String? = nil, committedText: String? = nil) {
        self.handled = handled
        self.markedText = markedText
        self.committedText = committedText
    }

    static let pass = InputMethodResult(handled: false)
    static let consumed = InputMethodResult(handled: true)
}

public struct InputMethodSession {
    private var engine: VietnameseEngine
    private var settings: EasyKeySettings
    /// Mirrors the engine's rendered text in its configured output encoding.
    /// Normalization to NFC happens only when text leaves this type.
    private var mark = ""

    public init(settings: EasyKeySettings) {
        let settings = Self.effectiveSettings(settings)
        self.settings = settings
        engine = VietnameseEngine(configuration: EngineConfiguration(settings: settings))
    }

    /// Native input sources never inherit the Accessibility backend's language.
    public static func effectiveSettings(_ settings: EasyKeySettings) -> EasyKeySettings {
        var effective = settings
        effective.input.language = .vietnamese
        return effective
    }

    public var isComposing: Bool {
        !mark.isEmpty
    }

    /// Applies one key event and describes the client mutation it requires.
    public mutating func process(_ event: KeyEvent) -> InputMethodResult {
        switch event.kind {
        case let .character(character):
            guard !event.hasModifiers, Self.isComposable(character) else { return commitAndPass() }
            return apply(engine.process(event: KeyEvent(
                kind: .character(character),
                shift: event.shift,
                capsLock: event.capsLock
            )))
        case .backspace:
            return apply(engine.process(event: event))
        case .space:
            return applyBoundary(engine.process(event: event), emitsBoundary: true)
        case .return, .tab:
            return applyBoundary(engine.process(event: event), emitsBoundary: false)
        case .leftArrow, .rightArrow, .upArrow, .downArrow, .escape, .forwardDelete, .other:
            return commitAndPass()
        }
    }

    /// Finalizes pending spelling without emitting a trailing space. Idempotent.
    public mutating func commit() -> InputMethodResult {
        guard !mark.isEmpty || !engine.state.isEmpty else { return .pass }
        let output = engine.process(event: KeyEvent(kind: .space))
        applyEdits(output.edits, droppingTrailingBoundary: " ")
        let committed = normalize(mark)
        mark = ""
        return InputMethodResult(handled: true, committedText: committed.isEmpty ? nil : committed)
    }

    /// Commits pending text with the old configuration, then adopts `settings`.
    public mutating func update(settings newSettings: EasyKeySettings) -> InputMethodResult {
        let newSettings = Self.effectiveSettings(newSettings)
        let newConfiguration = EngineConfiguration(settings: newSettings)
        guard newConfiguration != engine.configuration || newSettings.input.language != settings.input.language else {
            settings = newSettings
            return .pass
        }
        let old = commit()
        settings = newSettings
        engine.configuration = newConfiguration
        engine.reset()
        mark = ""
        return old
    }

    public mutating func reset() {
        engine.reset()
        mark = ""
    }

    /// Commits existing text, accepts the final spelling, and lets the
    /// original key through (navigation, Return/Tab, unsupported keys).
    private mutating func commitAndPass() -> InputMethodResult {
        let committed = commit().committedText
        engine.reset()
        return InputMethodResult(handled: false, committedText: committed)
    }

    /// Only a single-scalar letter, digit, ASCII, or space can enter the
    /// composition. Emoji, composed grapheme clusters, and other multi-scalar
    /// input commit the word and pass through instead of inserting a single
    /// truncated scalar.
    private static func isComposable(_ character: Character) -> Bool {
        guard character.unicodeScalars.count == 1,
              let scalar = character.unicodeScalars.first,
              scalar.isASCII || character.isLetter || character.isNumber
        else { return false }
        return true
    }

    private mutating func apply(_ output: EngineOutput) -> InputMethodResult {
        guard output.disposition == .suppress else {
            // The engine passes only when it holds no composition (for
            // example Backspace on an empty session or the end of a literal
            // token whose text is already ours to commit).
            let committed = commit().committedText
            return InputMethodResult(handled: false, committedText: committed)
        }
        let before = mark
        applyEdits(output.edits)
        if before == mark {
            // No visible edit: keep the existing mark untouched so a rejected
            // key cannot move the client's insertion point.
            return .consumed
        }
        if output.sessionEffect == .resetSession, !mark.isEmpty {
            // Defensive: a reset effect always carries the final text in its
            // edits, so the reduction is complete here.
            return InputMethodResult(handled: true, markedText: mark)
        }
        return InputMethodResult(handled: true, markedText: normalize(mark))
    }

    private mutating func applyBoundary(_ output: EngineOutput, emitsBoundary: Bool) -> InputMethodResult {
        guard output.disposition == .suppress else {
            let committed = commit().committedText
            return InputMethodResult(handled: false, committedText: committed)
        }
        let boundary = emitsBoundary ? nil : trailingBoundary(of: output)
        applyEdits(output.edits, droppingTrailingBoundary: boundary)
        let committed = normalize(mark)
        mark = ""
        return InputMethodResult(
            handled: emitsBoundary,
            committedText: committed.isEmpty ? nil : committed
        )
    }

    private func trailingBoundary(of output: EngineOutput) -> String? {
        guard output.edits.count >= 2,
              case let .insert(text) = output.edits[output.edits.count - 1],
              text == "\n" || text == "\t"
        else { return nil }
        return text
    }

    private mutating func applyEdits(_ edits: [EngineOutput.Edit], droppingTrailingBoundary boundary: String? = nil) {
        var pending = edits
        if let boundary,
           let last = pending.last,
           case let .insert(text) = last,
           text == boundary {
            pending.removeLast()
        }
        for edit in pending {
            switch edit {
            case let .insert(text):
                mark.append(text)
            case let .deleteBackward(count):
                mark = String(mark.dropLast(min(max(count, 0), mark.count)))
            case let .replaceBackward(deleteCount, insert):
                mark = String(mark.dropLast(min(max(deleteCount, 0), mark.count)))
                mark.append(insert)
            }
        }
    }

    private func normalize(_ text: String) -> String {
        engine.configuration.outputEncoding.isUnicodeTypingOutput
            ? text.precomposedStringWithCanonicalMapping
            : text
    }
}
