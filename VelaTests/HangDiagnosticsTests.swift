//
//  HangDiagnosticsTests.swift
//  VelaTests
//
//  Tests for main-thread hang diagnostics, MainThreadHangMonitor, WebKit
//  completion handler guards & modal presentation queuing, and Proxy + DoH
//  notification loop prevention.
//

import XCTest
@testable import Vela

@MainActor
final class HangDiagnosticsTests: XCTestCase {
    func testHangIsRecordedAndRedacted() {
        let log = NavigationLog(settings: NavigationDiagnosticsSettings(enabled: true))
        log.recordHang(
            durationMs: 2_400,
            tabId: "tab",
            navigationSerial: 7,
            phase: .finished,
            url: "https://example.com/article?token=secret#part",
            note: "地址栏"
        )

        let entry = log.entries.last
        XCTAssertEqual(entry?.event, .hang)
        XCTAssertEqual(entry?.durationMs, 2_400)
        XCTAssertEqual(entry?.outcome, .failure)
        XCTAssertEqual(entry?.errorDomain, "MainThread")
        XCTAssertTrue(entry?.errorMessage.contains("地址栏") == true)
        XCTAssertEqual(entry?.url, "https://example.com/article?<1 个参数>#<片段>")
        XCTAssertFalse(log.report().contains("secret"))
    }

    func testHangIsNotRecordedWhenDiagnosticsAreOff() {
        let log = NavigationLog(settings: NavigationDiagnosticsSettings(enabled: false))
        log.recordHang(
            durationMs: 2_000,
            tabId: "tab",
            navigationSerial: 1,
            phase: .idle,
            url: "https://example.com"
        )
        XCTAssertTrue(log.entries.isEmpty)
    }

    func testMainThreadHangMonitorThresholdFilter() {
        XCTAssertNil(MainThreadHangMonitor.evaluateStallDuration(elapsedMs: 499))
        XCTAssertEqual(MainThreadHangMonitor.evaluateStallDuration(elapsedMs: 500), 500)
        XCTAssertEqual(MainThreadHangMonitor.evaluateStallDuration(elapsedMs: 2_300), 2_300)
        XCTAssertNil(MainThreadHangMonitor.evaluateStallDuration(elapsedMs: MainThreadHangMonitor.maxPlausibleHangMs + 1))
    }

    func testMainThreadHangMonitorDetectsStallOnlyWhenEnabledAndForeground() async throws {
        let recorded = HangRecorder()
        let monitor = MainThreadHangMonitor(
            thresholdMs: 60,
            intervalMs: 30,
            pingMain: { pong in
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + .milliseconds(110)) {
                    pong()
                }
            },
            onHang: { duration in
                recorded.append(duration)
            }
        )
        defer { monitor.stop() }

        // Backgrounded or disabled: must not fire.
        monitor.setEnabled(true)
        monitor.setForeground(false)
        try await Task.sleep(nanoseconds: 160_000_000)
        XCTAssertTrue(recorded.snapshot().isEmpty)

        // Foreground + enabled: must detect simulated stall.
        monitor.setForeground(true)
        let deadline = ContinuousClock.now + .seconds(2)
        while ContinuousClock.now < deadline && recorded.snapshot().isEmpty {
            try await Task.sleep(nanoseconds: 30_000_000)
        }
        let samples = recorded.snapshot()
        XCTAssertFalse(samples.isEmpty, "Expected MainThreadHangMonitor to report simulated stall")
        XCTAssertGreaterThanOrEqual(samples[0], 60)

        // Stop suppresses subsequent reports.
        monitor.setForeground(false)
        let countAfterPause = recorded.snapshot().count
        try await Task.sleep(nanoseconds: 180_000_000)
        XCTAssertLessThanOrEqual(recorded.snapshot().count, countAfterPause + 1)
    }

    func testWebKitCompletionBoxIsOneShotAndInvokesFallbackOnDeinit() {
        var calls: [Bool] = []
        do {
            let box = WebKitCompletionBox(fallback: false) { value in
                calls.append(value)
            }
            box.resolve(true)
            box.resolve(false)
        }
        XCTAssertEqual(calls, [true])

        var deinitFallback: [String?] = []
        do {
            _ = WebKitCompletionBox<String?>(fallback: nil) { value in
                deinitFallback.append(value)
            }
        }
        XCTAssertEqual(deinitFallback.count, 1)
        XCTAssertNil(deinitFallback[0])
    }

    func testWebPageOverlaysQueuesPromptsBehindShellModalAndCancelsSafely() async throws {
        let overlays = WebPageOverlays()
        overlays.setShellModalPresented(true)

        var resolvedAlerts = 0
        let dialog1 = JavaScriptDialog(kind: .alert, message: "Hello", defaultText: "", fromUserScript: false, tabId: "tab-a")
        let box1 = WebKitCompletionBox(fallback: ()) { resolvedAlerts += 1 }
        overlays.presentOrEnqueue(.javascriptAlert(dialog1, box1))

        // Queued behind shell modal, not presented yet.
        XCTAssertNil(overlays.javascriptDialog)
        XCTAssertEqual(overlays.queuedPromptCount, 1)

        // A second prompt for another tab cancelled on tab navigation releases its handler immediately.
        var cancelledTabResolved = false
        let dialog2 = JavaScriptDialog(kind: .confirm, message: "Leave?", defaultText: "", fromUserScript: false, tabId: "tab-b")
        let box2 = WebKitCompletionBox(fallback: false) { confirmed in
            XCTAssertFalse(confirmed)
            cancelledTabResolved = true
        }
        overlays.presentOrEnqueue(.javascriptConfirm(dialog2, box2))
        XCTAssertEqual(overlays.queuedPromptCount, 2)

        overlays.cancelQueuedPrompts(forTabId: "tab-b")
        XCTAssertTrue(cancelledTabResolved)
        XCTAssertEqual(overlays.queuedPromptCount, 1)

        // Dismissing the shell modal promotes tab-a's queued alert.
        overlays.setShellModalPresented(false)
        try await Task.sleep(nanoseconds: 60_000_000)
        XCTAssertEqual(overlays.javascriptDialog?.tabId, "tab-a")
        XCTAssertEqual(overlays.queuedPromptCount, 0)

        // Clean up active alert callback.
        overlays.javascriptAlertCompletion?()
        overlays.javascriptAlertCompletion = nil
        overlays.javascriptDialog = nil
        XCTAssertEqual(resolvedAlerts, 1)

        // Timeout expiration cancels a queued prompt automatically.
        overlays.setShellModalPresented(true)
        var timedOut = false
        let dialog3 = JavaScriptDialog(kind: .alert, message: "Timeout", defaultText: "", fromUserScript: false, tabId: "tab-c")
        let box3 = WebKitCompletionBox(fallback: ()) { timedOut = true }
        overlays.presentOrEnqueue(.javascriptAlert(dialog3, box3), timeoutNanoseconds: 60_000_000)
        try await Task.sleep(nanoseconds: 160_000_000)
        XCTAssertTrue(timedOut)
        XCTAssertEqual(overlays.queuedPromptCount, 0)
    }

    func testAppProxyAndSecureDnsTogetherDoNotCauseNotificationLoop() async throws {
        let suite = "HangDiagnosticsProxyDoH-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            return XCTFail("could not create isolated UserDefaults")
        }
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = SettingsService(defaults: defaults)
        let runtime = AppProxyRuntime()
        let dnsRuntime = SecureDnsRuntime()
        let proxyService = AppProxyService(
            settings: settings,
            keychainService: "org.vela.tests.proxy.\(UUID().uuidString)",
            runtime: runtime,
            isExternalProxyActive: { false }
        )
        let dnsService = SecureDnsService(
            settings: settings,
            runtime: runtime,
            dnsRuntime: dnsRuntime,
            isSystemVPNActive: { false }
        )

        let counter = HangRecorder()
        let proxyObs = NotificationCenter.default.addObserver(
            forName: .velaProxySettingsChanged,
            object: nil,
            queue: .main
        ) { _ in
            counter.append(1)
        }
        let dnsObs = NotificationCenter.default.addObserver(
            forName: .velaSecureDnsSettingsChanged,
            object: nil,
            queue: .main
        ) { _ in
            counter.append(1)
        }
        defer {
            NotificationCenter.default.removeObserver(proxyObs)
            NotificationCenter.default.removeObserver(dnsObs)
            dnsService.setMode(.off)
            proxyService.setEnabled(false)
        }

        // Enable both in-app proxy and Secure DNS simultaneously.
        let profile = ProxyProfile(
            name: "LoopGuard",
            protocolType: .socks5,
            host: "127.0.0.1",
            port: 1080,
            routingMode: .global,
            bypassDomains: ["localhost"]
        )
        try proxyService.saveProfile(profile, password: "")
        dnsService.setMode(.automatic)

        try await Task.sleep(nanoseconds: 350_000_000)
        let settledCount = counter.snapshot().count
        try await Task.sleep(nanoseconds: 200_000_000)
        let finalCount = counter.snapshot().count

        XCTAssertTrue(dnsService.isPausedForAppProxy)
        XCTAssertEqual(finalCount, settledCount, "Proxy and Secure DNS must settle with zero notification ping-pong")
        XCTAssertLessThanOrEqual(settledCount, 6)
    }

    func testShellStateResetSwipeBackImmediatelyClearsCompletingState() {
        let shell = ShellState()
        shell.isSwipeBackTracking = true
        shell.isSwipeBackCompleting = true
        shell.swipeBackArmed = true
        shell.swipeBackTranslation = 42
        let gen = shell.swipeBackGeneration

        shell.resetSwipeBackImmediately()
        XCTAssertFalse(shell.isSwipeBackTracking)
        XCTAssertFalse(shell.isSwipeBackCompleting)
        XCTAssertFalse(shell.swipeBackArmed)
        XCTAssertEqual(shell.swipeBackTranslation, 0)
        XCTAssertNil(shell.swipeBackActiveTarget)
        XCTAssertEqual(shell.swipeBackGeneration, gen + 1)
    }
}

private final class HangRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Int] = []
    func append(_ ms: Int) {
        lock.lock()
        values.append(ms)
        lock.unlock()
    }
    func snapshot() -> [Int] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }
}
