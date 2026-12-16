//
//  TabPreviewStore.swift
//  Vela
//
//  The overview's page pictures: an in-memory cache and a bounded on-disk
//  store, keyed by tab id. Split from TabManager so the pool's ownership rules
//  and the picture cache do not have to be read in one file.
//

import Foundation
import UIKit

/// The last picture each tab's page showed, for the overview's cards.
///
/// Kept in memory for the cards on screen and on disk so a restored session's
/// cold tabs still show the page they were left on — a tab whose web view the
/// live pool has let go has no view to ask. The picture is stored downscaled:
/// a card is a few hundred points wide, and a full-resolution print per tab is
/// tens of megabytes of decoded bitmap for a strip nobody is looking at.
@MainActor
final class TabPreviewStore {
    /// How many pictures the folder keeps across sessions. Closed tabs delete
    /// theirs; this is the bound for tabs that vanished without a close.
    private static let maximumFiles = 80
    /// High-resolution in-memory cap (in pixels on the long edge) so Hero
    /// card-to-fullscreen transitions stay razor sharp on Retina screens.
    static let memoryMaximumPixelEdge: CGFloat = 1800
    /// Compact on-disk cap (in pixels on the long edge) so persisted session
    /// thumbnails stay small and fast to decode.
    static let diskMaximumPixelEdge: CGFloat = 720
    /// Memory budget for decoded preview bitmaps in `NSCache`.
    private static let memoryByteLimit = 64 * 1024 * 1024

    private let cache = NSCache<NSString, UIImage>()
    private let directory: URL?
    private let fileQueue = DispatchQueue(label: "org.vela.browser.preview-files", qos: .utility)
    private var epoch = UUID()
    private var pendingClear = false
    private var blockedReads = Set<String>()
    private var tabRevisions: [String: UUID] = [:]

    struct Revision: Equatable, Sendable {
        let epoch: UUID
        let tab: UUID?
    }

    func revision(for tabId: String) -> Revision {
        Revision(epoch: epoch, tab: tabRevisions[tabId])
    }

    init(directoryOverride: URL? = nil) {
        cache.countLimit = 32
        cache.totalCostLimit = Self.memoryByteLimit
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        if let directoryOverride {
            try? FileManager.default.createDirectory(at: directoryOverride, withIntermediateDirectories: true)
            directory = directoryOverride
        } else if let base {
            let folder = base.appendingPathComponent("Vela/TabPreviews", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            directory = folder
        } else {
            directory = nil
        }
        pruneIfNeeded()
    }

    /// Memory-only lookup for immediate synchronous renders (such as lifted
    /// floating cards during drag), avoiding disk I/O on the main actor.
    func cachedImage(for tabId: String) -> UIImage? {
        cache.object(forKey: tabId as NSString)
    }

    func image(for tabId: String) -> UIImage? {
        if let cached = cache.object(forKey: tabId as NSString) { return cached }
        guard !pendingClear, !blockedReads.contains(tabId), let directory else { return nil }
        let url = directory.appendingPathComponent(Self.fileName(for: tabId))
        guard let image = UIImage(contentsOfFile: url.path) else { return nil }
        cache.setObject(image, forKey: tabId as NSString, cost: Self.estimatedByteCost(for: image))
        return image
    }

    /// The picture for a tab, read from disk off the main actor.
    ///
    /// The overview asks for one picture per card. `UIImage(contentsOfFile:)`
    /// is a synchronous file read and decode, and doing twenty of them in the
    /// same body pass is exactly the stutter the overview used to show when a
    /// session had grown past the live-view pool.
    func imageAsync(for tabId: String) async -> UIImage? {
        if let cached = cache.object(forKey: tabId as NSString) { return cached }
        guard !pendingClear, !blockedReads.contains(tabId), let directory else { return nil }
        let expected = revision(for: tabId)
        let url = directory.appendingPathComponent(Self.fileName(for: tabId))
        let image: UIImage? = await withCheckedContinuation { continuation in
            fileQueue.async { continuation.resume(returning: UIImage(contentsOfFile: url.path)) }
        }
        guard revision(for: tabId) == expected else { return nil }
        if let image {
            cache.setObject(image, forKey: tabId as NSString, cost: Self.estimatedByteCost(for: image))
        }
        return image
    }

    /// Synchronously stages a freshly captured image in memory so frame 0 of
    /// an overview Hero transition renders the exact current page without
    /// waiting on off-main JPEG encoding.
    func stageMemoryImage(_ image: UIImage, for tabId: String, expectedRevision: Revision? = nil) {
        let expected = expectedRevision ?? revision(for: tabId)
        guard revision(for: tabId) == expected else { return }
        cache.setObject(image, forKey: tabId as NSString, cost: Self.estimatedByteCost(for: image))
        blockedReads.remove(tabId)
    }

    /// Preparation runs off-main. Only a current revision may publish a result.
    /// Memory keeps a high-resolution image for crisp Hero zoom transitions,
    /// while disk stores a compact JPEG for restored cold tabs.
    /// File writes and deletions share a FIFO queue: a deletion cannot be overtaken
    /// by an earlier write that was already approved by the main actor.
    @discardableResult
    func store(_ image: UIImage, for tabId: String, persistToDisk: Bool = true,
               expectedRevision: Revision? = nil) -> Task<Void, Never> {
        let expected = expectedRevision ?? revision(for: tabId)
        return Task { [weak self] in
            guard self?.revision(for: tabId) == expected else { return }
            let prepared = await Task.detached(priority: .utility) {
                let memoryImage = Self.downscaled(image, maximumPixelEdge: Self.memoryMaximumPixelEdge)
                let diskData: Data? = persistToDisk
                    ? Self.downscaled(memoryImage, maximumPixelEdge: Self.diskMaximumPixelEdge)
                        .jpegData(compressionQuality: 0.72)
                    : nil
                let cost = Self.estimatedByteCost(for: memoryImage)
                return (memoryImage, diskData, cost)
            }.value
            guard let self, self.revision(for: tabId) == expected else { return }
            self.cache.setObject(prepared.0, forKey: tabId as NSString, cost: prepared.2)
            self.blockedReads.remove(tabId)
            guard persistToDisk, let data = prepared.1, let directory = self.directory else { return }
            let url = directory.appendingPathComponent(Self.fileName(for: tabId))
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                self.fileQueue.async {
                    try? data.write(to: url, options: .atomic)
                    continuation.resume()
                }
            }
        }
    }

    func remove(_ tabId: String) {
        tabRevisions[tabId] = UUID()
        blockedReads.insert(tabId)
        cache.removeObject(forKey: tabId as NSString)
        guard let directory else { return }
        let url = directory.appendingPathComponent(Self.fileName(for: tabId))
        fileQueue.async { try? FileManager.default.removeItem(at: url) }
    }

    func removeAll() {
        epoch = UUID()
        let clearedEpoch = epoch
        pendingClear = true
        blockedReads.removeAll()
        tabRevisions.removeAll()
        cache.removeAllObjects()
        guard let directory else { return }
        fileQueue.async {
            guard let files = try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
            ) else { return }
            for url in files { try? FileManager.default.removeItem(at: url) }
            Task { @MainActor [weak self] in
                guard let self, self.epoch == clearedEpoch else { return }
                self.pendingClear = false
            }
        }
    }

    /// A synchronization boundary for lifecycle tests and orderly cleanup.
    func flushFileOperations() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            fileQueue.async { continuation.resume() }
        }
    }

    /// Keeps the folder from growing without bound across sessions. The newest
    /// files are the ones a restored session is most likely to name.
    private func pruneIfNeeded() {
        guard let directory,
              let files = try? FileManager.default.contentsOfDirectory(
                  at: directory,
                  includingPropertiesForKeys: [.contentModificationDateKey],
                  options: [.skipsHiddenFiles]
              ),
              files.count > Self.maximumFiles else { return }
        let ordered = files.sorted { left, right in
            let leftDate = (try? left.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            let rightDate = (try? right.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            return leftDate > rightDate
        }
        for url in ordered.dropFirst(Self.maximumFiles) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Tab ids are UUID strings; anything else is rewritten so an id can never
    /// escape the folder.
    private static func fileName(for tabId: String) -> String {
        let safe = tabId.map { character -> Character in
            character.isLetter || character.isNumber || character == "-" || character == "_"
                ? character
                : "_"
        }
        return String(safe) + ".jpg"
    }

    nonisolated static func estimatedByteCost(for image: UIImage) -> Int {
        let pixelWidth = max(1, Int((image.size.width * image.scale).rounded()))
        let pixelHeight = max(1, Int((image.size.height * image.scale).rounded()))
        return pixelWidth * pixelHeight * 4
    }

    nonisolated static func downscaled(_ image: UIImage, maximumPixelEdge: CGFloat) -> UIImage {
        let pixelWidth = image.size.width * image.scale
        let pixelHeight = image.size.height * image.scale
        let longEdge = max(pixelWidth, pixelHeight)
        guard longEdge > maximumPixelEdge, longEdge > 0 else { return image }
        let ratio = maximumPixelEdge / longEdge
        let size = CGSize(
            width: max(1, (pixelWidth * ratio).rounded()),
            height: max(1, (pixelHeight * ratio).rounded())
        )
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
