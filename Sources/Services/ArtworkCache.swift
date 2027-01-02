import CryptoKit
import Foundation
import ImageIO
import UIKit

final class ArtworkCache: @unchecked Sendable {
    static let shared = ArtworkCache()

    private struct InFlightEntry {
        let id: UUID
        let task: Task<UIImage?, Never>
    }

    private let memoryCache = NSCache<NSString, UIImage>()
    private let cacheDirectory: URL
    private let session: URLSession
    private let lock = NSLock()
    private var inFlightTasks: [String: InFlightEntry] = [:]
    private var cacheGeneration: Int = 0

    private init() {
        memoryCache.countLimit = 360
        memoryCache.totalCostLimit = 140 * 1024 * 1024

        let baseDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.cacheDirectory = baseDir.appendingPathComponent("CineHubArtwork", isDirectory: true)
        try? FileManager.default.createDirectory(at: self.cacheDirectory, withIntermediateDirectories: true)

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        config.httpMaximumConnectionsPerHost = 8
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: config)
    }

    func cachedMemoryImage(for urlString: String, maxPixelSize: Int = 640) -> UIImage? {
        guard let normalized = normalizedURLString(urlString) else { return nil }
        let key = cacheKey(for: normalized, maxPixelSize: maxPixelSize)
        return memoryCache.object(forKey: key as NSString)
    }

    func image(for urlString: String, maxPixelSize: Int = 640) async -> UIImage? {
        guard let normalized = normalizedURLString(urlString),
              let url = URL(string: normalized),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }

        let effectiveMaxPixel = max(1, maxPixelSize)
        let key = cacheKey(for: normalized, maxPixelSize: effectiveMaxPixel)

        if let cached = memoryCache.object(forKey: key as NSString) {
            return cached
        }

        let task = startOrJoinTask(key: key, url: url, maxPixelSize: effectiveMaxPixel)
        return await task.value
    }

    private func startOrJoinTask(key: String, url: URL, maxPixelSize: Int) -> Task<UIImage?, Never> {
        lock.lock()
        defer { lock.unlock() }
        if let existing = inFlightTasks[key] {
            return existing.task
        }
        let entryID = UUID()
        let startGeneration = cacheGeneration
        let diskURL = self.diskURL(forKey: key)
        let createdTask = Task.detached(priority: .userInitiated) { [weak self] () -> UIImage? in
            guard let self else { return nil }
            defer {
                self.removeInFlight(key: key, entryID: entryID)
            }

            // Check disk cache off the main thread
            if FileManager.default.fileExists(atPath: diskURL.path),
               let diskData = try? Data(contentsOf: diskURL, options: .mappedIfSafe) {
                if let decoded = Self.downsample(data: diskData, maxPixelSize: maxPixelSize) {
                    self.storeInMemoryIfCurrent(decoded, forKey: key, generation: startGeneration)
                    return decoded
                } else {
                    try? FileManager.default.removeItem(at: diskURL)
                }
            }

            // Fetch from network
            guard let (data, response) = try? await self.session.data(from: url),
                  !data.isEmpty else {
                return nil
            }
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return nil
            }

            guard let decoded = Self.downsample(data: data, maxPixelSize: maxPixelSize) else {
                return nil
            }

            // Persist raw bytes & cache downsampled image unless cleared while in flight
            if self.isGenerationCurrent(startGeneration) {
                try? FileManager.default.createDirectory(at: self.cacheDirectory, withIntermediateDirectories: true)
                try? data.write(to: diskURL, options: .atomic)
                self.storeInMemoryIfCurrent(decoded, forKey: key, generation: startGeneration)
            }

            return decoded
        }
        inFlightTasks[key] = InFlightEntry(id: entryID, task: createdTask)
        return createdTask
    }

    static func diskCacheSizeBytes() async -> Int64 {
        let dir = shared.cacheDirectory
        return await Task.detached(priority: .utility) { () -> Int64 in
            let fm = FileManager.default
            guard let enumerator = fm.enumerator(
                at: dir,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            ) else {
                return 0
            }

            var total: Int64 = 0
            for case let fileURL as URL in enumerator {
                guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                      values.isRegularFile == true,
                      let size = values.fileSize else {
                    continue
                }
                total += Int64(size)
            }
            return total
        }.value
    }

    static func clearAll() async {
        let cache = shared
        let tasksToCancel = cache.drainInFlightAndBumpGeneration()
        for task in tasksToCancel {
            task.cancel()
        }
        cache.memoryCache.removeAllObjects()

        let dir = cache.cacheDirectory
        await Task.detached(priority: .utility) {
            let fm = FileManager.default
            if fm.fileExists(atPath: dir.path) {
                try? fm.removeItem(at: dir)
            }
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }.value
    }

    private func drainInFlightAndBumpGeneration() -> [Task<UIImage?, Never>] {
        lock.lock()
        defer { lock.unlock() }
        cacheGeneration += 1
        let tasks = inFlightTasks.values.map(\.task)
        inFlightTasks.removeAll()
        return tasks
    }

    // MARK: - Helpers

    private func normalizedURLString(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func cacheKey(for urlString: String, maxPixelSize: Int) -> String {
        let input = "\(max(1, maxPixelSize))|\(urlString)"
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func diskURL(forKey key: String) -> URL {
        cacheDirectory.appendingPathComponent(key, isDirectory: false)
    }

    private func removeInFlight(key: String, entryID: UUID) {
        lock.lock()
        if inFlightTasks[key]?.id == entryID {
            inFlightTasks.removeValue(forKey: key)
        }
        lock.unlock()
    }

    private func isGenerationCurrent(_ generation: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return cacheGeneration == generation
    }

    private func storeInMemoryIfCurrent(_ image: UIImage, forKey key: String, generation: Int) {
        lock.lock()
        let current = (cacheGeneration == generation)
        lock.unlock()
        guard current else { return }
        memoryCache.setObject(image, forKey: key as NSString, cost: Self.imageCost(image))
    }

    private static func imageCost(_ image: UIImage) -> Int {
        if let cgImage = image.cgImage {
            return max(1, cgImage.bytesPerRow * cgImage.height)
        }
        let scale = image.scale
        return max(1, Int(image.size.width * scale * image.size.height * scale * 4))
    }

    private static func downsample(data: Data, maxPixelSize: Int) -> UIImage? {
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        if let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) {
            let thumbnailOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(1, maxPixelSize)
            ]
            if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) {
                return UIImage(cgImage: cgImage)
            }
        }
        return UIImage(data: data)
    }
}
