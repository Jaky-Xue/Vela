//
//  WebDAVSyncEngine.swift
//  Vela
//
//  Deterministic bidirectional merge engine for bookmarks, history visits +
//  deletion tombstones, and home favorites. Pure logic with zero network or
//  UI dependencies so every conflict case can be pinned by unit tests.
//

import Foundation

public struct WebDAVSyncScope: Equatable, Sendable {
    public var bookmarks: Bool
    public var history: Bool
    public var homeFavorites: Bool

    public init(bookmarks: Bool = true, history: Bool = true, homeFavorites: Bool = true) {
        self.bookmarks = bookmarks
        self.history = history
        self.homeFavorites = homeFavorites
    }
}

public struct WebDAVSyncMergeOutcome: Equatable, Sendable {
    public var mergedSnapshot: WebDAVSyncSnapshot
    public var pulledBookmarks: Int
    public var pushedBookmarks: Int
    public var pulledHistory: Int
    public var pushedHistory: Int
    public var pulledFavorites: Int
    public var pushedFavorites: Int
    public var conflictsResolved: Int
    public var needsLocalApply: Bool
    public var needsRemoteUpload: Bool

    public var humanSummary: String {
        let totalPulled = pulledBookmarks + pulledHistory + pulledFavorites
        let totalPushed = pushedBookmarks + pushedHistory + pushedFavorites
        if totalPulled == 0 && totalPushed == 0 {
            return "已是最新，两端数据一致。"
        }
        var parts: [String] = []
        if totalPulled > 0 { parts.append("拉取 \(totalPulled) 项") }
        if totalPushed > 0 { parts.append("推送 \(totalPushed) 项") }
        if conflictsResolved > 0 { parts.append("自动合并 \(conflictsResolved) 处冲突") }
        return "同步完成：" + parts.joined(separator: "，") + "。"
    }
}

public enum WebDAVSyncEngine {
    public static let tombstoneRetentionMs: Int64 = 90 * 24 * 60 * 60 * 1000
    public static let maxSyncedHistoryVisits = 5_000

    public static func merge(
        local: WebDAVSyncSnapshot,
        remote: WebDAVSyncSnapshot?,
        scope: WebDAVSyncScope = WebDAVSyncScope(),
        deviceId: String = BrowserIdentity.deviceId,
        now: Date = Date()
    ) -> WebDAVSyncMergeOutcome {
        let nowMs = now.milliseconds
        let remoteSnapshot = remote

        let bookmarkMerge: (records: [SyncBookmarkRecord], pulled: Int, pushed: Int, conflicts: Int)
        if scope.bookmarks {
            bookmarkMerge = mergeBookmarks(
                local: local.bookmarks,
                remote: remoteSnapshot?.bookmarks ?? [],
                nowMs: nowMs
            )
        } else {
            bookmarkMerge = (remoteSnapshot?.bookmarks ?? local.bookmarks, 0, 0, 0)
        }

        let historyMerge: (
            visits: [SyncHistoryVisitRecord],
            tombstones: [SyncHistoryTombstone],
            pulled: Int,
            pushed: Int
        )
        if scope.history {
            historyMerge = mergeHistory(
                localVisits: local.historyVisits,
                localTombstones: local.historyTombstones,
                remoteVisits: remoteSnapshot?.historyVisits ?? [],
                remoteTombstones: remoteSnapshot?.historyTombstones ?? [],
                nowMs: nowMs
            )
        } else {
            historyMerge = (
                remoteSnapshot?.historyVisits ?? local.historyVisits,
                remoteSnapshot?.historyTombstones ?? local.historyTombstones,
                0,
                0
            )
        }

        let favoriteMerge: (records: [SyncHomeFavoriteRecord], pulled: Int, pushed: Int, conflicts: Int)
        if scope.homeFavorites {
            favoriteMerge = mergeFavorites(
                local: local.homeFavorites,
                remote: remoteSnapshot?.homeFavorites ?? [],
                nowMs: nowMs
            )
        } else {
            favoriteMerge = (remoteSnapshot?.homeFavorites ?? local.homeFavorites, 0, 0, 0)
        }

        let merged = WebDAVSyncSnapshot(
            updatedAt: now,
            updatedByDeviceId: deviceId,
            bookmarks: bookmarkMerge.records,
            historyVisits: historyMerge.visits,
            historyTombstones: historyMerge.tombstones,
            homeFavorites: favoriteMerge.records
        )

        let localChanged = (scope.bookmarks && normalizedForComparison(local.bookmarks) != normalizedForComparison(merged.bookmarks))
            || (scope.history && (local.historyVisits != merged.historyVisits || local.historyTombstones != merged.historyTombstones))
            || (scope.homeFavorites && local.homeFavorites != merged.homeFavorites)

        let remoteChanged: Bool
        if let remoteSnapshot {
            remoteChanged = (scope.bookmarks && normalizedForComparison(remoteSnapshot.bookmarks) != normalizedForComparison(merged.bookmarks))
                || (scope.history && (remoteSnapshot.historyVisits != merged.historyVisits || remoteSnapshot.historyTombstones != merged.historyTombstones))
                || (scope.homeFavorites && remoteSnapshot.homeFavorites != merged.homeFavorites)
        } else {
            remoteChanged = true
        }

        return WebDAVSyncMergeOutcome(
            mergedSnapshot: merged,
            pulledBookmarks: bookmarkMerge.pulled,
            pushedBookmarks: bookmarkMerge.pushed,
            pulledHistory: historyMerge.pulled,
            pushedHistory: historyMerge.pushed,
            pulledFavorites: favoriteMerge.pulled,
            pushedFavorites: favoriteMerge.pushed,
            conflictsResolved: bookmarkMerge.conflicts + favoriteMerge.conflicts,
            needsLocalApply: localChanged,
            needsRemoteUpload: remoteChanged
        )
    }

    // MARK: - Bookmarks

    private static func mergeBookmarks(
        local: [SyncBookmarkRecord],
        remote: [SyncBookmarkRecord],
        nowMs: Int64
    ) -> (records: [SyncBookmarkRecord], pulled: Int, pushed: Int, conflicts: Int) {
        var remoteById = Dictionary(uniqueKeysWithValues: remote.map { ($0.id, $0) })

        // First-sync deduplication: if a local unsynced bookmark has the exact
        // same canonical parent + normalized URL as a live remote bookmark with
        // a different UUID, adopt the remote UUID instead of creating a duplicate.
        var remoteKeyToId: [String: String] = [:]
        for item in remote where !item.isDeleted && item.type == .bookmark {
            if let key = bookmarkDedupKey(item) {
                remoteKeyToId[key] = item.id
            }
        }

        var localById: [String: SyncBookmarkRecord] = [:]
        for var item in local {
            if item.isLocalUnsynced,
               !item.isDeleted,
               item.type == .bookmark,
               remoteById[item.id] == nil,
               let key = bookmarkDedupKey(item),
               let matchedRemoteId = remoteKeyToId[key] {
                item.id = matchedRemoteId
            }
            localById[item.id] = item
        }

        let allIds = Set(localById.keys).union(remoteById.keys)
        var mergedById: [String: SyncBookmarkRecord] = [:]
        var pulled = 0
        var pushed = 0
        var conflicts = 0

        let cutoffMs = nowMs - tombstoneRetentionMs

        for id in allIds {
            let localItem = localById[id]
            let remoteItem = remoteById[id]
            var winner: SyncBookmarkRecord

            switch (localItem, remoteItem) {
            case let (l?, nil):
                winner = l
                pushed += 1
            case let (nil, r?):
                winner = r
                pulled += 1
            case let (l?, r?):
                let contentWinner = pickNewerBookmark(l, r)
                winner = contentWinner

                // Merge parent/position independently via orderUpdatedAtMs when live.
                if !winner.isDeleted {
                    let orderWinner = pickNewerOrder(l, r)
                    winner.parentCanonicalId = orderWinner.parentCanonicalId
                    winner.position = orderWinner.position
                    winner.orderUpdatedAtMs = orderWinner.orderUpdatedAtMs
                } else {
                    winner.parentCanonicalId = nil
                }

                let sameSemantic = bookmarkContentEqual(l, r)
                if !sameSemantic {
                    conflicts += 1
                    if winner.effectiveTimestampMs == r.effectiveTimestampMs && winner.lastModifiedBy == r.lastModifiedBy && !bookmarkContentEqual(l, winner) {
                        pulled += 1
                    } else if !bookmarkContentEqual(r, winner) {
                        pushed += 1
                    }
                }
            case (nil, nil):
                continue
            }

            if let deletedAt = winner.deletedAtMs, deletedAt < cutoffMs {
                continue
            }
            winner.isLocalUnsynced = false
            mergedById[id] = winner
        }

        // Repair dangling or cyclic parent pointers and re-densify positions.
        let fallbackRoot = SyncBookmarkRootToken.token(for: .other)
        for id in Array(mergedById.keys) {
            guard var node = mergedById[id], !node.isDeleted else { continue }
            if !isValidParent(node.parentCanonicalId, for: id, in: mergedById) {
                node.parentCanonicalId = fallbackRoot
                mergedById[id] = node
            }
        }

        // Group live nodes by parent and assign dense, deterministic positions.
        var childrenByParent: [String: [SyncBookmarkRecord]] = [:]
        var tombstones: [SyncBookmarkRecord] = []
        for node in mergedById.values {
            if node.isDeleted {
                tombstones.append(node)
            } else {
                let parent = node.parentCanonicalId ?? fallbackRoot
                childrenByParent[parent, default: []].append(node)
            }
        }

        var finalRecords: [SyncBookmarkRecord] = []
        for parent in childrenByParent.keys.sorted() {
            let sorted = (childrenByParent[parent] ?? []).sorted { lhs, rhs in
                if lhs.position != rhs.position { return lhs.position < rhs.position }
                if lhs.createdAtMs != rhs.createdAtMs { return lhs.createdAtMs < rhs.createdAtMs }
                return lhs.id < rhs.id
            }
            for (index, var item) in sorted.enumerated() {
                item.parentCanonicalId = parent
                item.position = index
                finalRecords.append(item)
            }
        }
        finalRecords.append(contentsOf: tombstones.sorted { $0.id < $1.id })

        return (finalRecords, pulled, pushed, conflicts)
    }

    private static func bookmarkDedupKey(_ record: SyncBookmarkRecord) -> String? {
        guard let url = record.url, !url.isEmpty else { return nil }
        let normalized = HistoryUrlNormalizer.normalize(url) ?? url
        let parent = record.parentCanonicalId ?? SyncBookmarkRootToken.token(for: .other)
        return "\(parent)|\(normalized)"
    }

    private static func pickNewerBookmark(_ lhs: SyncBookmarkRecord, _ rhs: SyncBookmarkRecord) -> SyncBookmarkRecord {
        if lhs.effectiveTimestampMs != rhs.effectiveTimestampMs {
            return lhs.effectiveTimestampMs > rhs.effectiveTimestampMs ? lhs : rhs
        }
        if lhs.isDeleted != rhs.isDeleted {
            return lhs.isDeleted ? lhs : rhs
        }
        if lhs.lastModifiedBy != rhs.lastModifiedBy {
            return lhs.lastModifiedBy >= rhs.lastModifiedBy ? lhs : rhs
        }
        return lhs.id >= rhs.id ? lhs : rhs
    }

    private static func pickNewerOrder(_ lhs: SyncBookmarkRecord, _ rhs: SyncBookmarkRecord) -> SyncBookmarkRecord {
        if lhs.orderUpdatedAtMs != rhs.orderUpdatedAtMs {
            return lhs.orderUpdatedAtMs > rhs.orderUpdatedAtMs ? lhs : rhs
        }
        return pickNewerBookmark(lhs, rhs)
    }

    private static func isValidParent(
        _ parentId: String?,
        for nodeId: String,
        in nodesById: [String: SyncBookmarkRecord]
    ) -> Bool {
        guard let parentId, !parentId.isEmpty else { return false }
        var current: String? = parentId
        var visited: Set<String> = [nodeId]
        var depth = 0
        while let step = current, depth < 64 {
            if SyncBookmarkRootToken.role(from: step) != nil {
                return true
            }
            guard !visited.contains(step),
                  let parentNode = nodesById[step],
                  !parentNode.isDeleted,
                  parentNode.type == .folder else {
                return false
            }
            visited.insert(step)
            current = parentNode.parentCanonicalId
            depth += 1
        }
        return false
    }

    private static func bookmarkContentEqual(_ lhs: SyncBookmarkRecord, _ rhs: SyncBookmarkRecord) -> Bool {
        lhs.title == rhs.title
            && lhs.url == rhs.url
            && lhs.deletedAtMs == rhs.deletedAtMs
            && lhs.parentCanonicalId == rhs.parentCanonicalId
            && lhs.position == rhs.position
    }

    private static func normalizedForComparison(_ records: [SyncBookmarkRecord]) -> [SyncBookmarkRecord] {
        records
            .map { item in
                var copy = item
                copy.isLocalUnsynced = false
                return copy
            }
            .sorted { $0.id < $1.id }
    }

    // MARK: - History

    private static func mergeHistory(
        localVisits: [SyncHistoryVisitRecord],
        localTombstones: [SyncHistoryTombstone],
        remoteVisits: [SyncHistoryVisitRecord],
        remoteTombstones: [SyncHistoryTombstone],
        nowMs: Int64
    ) -> (visits: [SyncHistoryVisitRecord], tombstones: [SyncHistoryTombstone], pulled: Int, pushed: Int) {
        let cutoffMs = nowMs - tombstoneRetentionMs

        var tombstonesByHash: [String: SyncHistoryTombstone] = [:]
        for item in localTombstones where item.deletedAtMs >= cutoffMs {
            if let existing = tombstonesByHash[item.urlHash], existing.deletedAtMs >= item.deletedAtMs { continue }
            tombstonesByHash[item.urlHash] = item
        }
        var pulledTombstones = 0
        var pushedTombstones = 0
        for item in remoteTombstones where item.deletedAtMs >= cutoffMs {
            if let existing = tombstonesByHash[item.urlHash] {
                if item.deletedAtMs > existing.deletedAtMs {
                    tombstonesByHash[item.urlHash] = item
                    pulledTombstones += 1
                } else if existing.deletedAtMs > item.deletedAtMs {
                    pushedTombstones += 1
                }
            } else {
                tombstonesByHash[item.urlHash] = item
                pulledTombstones += 1
            }
        }
        let remoteTombstoneHashes = Set(remoteTombstones.map(\.urlHash))
        for item in localTombstones where item.deletedAtMs >= cutoffMs && !remoteTombstoneHashes.contains(item.urlHash) {
            pushedTombstones += 1
        }

        var mergedVisits: [String: SyncHistoryVisitRecord] = [:]
        var localIds = Set<String>()
        var remoteIds = Set<String>()

        for visit in localVisits where visit.visitedAtMs >= cutoffMs {
            if let tomb = tombstonesByHash[visit.urlHash], visit.visitedAtMs <= tomb.deletedAtMs { continue }
            mergedVisits[visit.syncId] = visit
            localIds.insert(visit.syncId)
        }
        for visit in remoteVisits where visit.visitedAtMs >= cutoffMs {
            if let tomb = tombstonesByHash[visit.urlHash], visit.visitedAtMs <= tomb.deletedAtMs { continue }
            remoteIds.insert(visit.syncId)
            if let existing = mergedVisits[visit.syncId] {
                if existing.title.isEmpty && !visit.title.isEmpty {
                    mergedVisits[visit.syncId] = visit
                }
            } else {
                mergedVisits[visit.syncId] = visit
            }
        }

        let sortedVisits = Array(
            mergedVisits.values
                .sorted { lhs, rhs in
                    if lhs.visitedAtMs != rhs.visitedAtMs { return lhs.visitedAtMs > rhs.visitedAtMs }
                    return lhs.syncId < rhs.syncId
                }
                .prefix(maxSyncedHistoryVisits)
        )
        let keptIds = Set(sortedVisits.map(\.syncId))
        let pulledVisits = keptIds.subtracting(localIds).count
        let pushedVisits = keptIds.subtracting(remoteIds).count

        let sortedTombstones = tombstonesByHash.values.sorted { $0.urlHash < $1.urlHash }
        return (
            sortedVisits,
            sortedTombstones,
            pulledVisits + pulledTombstones,
            pushedVisits + pushedTombstones
        )
    }

    // MARK: - Home Favorites

    private static func mergeFavorites(
        local: [SyncHomeFavoriteRecord],
        remote: [SyncHomeFavoriteRecord],
        nowMs: Int64
    ) -> (records: [SyncHomeFavoriteRecord], pulled: Int, pushed: Int, conflicts: Int) {
        let cutoffMs = nowMs - tombstoneRetentionMs
        let remoteById = Dictionary(uniqueKeysWithValues: remote.map { ($0.id, $0) })

        var remoteUrlToId: [String: String] = [:]
        for item in remote where !item.isDeleted {
            remoteUrlToId[item.url] = item.id
        }

        var localById: [String: SyncHomeFavoriteRecord] = [:]
        for var item in local {
            if !item.isDeleted, remoteById[item.id] == nil, let matchedId = remoteUrlToId[item.url] {
                item.id = matchedId
            }
            localById[item.id] = item
        }

        let allIds = Set(localById.keys).union(remoteById.keys)
        var live: [SyncHomeFavoriteRecord] = []
        var deleted: [SyncHomeFavoriteRecord] = []
        var pulled = 0
        var pushed = 0
        var conflicts = 0

        for id in allIds {
            let l = localById[id]
            let r = remoteById[id]
            let winner: SyncHomeFavoriteRecord
            switch (l, r) {
            case let (l?, nil):
                winner = l
                pushed += 1
            case let (nil, r?):
                winner = r
                pulled += 1
            case let (l?, r?):
                if l.effectiveTimestampMs != r.effectiveTimestampMs {
                    winner = l.effectiveTimestampMs > r.effectiveTimestampMs ? l : r
                } else if l.isDeleted != r.isDeleted {
                    winner = l.isDeleted ? l : r
                } else {
                    winner = l.id >= r.id ? l : r
                }
                if l != r {
                    conflicts += 1
                    if winner == r && l != r { pulled += 1 }
                    else if winner == l && l != r { pushed += 1 }
                }
            case (nil, nil):
                continue
            }

            if let deletedAt = winner.deletedAtMs {
                if deletedAt >= cutoffMs { deleted.append(winner) }
            } else {
                live.append(winner)
            }
        }

        live.sort { lhs, rhs in
            if lhs.position != rhs.position { return lhs.position < rhs.position }
            if lhs.createdAtMs != rhs.createdAtMs { return lhs.createdAtMs < rhs.createdAtMs }
            return lhs.id < rhs.id
        }
        var finalRecords: [SyncHomeFavoriteRecord] = []
        for (index, var item) in live.enumerated() {
            item.position = index
            finalRecords.append(item)
        }
        finalRecords.append(contentsOf: deleted.sorted { $0.id < $1.id })

        return (finalRecords, pulled, pushed, conflicts)
    }
}
