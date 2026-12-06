import Foundation

public enum ClipboardItemKind: String, Codable, Sendable {
    case text
    case image
    case file
}

public enum ClipboardFilter: String, CaseIterable, Sendable {
    case all = "All"
    case text = "Text"
    case images = "Images"
    case pinned = "Pinned"
}

public struct ParsedRGBColor: Codable, Equatable, Sendable {
    public let hex: String
    public let red: Double
    public let green: Double
    public let blue: Double

    public init(hex: String, red: Double, green: Double, blue: Double) {
        self.hex = hex
        self.red = red
        self.green = green
        self.blue = blue
    }
}

public struct ClipboardItem: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let contentHash: String
    public let kind: ClipboardItemKind
    public var createdAt: Date
    public var isPinned: Bool

    // Text payload
    public var textContent: String?
    public var rtfBlobFileName: String?
    public var detectedURL: String?
    public var detectedColor: ParsedRGBColor?

    // Image payload
    public var imageBlobFileName: String?
    public var imagePixelWidth: Int?
    public var imagePixelHeight: Int?
    public var imageByteSize: Int?

    // File payload
    public var filePaths: [String]?

    // Source application metadata
    public var sourceAppBundleID: String?
    public var sourceAppName: String?

    public init(
        id: UUID = UUID(),
        contentHash: String,
        kind: ClipboardItemKind,
        createdAt: Date = Date(),
        isPinned: Bool = false,
        textContent: String? = nil,
        rtfBlobFileName: String? = nil,
        detectedURL: String? = nil,
        detectedColor: ParsedRGBColor? = nil,
        imageBlobFileName: String? = nil,
        imagePixelWidth: Int? = nil,
        imagePixelHeight: Int? = nil,
        imageByteSize: Int? = nil,
        filePaths: [String]? = nil,
        sourceAppBundleID: String? = nil,
        sourceAppName: String? = nil
    ) {
        self.id = id
        self.contentHash = contentHash
        self.kind = kind
        self.createdAt = createdAt
        self.isPinned = isPinned
        self.textContent = textContent
        self.rtfBlobFileName = rtfBlobFileName
        self.detectedURL = detectedURL
        self.detectedColor = detectedColor
        self.imageBlobFileName = imageBlobFileName
        self.imagePixelWidth = imagePixelWidth
        self.imagePixelHeight = imagePixelHeight
        self.imageByteSize = imageByteSize
        self.filePaths = filePaths
        self.sourceAppBundleID = sourceAppBundleID
        self.sourceAppName = sourceAppName
    }

    public var primaryDisplayTitle: String {
        switch kind {
        case .text:
            return (textContent ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        case .image:
            if let w = imagePixelWidth, let h = imagePixelHeight {
                return "Image \(w)×\(h)"
            }
            return "Copied Image"
        case .file:
            guard let paths = filePaths, let first = paths.first else { return "Copied File" }
            let firstName = URL(fileURLWithPath: first).lastPathComponent
            if paths.count > 1 {
                return "\(firstName) +\(paths.count - 1) more"
            }
            return firstName
        }
    }

    public var subtitleSummary: String {
        switch kind {
        case .text:
            return TextMetadataDetector.characterAndLineSummary(for: textContent ?? "")
        case .image:
            var parts: [String] = []
            if let w = imagePixelWidth, let h = imagePixelHeight {
                parts.append("\(w) × \(h) px")
            }
            if let bytes = imageByteSize {
                parts.append(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
            }
            return parts.isEmpty ? "PNG Image" : parts.joined(separator: " • ")
        case .file:
            guard let paths = filePaths, let first = paths.first else { return "Finder Item" }
            if paths.count > 1 {
                return "\(paths.count) files copied"
            }
            return (first as NSString).abbreviatingWithTildeInPath
        }
    }

    public func matchesSearch(_ query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let q = trimmed.lowercased()

        if let text = textContent?.lowercased(), text.contains(q) { return true }
        if let app = sourceAppName?.lowercased(), app.contains(q) { return true }
        if let url = detectedURL?.lowercased(), url.contains(q) { return true }
        if let color = detectedColor?.hex.lowercased(), color.contains(q) { return true }
        if let paths = filePaths, paths.contains(where: { $0.lowercased().contains(q) }) { return true }
        if kind == .image && ("image".contains(q) || "screenshot".contains(q) || subtitleSummary.lowercased().contains(q)) {
            return true
        }
        return false
    }
}
