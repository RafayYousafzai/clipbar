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

@MainActor
public final class PasteboardMonitor {
    private let pasteboard: NSPasteboard
    private var lastChangeCount: Int
    private var timer: Timer?

    public var isPausedProvider: (() -> Bool)?
    public var onCapture: ((CapturedPasteboardPayload) -> Void)?
    public var onExternalUncapturedChange: (() -> Void)?

    public init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
        self.lastChangeCount = pasteboard.changeCount
    }

    public func start(interval: TimeInterval = 0.35) {
        stop()
        lastChangeCount = pasteboard.changeCount

        let createdTimer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.pollIfNeeded()
            }
        }
        createdTimer.tolerance = 0.08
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
        let bundleID = frontApp?.bundleIdentifier
        let appName = frontApp?.localizedName

        if let payload = Self.extractPayload(
            from: pasteboard,
            sourceAppBundleID: bundleID,
            sourceAppName: appName
        ) {
            onCapture?(payload)
        } else {
            let types = pasteboard.types ?? []
            if !types.contains(PasteboardPrivacyFilter.selfWriteMarkerType) {
                onExternalUncapturedChange?()
            }
        }
    }

    public static func extractPayload(
        from pasteboard: NSPasteboard,
        sourceAppBundleID: String?,
        sourceAppName: String?
    ) -> CapturedPasteboardPayload? {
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

        // 1. Finder / local file copies:
        // Only capture single image files (.png, .jpg, .webp, etc.) as real images.
        // Ignore all other Finder files/folders (.mp4, .pdf, .zip, folders) completely so we don't
        // pollute ClipBar or fall through to Finder's generic icon .tiff / filename .string.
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
                   DiskStorage.isImageFilePath(singleURL.path),
                   let rawData = try? Data(contentsOf: singleURL),
                   let normalized = DiskStorage.normalizeToPNG(from: rawData) {
                    let hash = TextMetadataDetector.sha256Hex(of: normalized.pngData)
                    return CapturedPasteboardPayload(
                        contentHash: hash,
                        body: .image(
                            pngData: normalized.pngData,
                            width: normalized.width,
                            height: normalized.height
                        ),
                        sourceAppBundleID: sourceAppBundleID,
                        sourceAppName: sourceAppName
                    )
                }
            }
            return nil
        }

        let plainString = pasteboard.string(forType: .string)
        let rtfData = pasteboard.data(forType: .rtf)

        // 2. Screenshots & copied images (.png preferred, fallback .tiff)
        // If both rich text (.rtf) and plain text (.string) exist (e.g. spreadsheet cells), prefer text.
        let rawImageData = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff)
        let hasRichTextDocumentCopy = (plainString != nil && !(plainString?.isEmpty ?? true) && rtfData != nil)
        if let rawImageData, !hasRichTextDocumentCopy {
            if let normalized = DiskStorage.normalizeToPNG(from: rawImageData) {
                let hash = TextMetadataDetector.sha256Hex(of: normalized.pngData)
                return CapturedPasteboardPayload(
                    contentHash: hash,
                    body: .image(
                        pngData: normalized.pngData,
                        width: normalized.width,
                        height: normalized.height
                    ),
                    sourceAppBundleID: sourceAppBundleID,
                    sourceAppName: sourceAppName
                )
            }
        }

        // 3. Plain / Rich text messages & code snippets
        if let plainString {
            let trimmed = plainString.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let hash = TextMetadataDetector.sha256Hex(of: plainString)
            let url = TextMetadataDetector.detectURL(in: plainString)
            let color = TextMetadataDetector.detectHexColor(in: plainString)
            return CapturedPasteboardPayload(
                contentHash: hash,
                body: .text(
                    plain: plainString,
                    rtfData: rtfData,
                    detectedURL: url,
                    detectedColor: color
                ),
                sourceAppBundleID: sourceAppBundleID,
                sourceAppName: sourceAppName
            )
        }

        return nil
    }
}
