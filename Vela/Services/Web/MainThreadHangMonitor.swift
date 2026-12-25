//
//  MainThreadHangMonitor.swift
//  Vela
//
//  Lightweight background ping monitor that detects main-thread stalls above a
//  configurable threshold (default 500 ms). Runs only while the app is in the
//  foreground and diagnostics are enabled; records nothing to disk and uploads
//  nothing over the network.
//

import Foundation

public final class MainThreadHangMonitor: @unchecked Sendable {
    public static let defaultThresholdMs = 500
    public static let defaultIntervalMs = 250
    /// Caps recorded duration so OS suspension or debugger pauses are not
    /// mistaken for multi-minute main-thread stalls.
    public static let maxPlausibleHangMs = 120_000

    private let thresholdMs: Int
    private let intervalMs: Int
    private let monitorQueue = DispatchQueue(
        label: "org.vela.browser.hang-monitor",
        qos: .utility
    )
    private let pingMain: (@escaping @Sendable () -> Void) -> Void
    private let onHang: @Sendable (Int) -> Void

    private var timer: DispatchSourceTimer?
    private var isEnabled = false
    private var isForeground = false
    private var awaitingPong = false
    private var pingSentUptimeNs: UInt64 = 0
    private var reportedCurrentStall = false

    public init(
        thresholdMs: Int = MainThreadHangMonitor.defaultThresholdMs,
        intervalMs: Int = MainThreadHangMonitor.defaultIntervalMs,
        pingMain: @escaping (@escaping @Sendable () -> Void) -> Void = { block in
            DispatchQueue.main.async(execute: block)
        },
        onHang: @escaping @Sendable (Int) -> Void
    ) {
        self.thresholdMs = max(50, thresholdMs)
        self.intervalMs = max(25, intervalMs)
        self.pingMain = pingMain
        self.onHang = onHang
    }

    deinit {
        timer?.setEventHandler {}
        timer?.cancel()
        timer = nil
    }

    public func setEnabled(_ enabled: Bool) {
        monitorQueue.async { [weak self] in
            guard let self else { return }
            self.isEnabled = enabled
            self.reconcileTimerLocked()
        }
    }

    public func setForeground(_ foreground: Bool) {
        monitorQueue.async { [weak self] in
            guard let self else { return }
            self.isForeground = foreground
            self.reconcileTimerLocked()
        }
    }

    public func stop() {
        monitorQueue.async { [weak self] in
            guard let self else { return }
            self.isEnabled = false
            self.isForeground = false
            self.reconcileTimerLocked()
        }
    }

    /// Pure threshold/plausibility filter used by both the live monitor and tests.
    public static func evaluateStallDuration(
        elapsedMs: Int,
        thresholdMs: Int = defaultThresholdMs,
        maxPlausibleMs: Int = maxPlausibleHangMs
    ) -> Int? {
        guard elapsedMs >= thresholdMs, elapsedMs <= maxPlausibleMs else { return nil }
        return elapsedMs
    }

    private func reconcileTimerLocked() {
        let shouldRun = isEnabled && isForeground
        if shouldRun {
            guard timer == nil else { return }
            awaitingPong = false
            reportedCurrentStall = false
            pingSentUptimeNs = 0

            let source = DispatchSource.makeTimerSource(queue: monitorQueue)
            source.schedule(
                deadline: .now() + .milliseconds(intervalMs),
                repeating: .milliseconds(intervalMs),
                leeway: .milliseconds(50)
            )
            source.setEventHandler { [weak self] in
                self?.tickLocked()
            }
            timer = source
            source.resume()
        } else {
            timer?.setEventHandler {}
            timer?.cancel()
            timer = nil
            awaitingPong = false
            reportedCurrentStall = false
            pingSentUptimeNs = 0
        }
    }

    private func tickLocked() {
        guard isEnabled && isForeground else { return }
        let nowNs = DispatchTime.now().uptimeNanoseconds

        if awaitingPong {
            // Still waiting for the main thread to answer the in-flight ping.
            // Recording happens once the main thread recovers (or if it remains
            // wedged past 4x threshold, emit one early notice so we capture it).
            let elapsedMs = Int((nowNs &- pingSentUptimeNs) / 1_000_000)
            if !reportedCurrentStall,
               elapsedMs >= thresholdMs * 4,
               let duration = Self.evaluateStallDuration(elapsedMs: elapsedMs, thresholdMs: thresholdMs) {
                reportedCurrentStall = true
                onHang(duration)
            }
            return
        }

        awaitingPong = true
        reportedCurrentStall = false
        pingSentUptimeNs = nowNs
        let sentAt = nowNs

        pingMain { [weak self] in
            let ackNs = DispatchTime.now().uptimeNanoseconds
            self?.monitorQueue.async { [weak self] in
                guard let self else { return }
                guard self.awaitingPong, self.pingSentUptimeNs == sentAt else { return }
                let alreadyReported = self.reportedCurrentStall
                self.awaitingPong = false
                self.reportedCurrentStall = false
                guard !alreadyReported, self.isEnabled && self.isForeground else { return }
                let elapsedMs = Int((ackNs &- sentAt) / 1_000_000)
                if let duration = Self.evaluateStallDuration(elapsedMs: elapsedMs, thresholdMs: self.thresholdMs) {
                    self.onHang(duration)
                }
            }
        }
    }
}
