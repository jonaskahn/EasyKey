import EasyEngineCore
@testable import EasyKey
import XCTest

@MainActor
final class ClipboardActionCoordinatorTests: XCTestCase {
    func testPasteImmediatelyWritesReactivatesAndSynthesizes() {
        var events: [String] = []
        let coordinator = makeCoordinator(
            write: { _ in events.append("write") },
            close: { events.append("close") },
            reactivate: { events.append("reactivate"); return true },
            synthesize: { events.append("paste"); return true }
        )
        coordinator.perform(entry(), action: .pasteImmediately)
        XCTAssertEqual(events, ["write", "close", "reactivate", "paste"])
        XCTAssertNil(coordinator.lastError)
    }

    func testCopyOnlyNeverSynthesizesPaste() {
        var pasted = false
        let coordinator = makeCoordinator(
            write: { _ in },
            close: {},
            reactivate: { true },
            synthesize: { pasted = true; return true }
        )
        coordinator.perform(entry(), action: .copyOnly)
        XCTAssertFalse(pasted)
    }

    func testExplicitCopyOnlyOverridesEvenWhenDefaultIsPaste() {
        var pasted = false
        let coordinator = makeCoordinator(write: { _ in }, close: {}, reactivate: { true }, synthesize: { pasted = true; return true })
        coordinator.copyOnly(entry())
        XCTAssertFalse(pasted)
    }

    func testUnavailableRepresentationReportsErrorAndDoesNotClose() {
        var closed = false
        let coordinator = makeCoordinator(
            write: { _ in throw PasteboardWriteError.unavailableRepresentation },
            close: { closed = true },
            reactivate: { true },
            synthesize: { true }
        )
        coordinator.perform(entry(), action: .pasteImmediately)
        XCTAssertEqual(coordinator.lastError, .unavailable)
        XCTAssertFalse(closed)
    }

    func testTerminatedTargetReportsErrorWithoutPaste() {
        var pasted = false
        let coordinator = makeCoordinator(
            write: { _ in },
            close: {},
            reactivate: { false },
            synthesize: { pasted = true; return true }
        )
        coordinator.perform(entry(), action: .pasteImmediately)
        XCTAssertEqual(coordinator.lastError, .targetTerminated)
        XCTAssertFalse(pasted)
    }

    func testAccessibilityDeniedReportsError() {
        let coordinator = makeCoordinator(write: { _ in }, close: {}, reactivate: { true }, synthesize: { false })
        coordinator.perform(entry(), action: .pasteImmediately)
        XCTAssertEqual(coordinator.lastError, .accessibilityDenied)
    }

    func testDelayedPasteRejectsChangedFocus() async throws {
        var pasted = false
        let coordinator = ClipboardActionCoordinator(
            writeEntry: { _ in },
            closePanel: {},
            reactivatePrevious: { true },
            synthesizePaste: { pasted = true; return true },
            isTargetFocused: { false },
            pasteDelay: .milliseconds(10)
        )

        coordinator.perform(entry(), action: .pasteImmediately)
        try await Task.sleep(for: .milliseconds(30))

        XCTAssertFalse(pasted)
        XCTAssertEqual(coordinator.lastError, .focusChanged)
    }

    func testNewActionCancelsDelayedPaste() async throws {
        var pasted = false
        let coordinator = ClipboardActionCoordinator(
            writeEntry: { _ in },
            closePanel: {},
            reactivatePrevious: { true },
            synthesizePaste: { pasted = true; return true },
            pasteDelay: .milliseconds(20)
        )

        coordinator.perform(entry(), action: .pasteImmediately)
        coordinator.perform(entry(), action: .copyOnly)
        try await Task.sleep(for: .milliseconds(40))

        XCTAssertFalse(pasted)
    }

    private func makeCoordinator(
        write: @escaping (ClipboardEntry) throws -> Void,
        close: @escaping () -> Void,
        reactivate: @escaping () -> Bool,
        synthesize: @escaping () -> Bool,
        pasteAvailable: @escaping () -> Bool = { true },
        delay: Duration = .zero
    ) -> ClipboardActionCoordinator {
        ClipboardActionCoordinator(
            writeEntry: write,
            closePanel: close,
            reactivatePrevious: reactivate,
            synthesizePaste: synthesize,
            pasteDelay: delay,
            isPasteAvailable: pasteAvailable
        )
    }

    func testPasteImmediatelyFallsBackToCopyOnlyWhenPasteUnavailable() {
        var events: [String] = []
        let coordinator = makeCoordinator(
            write: { _ in events.append("write") },
            close: { events.append("close") },
            reactivate: { events.append("reactivate"); return true },
            synthesize: { events.append("paste"); return true },
            pasteAvailable: { false }
        )
        coordinator.setPasteAvailable(false)
        coordinator.perform(entry(), action: .pasteImmediately)
        XCTAssertEqual(events, ["write", "close"], "native mode must copy, never reactivate or paste")
        XCTAssertNil(coordinator.lastError)
    }

    func testBackendSwitchDuringPasteDelayCancelsSynthesis() async {
        var pasted = false
        let coordinator = makeCoordinator(
            write: { _ in },
            close: {},
            reactivate: { true },
            synthesize: { pasted = true; return true },
            delay: .milliseconds(30)
        )
        coordinator.perform(entry(), action: .pasteImmediately)
        coordinator.setPasteAvailable(false)
        try? await Task.sleep(nanoseconds: 120_000_000)
        XCTAssertFalse(pasted, "a backend switch mid-delay must suppress Command-V")
        // The switch cancels the queued paste outright, so no error is surfaced.
        XCTAssertNil(coordinator.lastError)
    }

    func testReapplyingOptionsCannotReEnablePasteWhileNative() {
        var pasted = false
        let coordinator = makeCoordinator(
            write: { _ in },
            close: {},
            reactivate: { true },
            synthesize: { pasted = true; return true },
            pasteAvailable: { false }
        )
        coordinator.setPasteAvailable(false)
        coordinator.perform(entry(), action: .pasteImmediately)
        coordinator.copyOnly(entry())
        XCTAssertFalse(pasted)
    }

    func testNativeModeSelectingEntryCopiesWithoutSynthesizingPaste() {
        var written: [String] = []
        var pasted = false
        let coordinator = makeCoordinator(
            write: { entry in written.append(entry.items.first?.preview.primaryText ?? "") },
            close: {},
            reactivate: { true },
            synthesize: { pasted = true; return true }
        )
        coordinator.setPasteAvailable(false)

        // The saved preference is still pasteImmediately; the model passes the
        // effective copyOnly action while Accessibility is unavailable.
        coordinator.perform(entry(), action: .copyOnly)

        XCTAssertEqual(written, ["hi"])
        XCTAssertFalse(pasted, "native mode must not synthesize Command-V")
        XCTAssertNil(coordinator.lastError)
    }

    func testSavedPastePreferenceReturnsWhenAccessibilityReturns() {
        var pasted = false
        let coordinator = makeCoordinator(
            write: { _ in },
            close: {},
            reactivate: { true },
            synthesize: { pasted = true; return true }
        )
        coordinator.setPasteAvailable(false)
        coordinator.perform(entry(), action: .copyOnly)
        XCTAssertFalse(pasted)

        coordinator.setPasteAvailable(true)
        coordinator.perform(entry(), action: .pasteImmediately)

        XCTAssertTrue(pasted)
    }

    private func entry() -> ClipboardEntry {
        let item = ClipboardItem(
            kind: .text,
            preview: ClipboardItemPreview(primaryText: "hi"),
            representations: [.string(typeIdentifier: "public.utf8-plain-text", value: "hi")]
        )
        return ClipboardEntry(fingerprint: "f", capturedAt: Date(), items: [item])
    }
}
