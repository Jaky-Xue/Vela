//
//  WebDAVSyncTests.swift
//  VelaTests
//
//  End-to-end and unit tests for Phase 4 cross-device two-way WebDAV sync:
//  bookmark LWW + tombstones + root canonicalization + first-sync dedup +
//  cycle breaking, history visit union + tombstone resurrection, home
//  favorites merge, and ETag/If-Match HTTP 412 optimistic-lock retries.
//

import XCTest
import Foundation
@testable import Vela

/// Thread-safe in-memory WebDAV sync server mock supporting ETag / If-Match
/// and simulated concurrent updates (HTTP 412).
private final class MockWebDAVSyncServer: WebDAVSyncTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var storedData: Data?
    private var etagCounter = 0
    private var currentETag: String?
    private var injectConflictOnce: Data?
    var uploadCount = 0

    func seed(_ snapshot: WebDAVSyncSnapshot) throws {
        lock.lock()
        defer { lock.unlock() }
        storedData = try snapshot.encoded()
        etagCounter += 1
        currentETag = "\"v\(etagCounter)\""
    }

    /// Forces the very next upload to receive HTTP 412 while replacing the
    /// remote file with `concurrentSnapshot` (simulating another device racing).
    func injectNextConflict(with concurrentSnapshot: WebDAVSyncSnapshot) throws {
        lock.lock()
        defer { lock.unlock() }
        injectConflictOnce = try concurrentSnapshot.encoded()
    }

    func downloadSyncDocument() async throws -> WebDAVRemoteDocument? {
        lock.lock()
        defer { lock.unlock() }
        guard let data = storedData else { return nil }
        return WebDAVRemoteDocument(data: data, etag: currentETag)
    }

    func uploadSyncDocument(_ data: Data, ifMatch etag: String?) async throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        uploadCount += 1
        if let racing = injectConflictOnce {
            injectConflictOnce = nil
            storedData = racing
            etagCounter += 1
            currentETag = "\"v\(etagCounter)\""
            throw WebDAVBackupError.preconditionFailed
        }
        if let expected = etag, let current = currentETag, expected != current {
            throw WebDAVBackupError.preconditionFailed
        }
        storedData = data
        etagCounter += 1
        currentETag = "\"v\(etagCounter)\""
        return currentETag
    }
}

final class WebDAVSyncTests: XCTestCase {
    @MainActor
    private func makeDeviceStack(suitePrefix: String) throws -> (
        db: SQLiteDatabase,
        settings: SettingsService,
        bookmarkRepo: BookmarkRepository,
        historyRepo: HistoryRepository,
        bookmarks: BookmarkService,
        history: HistoryService,
        favorites: HomeFavoritesService,
        sync: WebDAVSyncService,
        suiteName: String
    ) {
        let suite = "\(suitePrefix)-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)

        let db = try SQLiteDatabase(path: ":memory:")
        try BrowserDatabase.migrate(db)

        let settings = SettingsService(defaults: defaults)
        let bookmarkRepo = BookmarkRepository(database: db)
        let historyRepo = HistoryRepository(database: db)
        let bookmarks = BookmarkService(repository: bookmarkRepo)
        let history = HistoryService(repository: historyRepo, settings: settings)
        let favorites = HomeFavoritesService(defaults: defaults)
        bookmarks.reload()
        history.reload()
        favorites.reload()

        let sync = WebDAVSyncService(
            settings: settings,
            bookmarkRepository: bookmarkRepo,
            historyRepository: historyRepo,
            bookmarks: bookmarks,
            history: history,
            homeFavorites: favorites,
            defaults: defaults
        )
        return (db, settings, bookmarkRepo, historyRepo, bookmarks, history, favorites, sync, suite)
    }

    @MainActor
    func testTwoDevicesConvergeBookmarksHistoryAndFavoritesIncludingDeletions() async throws {
        let server = MockWebDAVSyncServer()
        let deviceA = try makeDeviceStack(suitePrefix: "SyncA")
        let deviceB = try makeDeviceStack(suitePrefix: "SyncB")
        defer {
            UserDefaults(suiteName: deviceA.suiteName)?.removePersistentDomain(forName: deviceA.suiteName)
            UserDefaults(suiteName: deviceB.suiteName)?.removePersistentDomain(forName: deviceB.suiteName)
        }

        // Device A and Device B naturally have different local root UUIDs.
        XCTAssertNotEqual(deviceA.bookmarks.toolbarRootNodeId, deviceB.bookmarks.toolbarRootNodeId)

        let folderA = try XCTUnwrap(deviceA.bookmarks.addFolder(title: "工作", parentNodeId: deviceA.bookmarks.toolbarRootNodeId))
        let bmA1 = try XCTUnwrap(deviceA.bookmarks.addBookmark(url: "https://swift.org", title: "Swift", parentNodeId: folderA.id))
        let bmA2 = try XCTUnwrap(deviceA.bookmarks.addBookmark(url: "https://apple.com", title: "Apple", parentNodeId: deviceA.bookmarks.otherRootNodeId))

        _ = try deviceA.historyRepo.recordVisit(
            url: "https://swift.org/blog",
            title: "Swift Blog",
            boundary: .persistent
        )
        _ = try deviceA.historyRepo.recordVisit(
            url: "https://example.com/old",
            title: "Old Page",
            boundary: .persistent
        )
        let favA = try XCTUnwrap(deviceA.favorites.add(url: "https://github.com", title: "GitHub"))

        // 1. Device A pushes initial state.
        let t1 = Date()
        let outA1 = await deviceA.sync.syncNow(trigger: .manual, transport: server, deviceId: "dev-A", now: t1)
        XCTAssertNotNil(outA1)

        // 2. Device B pulls everything despite different local root UUIDs.
        let outB1 = await deviceB.sync.syncNow(trigger: .manual, transport: server, deviceId: "dev-B", now: t1.addingTimeInterval(1))
        XCTAssertNotNil(outB1)
        XCTAssertTrue(deviceB.bookmarks.isBookmarked("https://swift.org"))
        XCTAssertTrue(deviceB.bookmarks.isBookmarked("https://apple.com"))
        XCTAssertEqual(deviceB.bookmarks.toolbarTree?.children.first?.node.title, "工作")
        XCTAssertEqual(deviceB.bookmarks.toolbarTree?.children.first?.children.first?.node.id, bmA1.id)
        XCTAssertEqual(deviceB.history.allVisited().count, 2)
        XCTAssertEqual(deviceB.favorites.favorites.map(\.url), [favA.url])

        // 3. Concurrent edits: Device B renames bmA1, deletes bmA2, deletes "Old Page" history, and deletes favA.
        //    Device A adds a new bookmark and a new favorite.
        try await Task.sleep(nanoseconds: 20_000_000)
        deviceB.bookmarks.rename(id: bmA1.id, title: "Swift Lang")
        deviceB.bookmarks.removeNode(id: bmA2.id)
        let oldEntry = try XCTUnwrap(deviceB.history.allVisited().first { $0.url.contains("example.com/old") })
        deviceB.history.remove(oldEntry, scope: .singleUrl)
        deviceB.favorites.remove(id: favA.id)

        _ = deviceA.bookmarks.addBookmark(url: "https://webkit.org", title: "WebKit", parentNodeId: deviceA.bookmarks.otherRootNodeId)
        _ = deviceA.favorites.add(url: "https://developer.apple.com", title: "Apple Dev")

        // 4. Sync B -> A -> B and verify full convergence.
        let t2 = Date().addingTimeInterval(5)
        _ = await deviceB.sync.syncNow(trigger: .manual, transport: server, deviceId: "dev-B", now: t2)
        _ = await deviceA.sync.syncNow(trigger: .manual, transport: server, deviceId: "dev-A", now: t2.addingTimeInterval(1))
        _ = await deviceB.sync.syncNow(trigger: .manual, transport: server, deviceId: "dev-B", now: t2.addingTimeInterval(2))

        // Both devices agree: Swift renamed, Apple deleted, WebKit added.
        XCTAssertEqual(deviceA.bookmarks.bookmark(for: "https://swift.org")?.title, "Swift Lang")
        XCTAssertEqual(deviceB.bookmarks.bookmark(for: "https://swift.org")?.title, "Swift Lang")
        XCTAssertFalse(deviceA.bookmarks.isBookmarked("https://apple.com"))
        XCTAssertFalse(deviceB.bookmarks.isBookmarked("https://apple.com"))
        XCTAssertTrue(deviceA.bookmarks.isBookmarked("https://webkit.org"))
        XCTAssertTrue(deviceB.bookmarks.isBookmarked("https://webkit.org"))

        // History deletion propagated to Device A.
        XCTAssertEqual(deviceA.history.allVisited().map(\.url), ["https://swift.org/blog"])
        XCTAssertEqual(deviceB.history.allVisited().map(\.url), ["https://swift.org/blog"])

        // Home favorites deletion + addition converged on both.
        XCTAssertEqual(deviceA.favorites.favorites.map(\.title), ["Apple Dev"])
        XCTAssertEqual(deviceB.favorites.favorites.map(\.title), ["Apple Dev"])
    }

    func testFirstSyncDeduplicatesIdenticalUnsyncedBookmarksAcrossDevices() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let ms = now.milliseconds
        let rootOther = SyncBookmarkRootToken.token(for: .other)

        let local = WebDAVSyncSnapshot(
            updatedAt: now,
            bookmarks: [
                SyncBookmarkRecord(
                    id: "local-uuid",
                    type: .bookmark,
                    title: "GitHub",
                    url: "https://github.com",
                    createdAtMs: ms - 1000,
                    updatedAtMs: ms - 1000,
                    lastModifiedAtMs: ms - 1000,
                    lastModifiedBy: "dev-A",
                    deviceId: "dev-A",
                    parentCanonicalId: rootOther,
                    position: 0,
                    orderUpdatedAtMs: ms - 1000,
                    isLocalUnsynced: true
                )
            ]
        )
        let remote = WebDAVSyncSnapshot(
            updatedAt: now,
            bookmarks: [
                SyncBookmarkRecord(
                    id: "remote-uuid",
                    type: .bookmark,
                    title: "GitHub Home",
                    url: "https://github.com",
                    createdAtMs: ms - 500,
                    updatedAtMs: ms,
                    lastModifiedAtMs: ms,
                    lastModifiedBy: "dev-B",
                    deviceId: "dev-B",
                    parentCanonicalId: rootOther,
                    position: 0,
                    orderUpdatedAtMs: ms
                )
            ]
        )

        let outcome = WebDAVSyncEngine.merge(local: local, remote: remote, now: now)
        XCTAssertEqual(outcome.mergedSnapshot.bookmarks.count, 1)
        XCTAssertEqual(outcome.mergedSnapshot.bookmarks.first?.id, "remote-uuid")
        XCTAssertEqual(outcome.mergedSnapshot.bookmarks.first?.title, "GitHub Home")
    }

    func testBookmarkCycleRepairFallsBackToOtherRoot() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let ms = now.milliseconds
        let folderA = SyncBookmarkRecord(
            id: "folder-a",
            type: .folder,
            title: "A",
            createdAtMs: ms,
            updatedAtMs: ms,
            lastModifiedAtMs: ms,
            lastModifiedBy: "dev-A",
            deviceId: "dev-A",
            parentCanonicalId: "folder-b",
            position: 0,
            orderUpdatedAtMs: ms
        )
        let folderB = SyncBookmarkRecord(
            id: "folder-b",
            type: .folder,
            title: "B",
            createdAtMs: ms,
            updatedAtMs: ms,
            lastModifiedAtMs: ms,
            lastModifiedBy: "dev-B",
            deviceId: "dev-B",
            parentCanonicalId: "folder-a",
            position: 0,
            orderUpdatedAtMs: ms
        )

        let outcome = WebDAVSyncEngine.merge(
            local: WebDAVSyncSnapshot(updatedAt: now, bookmarks: [folderA]),
            remote: WebDAVSyncSnapshot(updatedAt: now, bookmarks: [folderB]),
            now: now
        )
        let parents = Set(outcome.mergedSnapshot.bookmarks.compactMap(\.parentCanonicalId))
        XCTAssertTrue(parents.contains(SyncBookmarkRootToken.token(for: .other)))
    }

    func testHistoryRevisitAfterTombstoneResurrectsURL() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let tVisit1 = now.milliseconds - 10_000
        let tDelete = now.milliseconds - 5_000
        let tVisit2 = now.milliseconds - 1_000
        let url = "https://example.com/news"
        let hash = HistoryUrlNormalizer.hash(url)

        let local = WebDAVSyncSnapshot(
            updatedAt: now,
            historyVisits: [
                SyncHistoryVisitRecord(syncId: "v1", url: url, normalizedUrl: url, urlHash: hash, title: "News", visitedAtMs: tVisit1),
                SyncHistoryVisitRecord(syncId: "v2", url: url, normalizedUrl: url, urlHash: hash, title: "News Updated", visitedAtMs: tVisit2)
            ]
        )
        let remote = WebDAVSyncSnapshot(
            updatedAt: now,
            historyTombstones: [SyncHistoryTombstone(urlHash: hash, deletedAtMs: tDelete, deviceId: "dev-B")]
        )

        let outcome = WebDAVSyncEngine.merge(local: local, remote: remote, now: now)
        XCTAssertEqual(outcome.mergedSnapshot.historyVisits.map(\.syncId), ["v2"])
    }

    @MainActor
    func testOptimisticLockHTTP412RetriesAndPreservesBothDevicesEdits() async throws {
        let server = MockWebDAVSyncServer()
        let device = try makeDeviceStack(suitePrefix: "Sync412")
        defer {
            UserDefaults(suiteName: device.suiteName)?.removePersistentDomain(forName: device.suiteName)
        }

        let now = Date()
        let rootOther = SyncBookmarkRootToken.token(for: .other)
        let initialRemote = WebDAVSyncSnapshot(
            updatedAt: now.addingTimeInterval(-10),
            bookmarks: [
                SyncBookmarkRecord(
                    id: "remote-1",
                    type: .bookmark,
                    title: "Remote 1",
                    url: "https://one.example.com",
                    createdAtMs: now.milliseconds - 10_000,
                    updatedAtMs: now.milliseconds - 10_000,
                    lastModifiedAtMs: now.milliseconds - 10_000,
                    lastModifiedBy: "dev-B",
                    deviceId: "dev-B",
                    parentCanonicalId: rootOther,
                    position: 0,
                    orderUpdatedAtMs: now.milliseconds - 10_000
                )
            ]
        )
        try server.seed(initialRemote)

        var racingRemote = initialRemote
        racingRemote.bookmarks.append(
            SyncBookmarkRecord(
                id: "remote-2",
                type: .bookmark,
                title: "Remote Racing",
                url: "https://two.example.com",
                createdAtMs: now.milliseconds - 2_000,
                updatedAtMs: now.milliseconds - 2_000,
                lastModifiedAtMs: now.milliseconds - 2_000,
                lastModifiedBy: "dev-B",
                deviceId: "dev-B",
                parentCanonicalId: rootOther,
                position: 1,
                orderUpdatedAtMs: now.milliseconds - 2_000
            )
        )
        try server.injectNextConflict(with: racingRemote)

        _ = device.bookmarks.addBookmark(url: "https://local.example.com", title: "Local", parentNodeId: device.bookmarks.otherRootNodeId)

        let outcome = await device.sync.syncNow(trigger: .manual, transport: server, deviceId: "dev-A", now: now)
        XCTAssertNotNil(outcome)
        XCTAssertEqual(server.uploadCount, 2)
        XCTAssertTrue(device.bookmarks.isBookmarked("https://one.example.com"))
        XCTAssertTrue(device.bookmarks.isBookmarked("https://two.example.com"))
        XCTAssertTrue(device.bookmarks.isBookmarked("https://local.example.com"))
    }
}
