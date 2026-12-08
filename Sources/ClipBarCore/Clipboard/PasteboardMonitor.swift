import AppKit
import Foundation

public struct CapturedPasteboardPayload: Sendable {
    public enum PayloadBody: Sendable {
        case text(plain: String, rtfData: Data?, detectedURL: String?, detectedColor: ParsedRGBColor?)
        case image(pngData: Data, width: Int, height: Int)
        case files(paths: [String])
    }

    public let contentHash: String
    public let body: PayloadBody
    public let sourceAppBundleID: String?
    public let sourceAppName: String?
}

/// What `readRaw` found: a finished payload (text is cheap), or image bytes that still
/// need decoding, PNG normalization and hashing — work that must stay off the main thread.
enum RawCapture {
    case ready(CapturedPasteboardPayload)
    case imageData(Data, sourceAppBundleID: String?, sourceAppName: String?)
    case imageFile(URL, sourceAppBundleID: String?, sourceAppName: String?)
}

@MainActor
public final class PasteboardMonitor {
    private let pasteboard: NSPasteboard
    private var lastChangeCount: Int
    private var timer: Timer?
    /// Image captures finish in order, one after another, off the main thread.
    private var imageChain: Task<Void, Never>?

    public var isPausedProvider: (() -> Bool)?
    public var onCapture: ((CapturedPasteboardPayload) -> Void)?
    public var onExternalUncapturedChange: (() -> Void)?

    public init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
        self.lastChangeCount = pasteboard.changeCount
    }

    public var isRunning: Bool { timer != nil }

    public func start(interval: TimeInterval = 0.35) {
        stop()
        lastChangeCount = pasteboard.changeCount

        let createdTimer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.pollIfNeeded()
            }
        }
        // Generous tolerance lets macOS coalesce this wake-up with others.
        createdTimer.tolerance = interval * 0.4
        RunLoop.main.add(createdTimer, forMode: .common)
        self.timer = createdTimer
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    public func syncChangeCount() {
        lastChangeCount = pasteboard.changeCount
    }

    public func pollIfNeeded() {
        let currentCount = pasteboard.changeCount
        guard currentCount != lastChangeCount else { return }
        lastChangeCount = currentCount

        if isPausedProvider?() == true {
            return
        }

        let frontApp = NSWorkspace.shared.frontmostApplication
        switch Self.readRaw(
            from: pasteboard,
            sourceAppBundleID: frontApp?.bundleIdentifier,
            sourceAppName: frontApp?.localizedName
        ) {
        case .ready(let payload):
            onCapture?(payload)
        case .some(let raw):
            let previous = imageChain
            imageChain = Task { [weak self] in
                await previous?.value
                let payload = await Task.detached(priority: .utility) { Self.finish(raw) }.value
                guard let self, let payload else { return }
                self.onCapture?(payload)
            }
        case nil:
            let types = pasteboard.types ?? []
            if !types.contains(PasteboardPrivacyFilter.selfWriteMarkerType) {
                onExternalUncapturedChange?()
            }
        }
    }

    /// Synchronous capture (decodes images on the calling thread). Used by tests.
    public static func extractPayload(
        from pasteboard: NSPasteboard,
        sourceAppBundleID: String?,
        sourceAppName: String?
    ) -> CapturedPasteboardPayload? {
        guard let raw = readRaw(from: pasteboard, sourceAppBundleID: sourceAppBundleID, sourceAppName: sourceAppName) else {
            return nil
        }
        return finish(raw)
    }

    /// Turns raw image bytes into a normalized PNG payload. Pure and thread-safe.
    nonisolated static func finish(_ raw: RawCapture) -> CapturedPasteboardPayload? {
        let data: Data?, bundle: String?, name: String?
        switch raw {
        case .ready(let payload):
            return payload
        case .imageData(let d, let b, let n):
            (data, bundle, name) = (d, b, n)
        case .imageFile(let url, let b, let n):
            (data, bundle, name) = (try? Data(contentsOf: url), b, n)
        }
        guard let data, let normalized = DiskStorage.normalizeToPNG(from: data) else { return nil }
        return CapturedPasteboardPayload(
            contentHash: TextMetadataDetector.sha256Hex(of: normalized.pngData),
            body: .image(pngData: normalized.pngData, width: normalized.width, height: normalized.height),
            sourceAppBundleID: bundle,
            sourceAppName: name
        )
    }

    /// Reads only what is needed from the pasteboard; never decodes images.
    static func readRaw(
        from pasteboard: NSPasteboard,
        sourceAppBundleID: String?,
        sourceAppName: String?
    ) -> RawCapture? {
        var collectedTypes: [NSPasteboard.PasteboardType] = pasteboard.types ?? []
        if let items = pasteboard.pasteboardItems {
            for item in items {
                collectedTypes.append(contentsOf: item.types)
            }
        }

        let decision = PasteboardPrivacyFilter.evaluate(
            types: collectedTypes,
            sourceBundleID: sourceAppBundleID
        )
        guard decision == .allow else { return nil }

        // 1. Finder / local file copies: only single image files count; other files and folders are ignored
        //    (so we never fall through to Finder's generic icon .tiff or filename .string).
        if collectedTypes.contains(.fileURL) || collectedTypes.contains(.init("NSFilenamesPboardType")) {
            if let urls = pasteboard.readObjects(
                forClasses: [NSURL.self],
                options: [.urlReadingFileURLsOnly: true]
            ) as? [URL],
               urls.count == 1,
               let singleURL = urls.first {
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: singleURL.path, isDirectory: &isDir),
                   !isDir.boolValue,
                   DiskStorage.isImageFilePath(singleURL.path) {
                    return .imageFile(singleURL, sourceAppBundleID: sourceAppBundleID, sourceAppName: sourceAppName)
                }
            }
            return nil
        }

        // 2. Rich text documents (e.g. spreadsheet cells, Pages) carry a preview image too; prefer the text,
        //    and decide that from the type list so the (possibly large) image is never even requested.
        let hasText = collectedTypes.contains(.string)
        let hasRichText = hasText && collectedTypes.contains(.rtf)
        if !hasRichText, collectedTypes.contains(.png) || collectedTypes.contains(.tiff) {
            if let rawImageData = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff) {
                return .imageData(rawImageData, sourceAppBundleID: sourceAppBundleID, sourceAppName: sourceAppName)
            }
        }

        // 3. Plain / rich text messages & code snippets
        guard let plainString = pasteboard.string(forType: .string),
              plainString.contains(where: { !$0.isWhitespace }) else { return nil }
        let rtfData = hasRichText ? pasteboard.data(forType: .rtf) : nil
        return .ready(CapturedPasteboardPayload(
            contentHash: TextMetadataDetector.sha256Hex(of: plainString),
            body: .text(
                plain: plainString,
                rtfData: rtfData,
                detectedURL: TextMetadataDetector.detectURL(in: plainString),
                detectedColor: TextMetadataDetector.detectHexColor(in: plainString)
            ),
            sourceAppBundleID: sourceAppBundleID,
            sourceAppName: sourceAppName
        ))
    }
}
