import AppKit
import EasyEngineCore
@testable import EasyKey
import SwiftUI
import XCTest

final class ShortcutKeyCaptureTests: XCTestCase {
    func testKeyCaptureView_AcceptsFirstResponder() {
        let view = KeyCaptureView()
        XCTAssertTrue(view.acceptsFirstResponder)
    }

    func testKeyDown_InvokesCaptureWithShortcut() {
        let view = KeyCaptureView()
        view.isRecording = true
        var captured: Shortcut?
        view.capture = { captured = $0 }

        guard let event = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.shift],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "a",
            charactersIgnoringModifiers: "a",
            isARepeat: false,
            keyCode: 0
        ) else {
            XCTFail("Could not create event")
            return
        }

        view.keyDown(with: event)
        XCTAssertEqual(captured?.keyCode, 0)
        XCTAssertTrue(captured?.modifiers.contains(.shift) ?? false)
    }

    func testKeyDown_BareKeyWithoutModifiers_IsRejected() {
        let view = KeyCaptureView()
        view.isRecording = true
        var captured: Shortcut?
        view.capture = { captured = $0 }

        guard let event = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "a",
            charactersIgnoringModifiers: "a",
            isARepeat: false,
            keyCode: 0
        ) else {
            XCTFail("Could not create event")
            return
        }

        view.keyDown(with: event)
        XCTAssertNil(captured)
    }

    func testPerformKeyEquivalent_BareKey_ReturnsFalseAndDoesNotCapture() {
        let view = KeyCaptureView()
        var captureCount = 0
        view.capture = { _ in captureCount += 1 }

        guard let event = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "b",
            charactersIgnoringModifiers: "b",
            isARepeat: false,
            keyCode: 11
        ) else {
            XCTFail("Could not create event")
            return
        }

        XCTAssertFalse(view.performKeyEquivalent(with: event))
        XCTAssertEqual(captureCount, 0)
    }

    func testKeyDown_Escape_CancelsWithoutCapturing() {
        let view = KeyCaptureView()
        view.isRecording = true
        var captured: Shortcut?
        var cancelled = false
        view.capture = { captured = $0 }
        view.cancel = { cancelled = true }

        guard let event = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "\u{1B}",
            charactersIgnoringModifiers: "\u{1B}",
            isARepeat: false,
            keyCode: 53
        ) else {
            XCTFail("Could not create event")
            return
        }

        view.keyDown(with: event)
        XCTAssertNil(captured)
        XCTAssertTrue(cancelled)
    }

    func testPerformKeyEquivalent_InvokesCaptureAndReturnsTrue() {
        let view = KeyCaptureView()
        view.isRecording = true
        var captureCount = 0
        view.capture = { _ in captureCount += 1 }

        guard let event = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.control, .command],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "x",
            charactersIgnoringModifiers: "x",
            isARepeat: false,
            keyCode: 7
        ) else {
            XCTFail("Could not create event")
            return
        }

        XCTAssertTrue(view.performKeyEquivalent(with: event))
        XCTAssertEqual(captureCount, 1)
    }

    func testKeyDown_AllModifiers_MapCorrectly() {
        let view = KeyCaptureView()
        view.isRecording = true
        var captured: Shortcut?
        view.capture = { captured = $0 }

        guard let event = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.shift, .control, .option, .command],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "z",
            charactersIgnoringModifiers: "z",
            isARepeat: false,
            keyCode: 6
        ) else {
            XCTFail("Could not create event")
            return
        }

        view.keyDown(with: event)
        XCTAssertTrue(captured?.modifiers.contains(.shift) ?? false)
        XCTAssertTrue(captured?.modifiers.contains(.control) ?? false)
        XCTAssertTrue(captured?.modifiers.contains(.option) ?? false)
        XCTAssertTrue(captured?.modifiers.contains(.command) ?? false)
    }

    // Regression: AppKit dispatches performKeyEquivalent to every view in the
    // key window's hierarchy, so recorders must ignore events until the user
    // presses Record — otherwise shortcuts change just by visiting a tab.
    func testKeyDown_WhenNotRecording_DoesNotCapture() {
        let view = KeyCaptureView()
        var captured: Shortcut?
        view.capture = { captured = $0 }

        guard let event = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.shift],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "a",
            charactersIgnoringModifiers: "a",
            isARepeat: false,
            keyCode: 0
        ) else {
            XCTFail("Could not create event")
            return
        }

        view.keyDown(with: event)
        XCTAssertNil(captured)
    }

    func testPerformKeyEquivalent_WhenNotRecording_DoesNotCapture() {
        let view = KeyCaptureView()
        var captureCount = 0
        view.capture = { _ in captureCount += 1 }

        guard let event = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "s",
            charactersIgnoringModifiers: "s",
            isARepeat: false,
            keyCode: 1
        ) else {
            XCTFail("Could not create event")
            return
        }

        XCTAssertFalse(view.performKeyEquivalent(with: event))
        XCTAssertEqual(captureCount, 0)
    }

    @MainActor
    func testShortcutKeyCapture_RendersViaHostingView() {
        struct Probe: View {
            @State private var isRecording = true
            @State private var shortcut = Shortcut.none

            var body: some View {
                ShortcutKeyCapture(isRecording: $isRecording, shortcut: $shortcut)
            }
        }
        let hostingView = NSHostingView(rootView: Probe())
        hostingView.frame = NSRect(x: 0, y: 0, width: 100, height: 40)
        hostingView.layoutSubtreeIfNeeded()
        XCTAssertNotNil(hostingView)
    }

    /// A backend switch disables the recorder mid-capture. SwiftUI's `.disabled`
    /// alone does not stop an already-recording KeyCaptureView, so the
    /// representable must stop it and refuse the pending key event.
    @MainActor
    func testDisabledWhileRecording_DoesNotChangeBoundShortcut() throws {
        let model = RecorderProbeModel(recording: true)
        let hostingView = host(model: model)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        let captureView = try XCTUnwrap(model.captureView(in: hostingView))
        XCTAssertTrue(captureView.isRecording)

        model.isEnabled = false
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))

        XCTAssertFalse(captureView.isRecording, "a disabled recorder stops recording")
        captureView.keyDown(with: modifiedKeyEvent(keyCode: 1))

        XCTAssertEqual(model.shortcut, .none, "the disabled row must not rebind the shortcut")
    }

    @MainActor
    func testDisabledBeforeCreation_NeverRecordsOrCaptures() throws {
        let model = RecorderProbeModel(recording: true)
        model.isEnabled = false
        let hostingView = host(model: model)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        let captureView = try XCTUnwrap(model.captureView(in: hostingView))

        XCTAssertFalse(captureView.isRecording)
        captureView.keyDown(with: modifiedKeyEvent(keyCode: 1))

        XCTAssertEqual(model.shortcut, .none)
    }

    @MainActor
    private func host(model: RecorderProbeModel) -> NSHostingView<RecorderProbe> {
        let view = NSHostingView(rootView: RecorderProbe(model: model))
        view.frame = NSRect(x: 0, y: 0, width: 300, height: 60)
        view.layoutSubtreeIfNeeded()
        return view
    }

    private func modifiedKeyEvent(keyCode: UInt16) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.shift],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "a",
            charactersIgnoringModifiers: "a",
            isARepeat: false,
            keyCode: keyCode
        )!
    }
}

@MainActor
private final class RecorderProbeModel: ObservableObject {
    @Published var isRecording: Bool
    @Published var shortcut: Shortcut = .none
    @Published var isEnabled = true

    init(recording: Bool) {
        isRecording = recording
    }

    func captureView(in hostingView: NSView) -> KeyCaptureView? {
        findCaptureView(in: hostingView)
    }

    private func findCaptureView(in view: NSView) -> KeyCaptureView? {
        if let capture = view as? KeyCaptureView {
            return capture
        }
        for subview in view.subviews {
            if let found = findCaptureView(in: subview) {
                return found
            }
        }
        return nil
    }
}

@MainActor
private struct RecorderProbe: View {
    @ObservedObject var model: RecorderProbeModel

    var body: some View {
        ShortcutKeyCapture(isRecording: $model.isRecording, shortcut: $model.shortcut)
            .disabled(!model.isEnabled)
    }
}
