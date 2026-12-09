//
//  WebDAVSyncModels.swift
//  Vela
//
//  Wire format and user settings for cross-device two-way WebDAV sync.
//
//  Stored separately from `vela-backup.json` (`vela-sync-v1.json`) so manual
//  single-file backups and automatic bidirectional merge sync never collide.
//

import Foundation

public struct WebDAVSyncSettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    /// 0 = manual only; otherwise automatic foreground polling interval in minutes.
    public var intervalMinutes: Int
    public var syncBookmarks: Bool
    public var syncHistory: Bool
    public var syncHomeFavorites: Bool
    public var lastSyncedAt: Date?
    public var lastKnownETag: String?
    public var lastSummary: String?

    public init(
        enabled: Bool = false,
        intervalMinutes: Int = 15,
        syncBookmarks: Bool = true,
        syncHistory: Bool = true,
        syncHomeFavorites: Bool = true,
        lastSyncedAt: Date? = nil,
        lastKnownETag: String? = nil,
        lastSummary: String? = nil
    ) {
        self.enabled = enabled
        self.intervalMinutes = intervalMinutes
        self.syncBookmarks = syncBookmarks
        self.syncHistory = syncHistory
        self.syncHomeFavorites = syncHomeFavorites
        self.lastSyncedAt = lastSyncedAt
        self.lastKnownETag = lastKnownETag
        self.lastSummary = lastSummary
    }

    public static let `default` = WebDAVSyncSettings()
}

// MARK: - Canonical root identifiers

public enum SyncBookmarkRootToken {
    public static let prefix = "root:"

    public static func token(for role: BookmarkRootRole) -> String {
        prefix + role.rawValue
    }

    public static func role(from token: String) -> BookmarkRootRole? {
        guard token.hasPrefix(prefix) else { return nil }
        return BookmarkRootRole(rawValue: String(token.dropFirst(prefix.count)))
    }
}

// MARK: - Sync wire records

public struct SyncBookmarkRecord: Codable, Equatable, Sendable {
    public var id: String
    public var scope: BookmarkStorageScope
    public var type: BookmarkNodeType
    public var title: String
    public var url: String?
    public var createdAtMs: Int64
    public var updatedAtMs: Int64
    public var lastModifiedAtMs: Int64
    public var lastModifiedBy: String
    public var deviceId: String
    public var originId: String?
    public var deletedAtMs: Int64?
    /// Either `"root:toolbar"` / `"root:other"` or a folder node's UUID.
    public var parentCanonicalId: String?
    public var position: Int
    public var orderUpdatedAtMs: Int64
    /// Tracks whether this record originated locally without ever being synced,
    /// used only during first-sync URL deduplication (not encoded to remote).
    public var isLocalUnsynced: Bool

    private enum CodingKeys: String, CodingKey {
        case id, scope, type, title, url
        case createdAtMs, updatedAtMs, lastModifiedAtMs, lastModifiedBy, deviceId
        case originId, deletedAtMs, parentCanonicalId, position, orderUpdatedAtMs
    }

    public init(
        id: String,
        scope: BookmarkStorageScope = .regular,
        type: BookmarkNodeType,
        title: String,
        url: String? = nil,
        createdAtMs: Int64,
        updatedAtMs: Int64,
        lastModifiedAtMs: Int64,
        lastModifiedBy: String,
        deviceId: String,
        originId: String? = nil,
        deletedAtMs: Int64? = nil,
        parentCanonicalId: String? = nil,
        position: Int = 0,
        orderUpdatedAtMs: Int64 = 0,
        isLocalUnsynced: Bool = false
    ) {
        self.id = id
        self.scope = scope
        self.type = type
        self.title = title
        self.url = url
        self.createdAtMs = createdAtMs
        self.updatedAtMs = updatedAtMs
        self.lastModifiedAtMs = lastModifiedAtMs
        self.lastModifiedBy = lastModifiedBy
        self.deviceId = deviceId
        self.originId = originId
        self.deletedAtMs = deletedAtMs
        self.parentCanonicalId = parentCanonicalId
        self.position = position
        self.orderUpdatedAtMs = orderUpdatedAtMs
        self.isLocalUnsynced = isLocalUnsynced
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        scope = try c.decodeIfPresent(BookmarkStorageScope.self, forKey: .scope) ?? .regular
        type = try c.decode(BookmarkNodeType.self, forKey: .type)
        title = try c.decode(String.self, forKey: .title)
        url = try c.decodeIfPresent(String.self, forKey: .url)
        createdAtMs = try c.decode(Int64.self, forKey: .createdAtMs)
        updatedAtMs = try c.decode(Int64.self, forKey: .updatedAtMs)
        lastModifiedAtMs = try c.decode(Int64.self, forKey: .lastModifiedAtMs)
        lastModifiedBy = try c.decode(String.self, forKey: .lastModifiedBy)
        deviceId = try c.decode(String.self, forKey: .deviceId)
        originId = try c.decodeIfPresent(String.self, forKey: .originId)
        deletedAtMs = try c.decodeIfPresent(Int64.self, forKey: .deletedAtMs)
        parentCanonicalId = try c.decodeIfPresent(String.self, forKey: .parentCanonicalId)
        position = try c.decodeIfPresent(Int.self, forKey: .position) ?? 0
        orderUpdatedAtMs = try c.decodeIfPresent(Int64.self, forKey: .orderUpdatedAtMs) ?? lastModifiedAtMs
        isLocalUnsynced = false
    }

    public var isDeleted: Bool { deletedAtMs != nil }

    public var effectiveTimestampMs: Int64 {
        max(lastModifiedAtMs, deletedAtMs ?? 0)
    }
}

public struct SyncHistoryVisitRecord: Codable, Equatable, Sendable {
    public var syncId: String
    public var url: String
    public var normalizedUrl: String
    public var urlHash: String
    public var title: String
    public var visitedAtMs: Int64
    public var transition: HistoryTransition
    public var visitDurationMs: Int
    public var deviceId: String

    public init(
        syncId: String,
        url: String,
        normalizedUrl: String,
        urlHash: String,
        title: String,
        visitedAtMs: Int64,
        transition: HistoryTransition = .link,
        visitDurationMs: Int = 0,
        deviceId: String = ""
    ) {
        self.syncId = syncId
        self.url = url
        self.normalizedUrl = normalizedUrl
        self.urlHash = urlHash
        self.title = title
        self.visitedAtMs = visitedAtMs
        self.transition = transition
        self.visitDurationMs = visitDurationMs
        self.deviceId = deviceId
    }
}

public struct SyncHistoryTombstone: Codable, Equatable, Sendable {
    public var urlHash: String
    public var deletedAtMs: Int64
    public var deviceId: String

    public init(urlHash: String, deletedAtMs: Int64, deviceId: String = "") {
        self.urlHash = urlHash
        self.deletedAtMs = deletedAtMs
        self.deviceId = deviceId
    }
}

public struct SyncHomeFavoriteRecord: Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var url: String
    public var showsTitle: Bool?
    public var position: Int
    public var createdAtMs: Int64
    public var updatedAtMs: Int64
    public var deletedAtMs: Int64?

    public init(
        id: String,
        title: String,
        url: String,
        showsTitle: Bool? = nil,
        position: Int = 0,
        createdAtMs: Int64,
        updatedAtMs: Int64,
        deletedAtMs: Int64? = nil
    ) {
        self.id = id
        self.title = title
        self.url = url
        self.showsTitle = showsTitle
        self.position = position
        self.createdAtMs = createdAtMs
        self.updatedAtMs = updatedAtMs
        self.deletedAtMs = deletedAtMs
    }

    public var isDeleted: Bool { deletedAtMs != nil }

    public var effectiveTimestampMs: Int64 {
        max(updatedAtMs, deletedAtMs ?? 0)
    }
}

// MARK: - Envelope

public struct WebDAVSyncSnapshot: Codable, Equatable, Sendable {
    public static let formatName = "vela-sync"
    public static let currentVersion = 1

    public var format: String
    public var version: Int
    public var updatedAt: Date
    public var updatedByDeviceId: String
    public var bookmarks: [SyncBookmarkRecord]
    public var historyVisits: [SyncHistoryVisitRecord]
    public var historyTombstones: [SyncHistoryTombstone]
    public var homeFavorites: [SyncHomeFavoriteRecord]

    public init(
        updatedAt: Date = Date(),
        updatedByDeviceId: String = BrowserIdentity.deviceId,
        bookmarks: [SyncBookmarkRecord] = [],
        historyVisits: [SyncHistoryVisitRecord] = [],
        historyTombstones: [SyncHistoryTombstone] = [],
        homeFavorites: [SyncHomeFavoriteRecord] = []
    ) {
        self.format = Self.formatName
        self.version = Self.currentVersion
        self.updatedAt = updatedAt
        self.updatedByDeviceId = updatedByDeviceId
        self.bookmarks = bookmarks
        self.historyVisits = historyVisits
        self.historyTombstones = historyTombstones
        self.homeFavorites = homeFavorites
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> WebDAVSyncSnapshot {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let snapshot = try decoder.decode(WebDAVSyncSnapshot.self, from: data)
        guard snapshot.format == formatName else { throw WebDAVBackupError.notABackup }
        guard snapshot.version <= currentVersion else { throw WebDAVBackupError.newerVersion }
        return snapshot
    }
}
