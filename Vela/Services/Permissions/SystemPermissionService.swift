//
//  SystemPermissionService.swift
//  Vela
//
//  Queries and requests real iOS system authorizations for camera, microphone,
//  location, notifications, and motion sensors so website permissions stay
//  grounded in actual OS authorization state.
//

import AVFoundation
import CoreLocation
import CoreMotion
import Foundation
import Observation
import UIKit
import UserNotifications

public enum SystemPermissionStatus: String, Codable, Sendable, Equatable {
    case authorized
    case denied
    case notDetermined
    case restricted
    case systemManaged

    public var displayName: String {
        switch self {
        case .authorized: return "已授权"
        case .denied: return "已拒绝"
        case .notDetermined: return "未申请"
        case .restricted: return "系统受限"
        case .systemManaged: return "系统按次提示"
        }
    }

    public var isUsable: Bool {
        switch self {
        case .authorized, .systemManaged:
            return true
        case .denied, .notDetermined, .restricted:
            return false
        }
    }

    public var needsSystemSettingsRedirect: Bool {
        self == .denied || self == .restricted
    }
}

@MainActor
@Observable
public final class SystemPermissionService {
    public private(set) var statuses: [SitePermissionKind: SystemPermissionStatus] = [:]
    public private(set) var lastRefreshedAt: Date?

    private var locationCoordinator: LocationAuthorizationCoordinator?

    public init() {
        refreshAll()
    }

    public func status(for kind: SitePermissionKind) -> SystemPermissionStatus {
        statuses[kind] ?? querySystemStatusSync(for: kind)
    }

    public func refreshAll() {
        var next: [SitePermissionKind: SystemPermissionStatus] = [:]
        for kind in SitePermissionKind.allCases where kind != .notification {
            next[kind] = querySystemStatusSync(for: kind)
        }
        if let cachedNotification = statuses[.notification] {
            next[.notification] = cachedNotification
        } else {
            next[.notification] = .notDetermined
        }
        statuses = next
        lastRefreshedAt = Date()

        Task { @MainActor [weak self] in
            guard let self else { return }
            let notifStatus = await Self.queryNotificationStatus()
            self.statuses[.notification] = notifStatus
            self.lastRefreshedAt = Date()
        }
    }

    @discardableResult
    public func requestSystemAuthorization(for kind: SitePermissionKind) async -> SystemPermissionStatus {
        let current = await currentStatus(for: kind)
        switch current {
        case .authorized, .denied, .restricted, .systemManaged:
            statuses[kind] = current
            return current
        case .notDetermined:
            break
        }

        let resolved: SystemPermissionStatus
        switch kind {
        case .camera:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            resolved = granted ? .authorized : .denied

        case .microphone:
            let granted = await AVCaptureDevice.requestAccess(for: .audio)
            resolved = granted ? .authorized : .denied

        case .location:
            let coordinator = LocationAuthorizationCoordinator()
            self.locationCoordinator = coordinator
            resolved = await coordinator.requestWhenInUse()
            self.locationCoordinator = nil

        case .notification:
            let center = UNUserNotificationCenter.current()
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
            if granted {
                resolved = .authorized
            } else {
                resolved = await Self.queryNotificationStatus()
            }

        case .sensor:
            resolved = await requestMotionAuthorization()

        case .clipboard:
            resolved = .systemManaged
        }

        statuses[kind] = resolved
        lastRefreshedAt = Date()
        return resolved
    }

    public func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    public func currentStatus(for kind: SitePermissionKind) async -> SystemPermissionStatus {
        if kind == .notification {
            let status = await Self.queryNotificationStatus()
            statuses[.notification] = status
            return status
        }
        let status = querySystemStatusSync(for: kind)
        statuses[kind] = status
        return status
    }

    private func querySystemStatusSync(for kind: SitePermissionKind) -> SystemPermissionStatus {
        switch kind {
        case .camera:
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: return .authorized
            case .denied: return .denied
            case .restricted: return .restricted
            case .notDetermined: return .notDetermined
            @unknown default: return .notDetermined
            }

        case .microphone:
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: return .authorized
            case .denied: return .denied
            case .restricted: return .restricted
            case .notDetermined: return .notDetermined
            @unknown default: return .notDetermined
            }

        case .location:
            let manager = CLLocationManager()
            switch manager.authorizationStatus {
            case .authorizedAlways, .authorizedWhenInUse:
                return .authorized
            case .denied:
                return .denied
            case .restricted:
                return .restricted
            case .notDetermined:
                return .notDetermined
            @unknown default:
                return .notDetermined
            }

        case .sensor:
            guard CMMotionActivityManager.isActivityAvailable() else {
                return .systemManaged
            }
            switch CMMotionActivityManager.authorizationStatus() {
            case .authorized: return .authorized
            case .denied: return .denied
            case .restricted: return .restricted
            case .notDetermined: return .notDetermined
            @unknown default: return .systemManaged
            }

        case .clipboard:
            return .systemManaged

        case .notification:
            return statuses[.notification] ?? .notDetermined
        }
    }

    private static func queryNotificationStatus() async -> SystemPermissionStatus {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return .authorized
        case .denied:
            return .denied
        case .notDetermined:
            return .notDetermined
        @unknown default:
            return .notDetermined
        }
    }

    private func requestMotionAuthorization() async -> SystemPermissionStatus {
        guard CMMotionActivityManager.isActivityAvailable() else {
            return .systemManaged
        }
        let status = CMMotionActivityManager.authorizationStatus()
        if status != .notDetermined {
            return querySystemStatusSync(for: .sensor)
        }
        return await withCheckedContinuation { continuation in
            let manager = CMMotionActivityManager()
            let gate = PermissionResumeGate()
            let now = Date()
            manager.queryActivityStarting(from: now, to: now, to: .main) { _, _ in
                if gate.tryClaim() {
                    manager.stopActivityUpdates()
                    let updated: SystemPermissionStatus
                    switch CMMotionActivityManager.authorizationStatus() {
                    case .authorized: updated = .authorized
                    case .denied: updated = .denied
                    case .restricted: updated = .restricted
                    default: updated = .systemManaged
                    }
                    continuation.resume(returning: updated)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                if gate.tryClaim() {
                    continuation.resume(returning: .systemManaged)
                }
            }
        }
    }
}

@MainActor
private final class LocationAuthorizationCoordinator: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<SystemPermissionStatus, Never>?
    private var timeoutTask: Task<Void, Never>?

    override init() {
        super.init()
        manager.delegate = self
    }

    func requestWhenInUse() async -> SystemPermissionStatus {
        let initial = mapStatus(manager.authorizationStatus)
        if initial != .notDetermined {
            return initial
        }

        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            self.timeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                guard let self, let pending = self.continuation else { return }
                self.continuation = nil
                pending.resume(returning: self.mapStatus(self.manager.authorizationStatus))
            }
            manager.requestWhenInUseAuthorization()
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor [weak self] in
            guard let self else { return }
            let mapped = self.mapStatus(status)
            guard mapped != .notDetermined, let pending = self.continuation else { return }
            self.continuation = nil
            self.timeoutTask?.cancel()
            self.timeoutTask = nil
            pending.resume(returning: mapped)
        }
    }

    private func mapStatus(_ status: CLAuthorizationStatus) -> SystemPermissionStatus {
        switch status {
        case .authorizedAlways, .authorizedWhenInUse:
            return .authorized
        case .denied:
            return .denied
        case .restricted:
            return .restricted
        case .notDetermined:
            return .notDetermined
        @unknown default:
            return .notDetermined
        }
    }
}

private final class PermissionResumeGate: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func tryClaim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}
