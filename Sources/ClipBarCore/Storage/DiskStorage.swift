import AppKit
import Foundation
import ImageIO

public final class DiskStorage: @unchecked Sendable {
    public let baseDirectoryURL: URL
    public let blobsDirectoryURL: URL
    public let metadataFileURL: URL

    private let ioQueue = DispatchQueue(label: "com.rafay.clipbar.disk", qos: .utility)
    private let thumbnailCache = NSCache<NSString, NSImage>()
    private let fileManager = FileManager.default

    public init(baseDirectoryURL: URL? = nil) {
        if let customURL = baseDirectoryURL {
            self.baseDirectoryURL = customURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
            self.baseDirectoryURL = appSupport.appendingPathComponent("ClipBar", isDirectory: true)
        }
        self.blobsDirectoryURL = self.baseDirectoryURL.appendingPathComponent("blobs", isDirectory: true)
        self.metadataFileURL = self.baseDirectoryURL.appendingPathComponent("items.json", isDirectory: false)

        // Bounded by memory, not just count: decoded thumbnails are w × h × 4 bytes.
        thumbnailCache.countLimit = 120
        thumbnailCache.totalCostLimit = 6 * 1024 * 1024
        ensureDirectoriesExist()
    }

    private func ensureDirectoriesExist() {
        try? fileManager.createDirectory(at: baseDirectoryURL, withIntermediateDirectories: true)
        try? fileManager.createDirectory(at: blobsDirectoryURL, withIntermediateDirectories: true)
    }

    // MARK: - Metadata Persistence

    public func loadItemsSynchronously() -> [ClipboardItem] {
        ioQueue.sync {
            guard let data = try? Data(contentsOf: metadataFileURL) else {
                return []
            }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            do {
                return try decoder.decode([ClipboardItem].self, from: data)
            } catch {
                // Keep the unreadable file: the next save would otherwise replace the whole history.
                let kept = baseDirectoryURL.appendingPathComponent("items-unreadable-\(Int(Date().timeIntervalSince1970)).json")
                try? fileManager.moveItem(at: metadataFileURL, to: kept)
                NSLog("ClipBar: couldn't read the history, kept it as \(kept.lastPathComponent)")
                return []
            }
        }
    }

    public func saveItemsAsync(_ items: [ClipboardItem]) {
        ioQueue.async { [weak self] in
            self?.writeItemsToDisk(items)
        }
    }

    public func saveItemsSynchronously(_ items: [ClipboardItem]) {
        ioQueue.sync {
            writeItemsToDisk(items)
        }
    }

    private func writeItemsToDisk(_ items: [ClipboardItem]) {
        ensureDirectoriesExist()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(items) else { return }
        try? data.write(to: metadataFileURL, options: .atomic)
    }

    // MARK: - Blob Management

    public func blobURL(for fileName: String) -> URL {
        blobsDirectoryURL.appendingPathComponent(fileName, isDirectory: false)
    }

    /// Returns `false` if the data couldn't be saved (a full disk, for example).
    @discardableResult
    public func writeBlobSynchronously(_ data: Data, fileName: String) -> Bool {
        ioQueue.sync {
            ensureDirectoriesExist()
            let targetURL = blobsDirectoryURL.appendingPathComponent(fileName, isDirectory: false)
            return (try? data.write(to: targetURL, options: .atomic)) != nil
        }
    }

    public func writeBlobAsync(_ data: Data, fileName: String) {
        ioQueue.async { [weak self] in
            guard let self else { return }
            self.ensureDirectoriesExist()
            let targetURL = self.blobsDirectoryURL.appendingPathComponent(fileName, isDirectory: false)
            try? data.write(to: targetURL, options: .atomic)
        }
    }

    public func readBlobData(fileName: String) -> Data? {
        let targetURL = blobsDirectoryURL.appendingPathComponent(fileName, isDirectory: false)
        return try? Data(contentsOf: targetURL)
    }

    public func deleteBlob(fileName: String) {
        ioQueue.async { [weak self] in
            guard let self else { return }
            let targetURL = self.blobsDirectoryURL.appendingPathComponent(fileName, isDirectory: false)
            try? self.fileManager.removeItem(at: targetURL)
        }
    }

    public func pruneOrphanBlobsSynchronously(keeping validFileNames: Set<String>) {
        ioQueue.sync {
            pruneOrphansInternal(keeping: validFileNames)
        }
    }

    public func pruneOrphanBlobsAsync(keeping validFileNames: Set<String>) {
        ioQueue.async { [weak self] in
            self?.pruneOrphansInternal(keeping: validFileNames)
        }
    }

    private func pruneOrphansInternal(keeping validFileNames: Set<String>) {
        guard let urls = try? fileManager.contentsOfDirectory(
            at: blobsDirectoryURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return }

        for url in urls {
            let name = url.lastPathComponent
            if !validFileNames.contains(name) {
                try? fileManager.removeItem(at: url)
            }
        }
    }

    // MARK: - Fast Image Encoding & Thumbnails

    public static func normalizeToPNG(from rawImageData: Data) -> (pngData: Data, width: Int, height: Int)? {
        let isAlreadyPNG: Bool = {
            guard rawImageData.count >= 8 else { return false }
            let header = [UInt8](rawImageData.prefix(8))
            return header == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        }()

        if isAlreadyPNG,
           let source = CGImageSourceCreateWithData(rawImageData as CFData, nil),
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let w = props[kCGImagePropertyPixelWidth] as? Int,
           let h = props[kCGImagePropertyPixelHeight] as? Int,
           w > 0, h > 0 {
            return (rawImageData, w, h)
        }

        guard let bitmap = NSBitmapImageRep(data: rawImageData),
              bitmap.pixelsWide > 0,
              bitmap.pixelsHigh > 0,
              let encodedPNG = bitmap.representation(using: .png, properties: [:]) else {
            return nil
        }
        return (encodedPNG, bitmap.pixelsWide, bitmap.pixelsHigh)
    }

    /// Synchronous: cached thumbnail, or decode now on the calling thread.
    /// `cache: false` for one-off large previews so they don't evict every row thumbnail.
    public func thumbnailImage(for item: ClipboardItem, maxPixelSize: Int = 360, cache: Bool = true) -> NSImage? {
        if let cached = cachedThumbnail(for: item, maxPixelSize: maxPixelSize) { return cached }
        guard let cgThumb = decodeThumbnail(for: item, maxPixelSize: maxPixelSize) else { return nil }
        let nsImage = NSImage(cgImage: cgThumb, size: NSSize(width: cgThumb.width, height: cgThumb.height))
        if cache { storeThumbnail(nsImage, cgImage: cgThumb, for: item, maxPixelSize: maxPixelSize) }
        return nsImage
    }

    public func cachedThumbnail(for item: ClipboardItem, maxPixelSize: Int) -> NSImage? {
        thumbnailCache.object(forKey: Self.cacheKey(item, maxPixelSize))
    }

    public func storeThumbnail(_ image: NSImage, cgImage: CGImage, for item: ClipboardItem, maxPixelSize: Int) {
        thumbnailCache.setObject(image, forKey: Self.cacheKey(item, maxPixelSize), cost: cgImage.width * cgImage.height * 4)
    }

    private static func cacheKey(_ item: ClipboardItem, _ size: Int) -> NSString {
        "\(item.id.uuidString)-\(size)" as NSString
    }

    /// Decodes a thumbnail with ImageIO. Thread-safe; call it off the main thread.
    public func decodeThumbnail(for item: ClipboardItem, maxPixelSize: Int) -> CGImage? {
        let sourceURL: URL?
        switch item.kind {
        case .image:
            if let fileName = item.imageBlobFileName {
                sourceURL = blobURL(for: fileName)
            } else {
                sourceURL = nil
            }
        case .file:
            if let firstPath = item.filePaths?.first, Self.isImageFilePath(firstPath) {
                sourceURL = URL(fileURLWithPath: firstPath)
            } else {
                sourceURL = nil
            }
        case .text:
            sourceURL = nil
        }

        guard let url = sourceURL,
              let imageSource = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return nil
        }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]

        return CGImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary)
    }

    public static func isImageFilePath(_ path: String) -> Bool {
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        return ["png", "jpg", "jpeg", "webp", "heic", "gif", "tiff", "bmp"].contains(ext)
    }
}
