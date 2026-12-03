import CoreGraphics
import EasyEngineCore
@testable import EasyKeyKit
import XCTest

/// Proves the legacy service performs zero Accessibility, input-source, or
/// tap work while the native backend or source is active — even when the
/// process is already trusted.
@MainActor
final class KeyboardServiceNativeGateTests: XCTestCase {
    private final class Probe {
        var trustedQueries = 0
        var promptRequests = 0
        var sourceQueries = 0
        var tapInstalls = 0
        var tapTearDowns = 0
        var observationStarts = 0
        var observationStops = 0
        var isNativeSource = false
        var isTrusted = true
    }

    private func makeService(
        probe: Probe,
        backend: InputBackend
    ) -> KeyboardService {
        var settings = EasyKeySettings.defaults
        settings.system.inputBackend = backend
        return KeyboardService(
            settings: settings,
            collaborators: KeyboardService.Collaborators(
                isAccessibilityTrusted: {
                    probe.trustedQueries += 1
                    return probe.isTrusted
                },
                requestAccessibilityPrompt: { probe.promptRequests += 1 },
                isNativeInputSourceSelected: {
                    probe.sourceQueries += 1
                    return probe.isNativeSource
                },
                installTap: {
                    probe.tapInstalls += 1
                    return true
                },
                tearDownTap: { probe.tapTearDowns += 1 },
                startInputSourceObservation: { _ in probe.observationStarts += 1 },
                stopInputSourceObservation: { probe.observationStops += 1 }
            )
        )
    }

    func testNativeBackendStartNeverQueriesAccessibilityOrInstallsTap() {
        let probe = Probe()
        let service = makeService(probe: probe, backend: .nativeIME)
        service.start()

        XCTAssertEqual(probe.trustedQueries, 0, "granted permission must not re-enable the legacy path")
        XCTAssertEqual(probe.tapInstalls, 0)
        XCTAssertEqual(service.health, .stopped)
    }

    func testNativeSourceSelectionSuppressesLegacyEvenWithAccessibilityBackend() {
        let probe = Probe()
        probe.isNativeSource = true
        let service = makeService(probe: probe, backend: .accessibility)
        service.refreshNativeSourceState()
        service.start()

        XCTAssertEqual(probe.tapInstalls, 0)
        XCTAssertEqual(service.health, .stopped)
    }

    func testPauseWakeAndRecoveryStayedGatedInNativeMode() {
        let probe = Probe()
        let service = makeService(probe: probe, backend: .nativeIME)
        service.start()
        service.setPaused(false)
        service.handleSystemWake()
        service.refreshPermission()
        service.requestAccessibilityPermission()

        XCTAssertEqual(probe.tapInstalls, 0)
        XCTAssertEqual(probe.promptRequests, 0)
        XCTAssertEqual(probe.trustedQueries, 0)
    }

    func testTapCallbackDoesNotQueryInputSources() {
        let probe = Probe()
        let service = makeService(probe: probe, backend: .accessibility)
        service.start()
        let queriesAfterStart = probe.sourceQueries
        guard let event = CGEvent(source: nil) else { return XCTFail("no event") }
        let proxy = unsafeBitCast(UInt(0), to: CGEventTapProxy.self)
        _ = service.handleTapEvent(proxy: proxy, type: .keyDown, event: event)
        XCTAssertEqual(probe.sourceQueries, queriesAfterStart, "the tap callback must use cached state")
    }

    func testStoppedServiceRefreshPermissionDoesNotQueryAccessibility() {
        let probe = Probe()
        let service = makeService(probe: probe, backend: .accessibility)
        service.stop()
        service.refreshPermission()
        XCTAssertEqual(probe.trustedQueries, 0)
    }

    func testUpdatingToNativeTearsDownImmediately() {
        let probe = Probe()
        let service = makeService(probe: probe, backend: .accessibility)
        service.start()
        let installsAfterStart = probe.tapInstalls
        XCTAssertEqual(installsAfterStart, 1)

        var native = EasyKeySettings.defaults
        native.system.inputBackend = .nativeIME
        service.update(settings: native)

        XCTAssertGreaterThan(probe.tapTearDowns, 0)
        XCTAssertEqual(service.health, .stopped)
        service.start()
        XCTAssertEqual(probe.tapInstalls, installsAfterStart, "no reinstall after switching to native")
    }

    func testTapEventPassesThroughWithoutPipelineWorkInNativeMode() {
        let probe = Probe()
        probe.isNativeSource = true
        let service = makeService(probe: probe, backend: .accessibility)
        service.refreshNativeSourceState()
        guard let event = CGEvent(source: nil) else {
            return XCTFail("could not create event")
        }
        let proxy = unsafeBitCast(UInt(0), to: CGEventTapProxy.self)
        let result = service.handleTapEvent(proxy: proxy, type: .keyDown, event: event)
        XCTAssertNotNil(result)
        XCTAssertEqual(probe.tapInstalls, 0, "native mode must never install a tap")
    }
}
