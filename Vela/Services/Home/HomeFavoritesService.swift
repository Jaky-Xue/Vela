//
//  HomeFavoritesService.swift
//  Vela
//
//  The home's own favourites shelf.
//
//  This store is deliberately not the bookmark store. The home used to keep a
//  set of bookmark ids and render whatever those ids still resolved to, which
//  meant deleting a bookmark silently took a home tile with it and renaming one
//  changed the tile too. A favourite is a copy: its name, its address and
//  whether it draws that name belong to the tile. The document lives in
//  `UserDefaults` as one JSON array so a half-written update cannot leave a
//  tile pointing at another one's name.
//

import Foundation
import Observation

@MainActor
@Observable
public final class HomeFavoritesService {
    /// The tiles in the order the home draws them.
    public private(set) var favorites: [HomeFavorite] = []

    private enum Key {
        /// The live document.
        static let document = "org.vela.browser.home-favorites"
        /// One-way marker: the retired bookmark-id store has been carried over.
        static let migrated = "org.vela.browser.home-favorites-migrated"
        /// The retired store: bookmark ids the home used to show.
        static let legacyIds = "org.vela.browser.home-bookmark-ids"
        static let legacySeeded = "org.vela.browser.home-bookmarks-seeded"
    }

    private let defaults: UserDefaults
    private let documentKey: String
    private let tombstonesKey: String
    private let isPrivate: Bool
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(defaults: UserDefaults = .standard, isPrivate: Bool = false) {
        self.defaults = defaults
        self.isPrivate = isPrivate
        self.documentKey = isPrivate ? Key.document + ".private" : Key.document
        self.tombstonesKey = self.documentKey + ".tombstones"
        reload()
    }

    // MARK: - Reading

    public func reload() {
        guard let data = defaults.data(forKey: documentKey),
              let decoded = try? decoder.decode([HomeFavorite].self, from: data) else {
            favorites = []
            return
        }
        favorites = decoded
    }

    /// Carries the home grid an existing install already had into this store.
    ///
    /// The retired store held bookmark ids in a set, so its order was whatever
    /// the bookmark tree gave it; the caller passes the tree walk and the ids
    /// filter that. Each id is resolved exactly once — from here on the tile is
    /// a copy and the bookmark may change or disappear without touching it.
    public func migrateFromLegacyHomeStoreIfNeeded(bookmarks: [BookmarkNode]) {
        guard documentKey == Key.document, !defaults.bool(forKey: Key.migrated) else { return }

        // A document created before the marker was written is already the
        // user's own shelf; migrating over it would duplicate or overwrite.
        guard favorites.isEmpty else {
            defaults.set(true, forKey: Key.migrated)
            discardLegacyStore()
            return
        }

        let wasSeeded = defaults.bool(forKey: Key.legacySeeded)
        let legacyIds = Set(defaults.stringArray(forKey: Key.legacyIds) ?? [])

        // The bookmark tree can come back empty because the database itself
        // failed to open. Marking the migration done in that state would
        // permanently forget which bookmarks the home was showing; leave the
        // legacy store in place and try again on the next launch.
        if wasSeeded, !legacyIds.isEmpty, bookmarks.isEmpty {
            return
        }

        let source = wasSeeded ? bookmarks.filter { legacyIds.contains($0.id) } : bookmarks

        favorites = source.compactMap { node in
            guard let url = node.url?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !url.isEmpty else { return nil }
            return HomeFavorite(title: node.title, url: url)
        }
        // The document is written before the marker: a crash between the
        // two leaves the migration runnable, and running it again with an
        // existing document takes the guard above rather than duplicating.
        persist()
        defaults.set(true, forKey: Key.migrated)
        discardLegacyStore()
    }

    private func discardLegacyStore() {
        defaults.removeObject(forKey: Key.legacyIds)
        defaults.removeObject(forKey: Key.legacySeeded)
    }

    // MARK: - Writing

    /// Adds a tile and returns it. A URL already on the shelf is not added a
    /// second time: the sheet that offers 「同时添加到主页收藏」 can be used
    /// more than once for the same page, and a duplicate tile would give the
    /// user two copies of one name to keep in step.
    @discardableResult
    public func add(url: String, title: String, showsTitle: Bool? = nil) -> HomeFavorite? {
        guard let normalized = Self.normalizedUrl(url) else { return nil }
        if let existing = favorites.first(where: { $0.url == normalized }) {
            return existing
        }
        let favorite = HomeFavorite(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            url: normalized,
            showsTitle: showsTitle
        )
        favorites.append(favorite)
        persist()
        return favorite
    }

    /// Replaces a tile's editable values. The address is normalised first; an
    /// address that does not resolve leaves the tile untouched and answers
    /// false, which is what the editor uses to keep its save button honest.
    @discardableResult
    public func update(
        id: String,
        title: String,
        url: String,
        showsTitle: Bool?
    ) -> Bool {
        guard let index = favorites.firstIndex(where: { $0.id == id }),
              let normalized = Self.normalizedUrl(url) else { return false }
        let oldUrl = favorites[index].url
        favorites[index].title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        favorites[index].url = normalized
        favorites[index].showsTitle = showsTitle
        favorites[index].updatedAt = Date()
        if !isPrivate, oldUrl != normalized {
            HomeFavoriteIconStore.shared.remove(forKey: id)
        }
        persist()
        return true
    }

    /// Sets only the name-visibility choice, which the tile's long-press menu
    /// flips without opening the editor.
    public func setShowsTitle(id: String, value: Bool?) {
        guard let index = favorites.firstIndex(where: { $0.id == id }) else { return }
        favorites[index].showsTitle = value
        favorites[index].updatedAt = Date()
        persist()
    }

    /// Moves one tile, using the same source/destination coordinates as
    /// `List.onMove` so the shelf's slot arithmetic and the store agree. The
    /// grid reorders live while a tile is carried, and a swap could not
    /// express "everything between the two slots shifts by one".
    @discardableResult
    public func move(fromOffsets source: IndexSet, toOffset destination: Int) -> Bool {
        let moving = source.sorted().compactMap { favorites.indices.contains($0) ? favorites[$0] : nil }
        guard !moving.isEmpty else { return false }

        var remaining = favorites
        for index in source.sorted(by: >) where remaining.indices.contains(index) {
            remaining.remove(at: index)
        }
        // An insertion after the removed rows shifts left by how many were
        // removed before it.
        var insertion = destination
        for index in source where index < destination {
            insertion -= 1
        }
        insertion = max(0, min(insertion, remaining.count))
        remaining.insert(contentsOf: moving, at: insertion)

        guard remaining.map(\.id) != favorites.map(\.id) else { return false }
        favorites = remaining
        persist()
        return true
    }

    /// Swap complete records; IDs, URLs and per-tile preferences stay together.
    @discardableResult
    public func swap(_ firstID: String, with secondID: String) -> Bool {
        guard firstID != secondID,
              let first = favorites.firstIndex(where: { $0.id == firstID }),
              let second = favorites.firstIndex(where: { $0.id == secondID }) else { return false }
        favorites.swapAt(first, second)
        persist()
        return true
    }

    public func remove(id: String) {
        guard favorites.contains(where: { $0.id == id }) else { return }
        favorites.removeAll { $0.id == id }
        if !isPrivate {
            HomeFavoriteIconStore.shared.remove(forKey: id)
            var tombstones = loadTombstones()
            tombstones[id] = Date().milliseconds
            saveTombstones(tombstones)
        }
        persist()
    }

    // MARK: - Two-way sync

    public func exportSyncRecords() -> [SyncHomeFavoriteRecord] {
        var records: [SyncHomeFavoriteRecord] = favorites.enumerated().map { index, item in
            SyncHomeFavoriteRecord(
                id: item.id,
                title: item.title,
                url: item.url,
                showsTitle: item.showsTitle,
                position: index,
                createdAtMs: item.createdAt.milliseconds,
                updatedAtMs: item.updatedAt.milliseconds,
                deletedAtMs: nil
            )
        }
        let liveIds = Set(favorites.map(\.id))
        for (id, deletedAtMs) in loadTombstones() where !liveIds.contains(id) {
            records.append(
                SyncHomeFavoriteRecord(
                    id: id,
                    title: "",
                    url: "",
                    showsTitle: nil,
                    position: 0,
                    createdAtMs: deletedAtMs,
                    updatedAtMs: deletedAtMs,
                    deletedAtMs: deletedAtMs
                )
            )
        }
        return records
    }

    public func applySyncRecords(_ records: [SyncHomeFavoriteRecord]) {
        let live = records
            .filter { !$0.isDeleted && !$0.url.isEmpty }
            .sorted { $0.position < $1.position }
            .map { item in
                HomeFavorite(
                    id: item.id,
                    title: item.title,
                    url: item.url,
                    showsTitle: item.showsTitle,
                    createdAt: Date(milliseconds: item.createdAtMs),
                    updatedAt: Date(milliseconds: item.updatedAtMs)
                )
            }
        var tombstones: [String: Int64] = [:]
        for item in records {
            if let deletedAt = item.deletedAtMs {
                tombstones[item.id] = deletedAt
                if !isPrivate {
                    HomeFavoriteIconStore.shared.remove(forKey: item.id)
                }
            }
        }
        if !isPrivate {
            let oldById = Dictionary(uniqueKeysWithValues: favorites.map { ($0.id, $0.url) })
            for item in live where oldById[item.id] != nil && oldById[item.id] != item.url {
                HomeFavoriteIconStore.shared.remove(forKey: item.id)
            }
        }
        favorites = live
        saveTombstones(tombstones)
        persist(notifySync: false)
    }

    private func loadTombstones() -> [String: Int64] {
        guard let data = defaults.data(forKey: tombstonesKey),
              let decoded = try? decoder.decode([String: Int64].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private func saveTombstones(_ tombstones: [String: Int64]) {
        guard let data = try? encoder.encode(tombstones) else { return }
        defaults.set(data, forKey: tombstonesKey)
    }

    /// One address rule for the home, its editor and the bookmark sheet's
    /// hand-off: a bare host becomes `https`, and anything that is not a web
    /// address is refused rather than stored as a tile that cannot open.
    public static func normalizedUrl(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        // A scheme without `//` would otherwise be mistaken for a bare host
        // and prefixed with https — turning `javascript:…` into a host named
        // javascript. Refuse the schemes a browser will not load before that.
        let refusedPrefixes: Set<String> = [
            "about", "blob", "chrome", "data", "file", "ftp", "javascript",
            "mailto", "sms", "tel", "vbscript", "ws", "wss"
        ]
        if let colon = text.firstIndex(of: ":"),
           !text[..<colon].contains("/"),
           refusedPrefixes.contains(String(text[..<colon]).lowercased()) {
            return nil
        }

        if !text.contains("://") {
            text = "https://" + text
        }
        guard let url = URL(string: text),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host?.isEmpty == false else {
            return nil
        }
        return HistoryUrlNormalizer.normalize(text) ?? text
    }

    private func persist(notifySync: Bool = true) {
        guard let data = try? encoder.encode(favorites) else { return }
        defaults.set(data, forKey: documentKey)
        if notifySync && !isPrivate {
            NotificationCenter.default.post(name: .velaSyncLocalDataChanged, object: nil)
        }
    }
}
