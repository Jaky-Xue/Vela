//
//  WebDAVSyncService.swift
//  Vela
//
//  Coordinates cross-device two-way WebDAV synchronization:
//  - Downloads `<server>/Vela/vela-sync-v1.json` with its `ETag`
//  - Merges bookmarks, history visits + tombstones, and home favorites via `WebDAVSyncEngine`
//  - Uploads with `If-Match` optimistic locking (retrying on HTTP 412 up to 3 times)
//  - Schedules debounced pushes after local edits, foreground-return syncs, and periodic syncs
//

import Foundation
import Observation
import UIKit

public extension Notification.Name {
    static let velaSyncLocalDataChanged = Notification.Name("org.vela.browser.sync-local-data-changed")
}

public enum WebDAVSyncTrigger: String, Sendable {
    case manual
    case launch
    case foreground
    case localChange
    case periodic
    case backgroundFlush
}

@MainActor
@Observable
public final class WebDAVSyncService {
    public private(set) var isSyncing = false
    public private(set) var lastSyncedAt: Date?
    public private(set) var lastSummary: String?
    public private(set) var lastError: String?
    public private(set) var authPaused = false

    private let settings: SettingsService
    private let bookmarkRepository: BookmarkRepository
    private let historyRepository: HistoryRepository
    private let bookmarks: BookmarkService
    private let history: HistoryService
    private let homeFavorites: HomeFavoritesService
    private let keychain: KeychainStore
    private let defaults: UserDefaults

    @ObservationIgnored private nonisolated(unsafe) var localChangeObserver: NSObjectProtocol?
    @ObservationIgnored private nonisolated(unsafe) var debounceTask: Task<Void, Never>?
    @ObservationIgnored private nonisolated(unsafe) var periodicTask: Task<Void, Never>?
    private var hasPendingLocalChanges = false
    private var lastAutoAttemptAt: Date?
    private var consecutiveFailures = 0

    private static let maxConflictRetries = 3
    private static let localChangeDebounceSeconds: UInt64 = 8
    private static let foregroundCooldownSeconds: TimeInterval = 60

    public init(
        settings: SettingsService,
        bookmarkRepository: BookmarkRepository,
        historyRepository: HistoryRepository,
        bookmarks: BookmarkService,
        history: HistoryService,
        homeFavorites: HomeFavoritesService,
        keychainService: String? = nil,
        defaults: UserDefaults = .standard
    ) {
        self.settings = settings
        self.bookmarkRepository = bookmarkRepository
        self.historyRepository = historyRepository
        self.bookmarks = bookmarks
        self.history = history
        self.homeFavorites = homeFavorites
        self.keychain = KeychainStore(service: keychainService ?? WebDAVAccount.keychainService)
        self.defaults = defaults

        self.lastSyncedAt = settings.webdavSyncSettings.lastSyncedAt
        self.lastSummary = settings.webdavSyncSettings.lastSummary

        localChangeObserver = NotificationCenter.default.addObserver(
            forName: .velaSyncLocalDataChanged,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleLocalDataChanged()
            }
        }
    }

    deinit {
        if let localChangeObserver {
            NotificationCenter.default.removeObserver(localChangeObserver)
        }
        debounceTask?.cancel()
        periodicTask?.cancel()
    }

    // MARK: - Settings

    public var syncSettings: WebDAVSyncSettings {
        settings.webdavSyncSettings
    }

    public var statusDetail: String {
        guard syncSettings.enabled else { return "" }
        if isSyncing { return "同步中…" }
        if authPaused { return "需要验证" }
        return "已开启"
    }

    public func updateSettings(_ mutate: (inout WebDAVSyncSettings) -> Void) {
        settings.updateWebDAVSyncSettings(mutate)
        if settings.webdavSyncSettings.enabled {
            authPaused = false
            restartPeriodicScheduler()
        } else {
            stopSchedulers()
        }
    }

    public func credentialsDidChange() {
        authPaused = false
        consecutiveFailures = 0
        lastError = nil
        if syncSettings.enabled {
            restartPeriodicScheduler()
        }
    }

    // MARK: - Lifecycle & scheduling

    public func startAtLaunch() {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        guard syncSettings.enabled else { return }
        restartPeriodicScheduler()
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let self, self.syncSettings.enabled else { return }
            _ = await self.syncNow(trigger: .launch)
        }
    }

    public func handleAppDidBecomeActive() {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        guard syncSettings.enabled, !authPaused else { return }
        restartPeriodicScheduler()
        if let last = lastAutoAttemptAt,
           Date().timeIntervalSince(last) < Self.foregroundCooldownSeconds {
            return
        }
        Task { [weak self] in
            _ = await self?.syncNow(trigger: .foreground)
        }
    }

    public func handleAppDidEnterBackground() {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        periodicTask?.cancel()
        periodicTask = nil
        guard syncSettings.enabled, !authPaused, hasPendingLocalChanges else { return }

        debounceTask?.cancel()
        debounceTask = nil
        var taskId = UIBackgroundTaskIdentifier.invalid
        taskId = UIApplication.shared.beginBackgroundTask(withName: "WebDAV Sync Flush") {
            if taskId != .invalid {
                UIApplication.shared.endBackgroundTask(taskId)
                taskId = .invalid
            }
        }
        Task { @MainActor [weak self] in
            defer {
                if taskId != .invalid {
                    UIApplication.shared.endBackgroundTask(taskId)
                    taskId = .invalid
                }
            }
            _ = await self?.syncNow(trigger: .backgroundFlush)
        }
    }

    private func handleLocalDataChanged() {
        guard syncSettings.enabled, !authPaused else { return }
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        hasPendingLocalChanges = true
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.localChangeDebounceSeconds * 1_000_000_000)
            guard !Task.isCancelled, let self, self.syncSettings.enabled, !self.authPaused else { return }
            _ = await self.syncNow(trigger: .localChange)
        }
    }

    private func restartPeriodicScheduler() {
        periodicTask?.cancel()
        periodicTask = nil
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        let minutes = syncSettings.intervalMinutes
        guard syncSettings.enabled, minutes > 0, !authPaused else { return }

        periodicTask = Task { [weak self] in
            while !Task.isCancelled {
                let backoffFactor = min(4, 1 << min(self?.consecutiveFailures ?? 0, 2))
                let delaySeconds = UInt64(minutes * 60 * backoffFactor)
                try? await Task.sleep(nanoseconds: delaySeconds * 1_000_000_000)
                guard !Task.isCancelled, let self, self.syncSettings.enabled, !self.authPaused else { break }
                _ = await self.syncNow(trigger: .periodic)
            }
        }
    }

    private func stopSchedulers() {
        debounceTask?.cancel()
        debounceTask = nil
        periodicTask?.cancel()
        periodicTask = nil
    }

    // MARK: - Bidirectional sync execution

    @discardableResult
    public func syncNow(
        trigger: WebDAVSyncTrigger = .manual,
        transport overrideTransport: (any WebDAVSyncTransport)? = nil,
        deviceId: String = BrowserIdentity.deviceId,
        now: Date = Date()
    ) async -> WebDAVSyncMergeOutcome? {
        guard !isSyncing else { return nil }

        let transport: any WebDAVSyncTransport
        if let overrideTransport {
            transport = overrideTransport
        } else {
            guard let account = WebDAVAccount.load(from: defaults),
                  let passwordData = keychain.read(account: WebDAVAccount.keychainAccount),
                  let password = String(data: passwordData, encoding: .utf8),
                  !account.serverURL.isEmpty,
                  !account.username.isEmpty,
                  !password.isEmpty else {
                if trigger == .manual {
                    lastError = WebDAVBackupError.missingCredentials.localizedDescription
                }
                return nil
            }
            transport = WebDAVClient(account: account, password: password)
        }

        isSyncing = true
        if trigger == .manual {
            lastError = nil
        }
        if trigger != .manual {
            lastAutoAttemptAt = now
        }
        defer { isSyncing = false }

        let scope = WebDAVSyncScope(
            bookmarks: syncSettings.syncBookmarks,
            history: syncSettings.syncHistory,
            homeFavorites: syncSettings.syncHomeFavorites
        )

        do {
            let outcome = try await runMergeLoop(
                transport: transport,
                scope: scope,
                deviceId: deviceId,
                now: now
            )
            hasPendingLocalChanges = false
            consecutiveFailures = 0
            authPaused = false
            lastError = nil
            lastSyncedAt = now
            lastSummary = outcome.humanSummary
            settings.updateWebDAVSyncSettings { current in
                current.lastSyncedAt = now
                current.lastSummary = outcome.humanSummary
            }
            return outcome
        } catch let error as WebDAVBackupError where error == .unauthorized {
            authPaused = true
            stopSchedulers()
            lastError = error.localizedDescription
            return nil
        } catch {
            consecutiveFailures += 1
            lastError = error.localizedDescription
            return nil
        }
    }

    private struct PreparedSyncMerge: Sendable {
        let outcome: WebDAVSyncMergeOutcome
        let encodedUpload: Data?
    }

    private func runMergeLoop(
        transport: any WebDAVSyncTransport,
        scope: WebDAVSyncScope,
        deviceId: String,
        now: Date
    ) async throws -> WebDAVSyncMergeOutcome {
        let bookmarkRepository = self.bookmarkRepository
        let historyRepository = self.historyRepository
        var attempt = 0
        while true {
            attempt += 1
            let remoteDoc = try await transport.downloadSyncDocument()
            let favoriteRecords = scope.homeFavorites ? homeFavorites.exportSyncRecords() : []

            // Run JSON decode, SQLite export, merge computation, and JSON encode
            // completely off the main actor so large bookmark/history syncs never stall UI.
            let prepared: PreparedSyncMerge = try await Task.detached(priority: .utility) { () throws -> PreparedSyncMerge in
                let remoteSnapshot: WebDAVSyncSnapshot?
                if let remoteDoc {
                    remoteSnapshot = try WebDAVSyncSnapshot.decode(remoteDoc.data)
                } else {
                    remoteSnapshot = nil
                }

                let bookmarkRecords = scope.bookmarks ? try bookmarkRepository.exportSyncRecords() : []
                let historyPayload = scope.history
                    ? try historyRepository.exportSyncPayload()
                    : (visits: [], tombstones: [])

                let localSnapshot = WebDAVSyncSnapshot(
                    updatedAt: now,
                    updatedByDeviceId: deviceId,
                    bookmarks: bookmarkRecords,
                    historyVisits: historyPayload.visits,
                    historyTombstones: historyPayload.tombstones,
                    homeFavorites: favoriteRecords
                )
                let outcome = WebDAVSyncEngine.merge(
                    local: localSnapshot,
                    remote: remoteSnapshot,
                    scope: scope,
                    deviceId: deviceId,
                    now: now
                )
                let encodedUpload = outcome.needsRemoteUpload
                    ? try outcome.mergedSnapshot.encoded()
                    : nil
                return PreparedSyncMerge(outcome: outcome, encodedUpload: encodedUpload)
            }.value

            let outcome = prepared.outcome

            if let encoded = prepared.encodedUpload {
                do {
                    let newETag = try await transport.uploadSyncDocument(encoded, ifMatch: remoteDoc?.etag)
                    settings.updateWebDAVSyncSettings { $0.lastKnownETag = newETag ?? remoteDoc?.etag }
                } catch let error as WebDAVBackupError where error == .preconditionFailed {
                    if attempt < Self.maxConflictRetries {
                        continue
                    }
                    throw error
                }
            } else if let etag = remoteDoc?.etag {
                settings.updateWebDAVSyncSettings { $0.lastKnownETag = etag }
            }

            if outcome.needsLocalApply {
                try await applyMergedLocally(outcome.mergedSnapshot, scope: scope)
            }
            return outcome
        }
    }

    private func applyMergedLocally(_ snapshot: WebDAVSyncSnapshot, scope: WebDAVSyncScope) async throws {
        let bookmarkRepository = self.bookmarkRepository
        let historyRepository = self.historyRepository
        try await Task.detached(priority: .utility) {
            if scope.bookmarks {
                try bookmarkRepository.applySyncRecords(snapshot.bookmarks)
            }
            if scope.history {
                try historyRepository.applySyncPayload(
                    visits: snapshot.historyVisits,
                    tombstones: snapshot.historyTombstones
                )
            }
        }.value

        if scope.bookmarks {
            bookmarks.reload()
        }
        if scope.history {
            history.reload()
        }
        if scope.homeFavorites {
            homeFavorites.applySyncRecords(snapshot.homeFavorites)
        }
    }
}
