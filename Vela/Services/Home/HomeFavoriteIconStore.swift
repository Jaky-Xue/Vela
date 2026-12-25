//
//  HomeFavoriteIconStore.swift
//  Vela
//
//  Persistent disk + memory cache for homepage favorite icons.
//
//  Once a homepage favorite's icon is fetched and trimmed for the first time,
//  it is stored under Application Support so subsequent launches and tab
//  switches render the cached artwork immediately without network requests or
//  placeholder flashes. Icons are invalidated only when explicitly refreshed,
//  when a favorite's URL changes, or when the favorite is removed.
//

import CryptoKit
import Foundation
import UIKit

public final class HomeFavoriteIconStore: @unchecked Sendable {
    public struct CachedIcon: @unchecked Sendable {
        public let image: UIImage
        public let hasOpaqueCanvas: Bool
    }

    private final class Box: NSObject {
        let icon: CachedIcon
        init(_ icon: CachedIcon) {
            self.icon = icon
        }
    }

    public static let shared = HomeFavoriteIconStore()

    private let directory: URL
    private let memoryCache = NSCache<NSString, Box>()
    private let lock = NSLock()
    /// Keys confirmed absent (or freshly invalidated) so a lookup does not
    /// touch the filesystem repeatedly or race an async file deletion.
    private var missingKeys: Set<String> = []
    private let ioQueue = DispatchQueue(label: "org.vela.browser.home-favorite-icons", qos: .utility)

    public init(directory: URL? = nil) {
        if let directory {
            self.directory = directory
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.directory = base
                .appendingPathComponent("Vela", isDirectory: true)
                .appendingPathComponent("HomeFavoriteIcons", isDirectory: true)
        }
        memoryCache.countLimit = 256
    }

    /// Memory-only cache lookup for SwiftUI view initialization (zero disk I/O).
    public func memoryCachedIcon(forKey key: String) -> CachedIcon? {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let fileKey = Self.hashedKey(trimmed)
        return memoryCache.object(forKey: fileKey as NSString)?.icon
    }

    /// Loads a cached icon from memory immediately or from disk off the main thread.
    public func loadCachedIconAsync(forKey key: String) async -> CachedIcon? {
        if let memory = memoryCachedIcon(forKey: key) {
            return memory
        }
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let fileKey = Self.hashedKey(trimmed)
        lock.lock()
        let isKnownMissing = missingKeys.contains(fileKey)
        lock.unlock()
        if isKnownMissing {
            return nil
        }
        return await withCheckedContinuation { continuation in
            ioQueue.async { [weak self] in
                let result = self?.cachedIcon(forKey: trimmed)
                continuation.resume(returning: result)
            }
        }
    }

    /// Prewarms memory cache for homepage favorite icons off the main thread.
    public func prewarm(keys: [String]) {
        guard !keys.isEmpty else { return }
        ioQueue.async { [weak self] in
            guard let self else { return }
            for key in keys {
                _ = self.cachedIcon(forKey: key)
            }
        }
    }

    /// Synchronously returns a cached icon from memory or disk if available.
    public func cachedIcon(forKey key: String) -> CachedIcon? {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let fileKey = Self.hashedKey(trimmed)
        let nsKey = fileKey as NSString

        if let box = memoryCache.object(forKey: nsKey) {
            return box.icon
        }

        lock.lock()
        let isKnownMissing = missingKeys.contains(fileKey)
        lock.unlock()
        if isKnownMissing {
            return nil
        }

        let url = fileURL(forHashedKey: fileKey)
        guard let data = try? Data(contentsOf: url),
              let image = UIImage(data: data) else {
            lock.lock()
            missingKeys.insert(fileKey)
            lock.unlock()
            return nil
        }

        let icon = CachedIcon(
            image: image,
            hasOpaqueCanvas: SiteIconView.isOpaqueCanvas(image)
        )
        memoryCache.setObject(Box(icon), forKey: nsKey)
        return icon
    }

    /// Saves a decoded and prepared icon into memory and persists it as PNG on disk.
    public func save(_ image: UIImage, hasOpaqueCanvas: Bool, forKey key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let fileKey = Self.hashedKey(trimmed)
        let nsKey = fileKey as NSString

        let icon = CachedIcon(image: image, hasOpaqueCanvas: hasOpaqueCanvas)
        memoryCache.setObject(Box(icon), forKey: nsKey)
        lock.lock()
        missingKeys.remove(fileKey)
        lock.unlock()

        let targetURL = fileURL(forHashedKey: fileKey)
        let dir = directory
        ioQueue.async {
            guard let pngData = image.pngData() else { return }
            let fm = FileManager.default
            if !fm.fileExists(atPath: dir.path) {
                try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            try? pngData.write(to: targetURL, options: .atomic)
        }
    }

    /// Immediately invalidates a cached icon in memory and deletes its disk file.
    public func remove(forKey key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let fileKey = Self.hashedKey(trimmed)
        let nsKey = fileKey as NSString

        memoryCache.removeObject(forKey: nsKey)
        lock.lock()
        missingKeys.insert(fileKey)
        lock.unlock()

        let targetURL = fileURL(forHashedKey: fileKey)
        ioQueue.async {
            try? FileManager.default.removeItem(at: targetURL)
        }
    }

    /// Flushes pending disk writes/deletes. Useful in unit tests.
    public func flush() {
        ioQueue.sync {}
    }

    private func fileURL(forHashedKey fileKey: String) -> URL {
        directory.appendingPathComponent("\(fileKey).png", isDirectory: false)
    }

    private static func hashedKey(_ key: String) -> String {
        let digest = SHA256.hash(data: Data(key.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
