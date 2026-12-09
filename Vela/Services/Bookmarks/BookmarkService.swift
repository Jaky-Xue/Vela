//
//  BookmarkService.swift
//  Vela
//
//  Observable bookmark state over `BookmarkRepository`.
//
//  The service holds no state beyond the trees it publishes: every mutation goes
//  to the repository and then re-reads. That is slower than patching an in-memory
//  model, but it makes the tree impossible to drift from the database — which
//  matters because the same rows are what the sync providers push.
//

import Foundation
import Observation

public enum BookmarkSortOrder: String, CaseIterable, Sendable {
    case nameAscending
    case nameDescending
    case newestFirst
    case oldestFirst
}

@MainActor
@Observable
public final class BookmarkService {
    public private(set) var toolbarTree: BookmarkTreeItem?
    public private(set) var otherTree: BookmarkTreeItem?
    public private(set) var allBookmarks: [BookmarkNode] = []
    public private(set) var lastError: String?

    private let repository: BookmarkRepository
    private var roots: [BookmarkRoot] = []

    public init(repository: BookmarkRepository) {
        self.repository = repository
    }

    /// Loads the roots and both trees. Called once at launch and after every
    /// mutation.
    public func reload() {
        do {
            roots = try repository.ensureRoots()
            toolbarTree = try repository.loadTree(rootNodeId: rootNodeId(for: .toolbar) ?? "").flatMap { $0 }
            otherTree = try repository.loadTree(rootNodeId: rootNodeId(for: .other) ?? "").flatMap { $0 }
            allBookmarks = try repository.allBookmarks()
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func rootNodeId(for role: BookmarkRootRole) -> String? {
        roots.first { $0.role == role }?.nodeId
    }

    public var toolbarRootNodeId: String? { rootNodeId(for: .toolbar) }
    public var otherRootNodeId: String? { rootNodeId(for: .other) }

    // MARK: - Reading

    /// Children of a folder, ordered.
    public func children(of parentNodeId: String) -> [BookmarkTreeItem] {
        for tree in [toolbarTree, otherTree].compactMap({ $0 }) {
            if let found = findChildren(in: tree, parentId: parentNodeId) {
                return found
            }
        }
        return []
    }

    private func findChildren(in item: BookmarkTreeItem, parentId: String) -> [BookmarkTreeItem]? {
        if item.node.id == parentId { return item.children }
        for child in item.children {
            if let found = findChildren(in: child, parentId: parentId) { return found }
        }
        return nil
    }

    public func search(_ query: String) -> [BookmarkNode] {
        (try? repository.search(query)) ?? []
    }

    /// Every live bookmark in the order the home grid walks the tree: 书签栏
    /// first, then 其他书签, depth-first, with a folder entered where it sits.
    ///
    /// `allBookmarks` answers newest-first, which is right for a manager and
    /// wrong for a shelf: the home's one-time migration into its own store has
    /// to keep the order the user was already looking at.
    public func bookmarkNodesInTreeOrder() -> [BookmarkNode] {
        var ordered: [BookmarkNode] = []

        func walk(_ items: [BookmarkTreeItem]) {
            for item in items {
                if item.node.isFolder {
                    walk(item.children)
                } else if item.node.url != nil {
                    ordered.append(item.node)
                }
            }
        }

        for role in [BookmarkRootRole.toolbar, .other] {
            guard let rootId = rootNodeId(for: role) else { continue }
            walk(children(of: rootId))
        }
        return ordered
    }

    /// The bookmark for a URL, if any — what the toolbar's star reflects.
    public func bookmark(for url: String) -> BookmarkNode? {
        try? repository.isBookmarked(url: url)
    }

    public func isBookmarked(_ url: String) -> Bool {
        bookmark(for: url) != nil
    }

    public func folderPickerItems(excludingSubtreeOf nodeId: String?) -> [BookmarkFolderPickerItem] {
        (try? repository.folderPickerItems(excludingSubtreeOf: nodeId)) ?? []
    }

    // MARK: - Writing

    /// Adds a bookmark to a folder.
    @discardableResult
    public func addBookmark(
        url: String,
        title: String,
        parentNodeId: String? = nil
    ) -> BookmarkNode? {
        guard let normalized = HistoryUrlNormalizer.normalize(url) else { return nil }
        // Adding the same URL twice is a no-op rather than a second row, which
        // is the guard the star button relies on.
        if bookmark(for: normalized) != nil { return nil }

        let parent = parentNodeId ?? otherRootNodeId
        let node = BookmarkNode(
            type: .bookmark,
            title: title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? (URL(string: normalized)?.host ?? normalized)
                : title,
            url: normalized
        )
        do {
            try repository.insertNode(node)
            try repository.appendToParent(parentId: parent, childId: node.id)
            reload()
            notifySyncChanged()
            return node
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    @discardableResult
    public func addFolder(title: String, parentNodeId: String? = nil) -> BookmarkNode? {
        let node = BookmarkNode(type: .folder, title: title)
        do {
            try repository.insertNode(node)
            try repository.appendToParent(parentId: parentNodeId ?? otherRootNodeId, childId: node.id)
            reload()
            notifySyncChanged()
            return node
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    /// Removes a bookmark by URL — what the star button does on a second tap.
    public func removeBookmark(url: String) {
        guard let node = bookmark(for: url) else { return }
        removeNode(id: node.id)
    }

    /// Soft-deletes a node and its subtree.
    public func removeNode(id: String) {
        do {
            try repository.softDeleteSubtree(rootId: id)
            reload()
            notifySyncChanged()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func rename(id: String, title: String) {
        guard var node = try? repository.node(id: id) else { return }
        node.title = title
        node.updatedAt = Date()
        node.lastModifiedAt = Date()
        node.syncState = .pendingPush
        do {
            try repository.updateNode(node)
            reload()
            notifySyncChanged()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func updateUrl(id: String, url: String) {
        guard var node = try? repository.node(id: id),
              let normalized = HistoryUrlNormalizer.normalize(url) else { return }
        node.url = normalized
        node.updatedAt = Date()
        node.lastModifiedAt = Date()
        node.syncState = .pendingPush
        do {
            try repository.updateNode(node)
            reload()
            notifySyncChanged()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func move(nodeId: String, toParent parentNodeId: String?) {
        do {
            try repository.move(childId: nodeId, toParent: parentNodeId)
            reload()
            notifySyncChanged()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func reorder(parentNodeId: String?, orderedChildIds: [String]) {
        do {
            try repository.reorder(parentId: parentNodeId, orderedChildIds: orderedChildIds)
            reload()
            notifySyncChanged()
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Sorts the children of one folder (or both roots when `parentNodeId == nil`)
    /// and persists the resulting order densely into the repository.
    public func sortChildren(of parentNodeId: String?, by order: BookmarkSortOrder) {
        let targetParents: [String]
        if let parentNodeId {
            targetParents = [parentNodeId]
        } else {
            targetParents = [toolbarRootNodeId, otherRootNodeId].compactMap { $0 }
        }
        guard !targetParents.isEmpty else { return }

        var changed = false
        do {
            for parentId in targetParents {
                let items = children(of: parentId)
                guard items.count >= 2 else { continue }
                let sorted = Self.sortedItems(items, by: order)
                let newIds = sorted.map(\.node.id)
                if newIds != items.map(\.node.id) {
                    try repository.reorder(parentId: parentId, orderedChildIds: newIds)
                    changed = true
                }
            }
            if changed {
                reload()
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    public static func sortedItems(
        _ items: [BookmarkTreeItem],
        by order: BookmarkSortOrder
    ) -> [BookmarkTreeItem] {
        items.sorted { lhs, rhs in
            if lhs.node.isFolder != rhs.node.isFolder {
                return lhs.node.isFolder
            }
            switch order {
            case .nameAscending:
                let comparison = lhs.node.title.localizedStandardCompare(rhs.node.title)
                if comparison != .orderedSame { return comparison == .orderedAscending }
            case .nameDescending:
                let comparison = lhs.node.title.localizedStandardCompare(rhs.node.title)
                if comparison != .orderedSame { return comparison == .orderedDescending }
            case .newestFirst:
                if lhs.node.createdAt != rhs.node.createdAt {
                    return lhs.node.createdAt > rhs.node.createdAt
                }
            case .oldestFirst:
                if lhs.node.createdAt != rhs.node.createdAt {
                    return lhs.node.createdAt < rhs.node.createdAt
                }
            }
            return lhs.node.id < rhs.node.id
        }
    }

    /// Empties a root folder.
    public func clearRoot(_ role: BookmarkRootRole) {
        guard let nodeId = rootNodeId(for: role) else { return }
        do {
            try repository.deleteAll(inRootNodeId: nodeId)
            reload()
            notifySyncChanged()
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func notifySyncChanged() {
        NotificationCenter.default.post(name: .velaSyncLocalDataChanged, object: nil)
    }
}
