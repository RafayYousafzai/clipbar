import CryptoKit
import Foundation

public enum TextMetadataDetector {
    public static func sha256Hex(of data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func sha256Hex(of string: String) -> String {
        sha256Hex(of: Data(string.utf8))
    }

    public static func detectURL(in text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains(where: { $0.isWhitespace || $0.isNewline }),
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = url.host,
              host.contains(".") else {
            return nil
        }
        return trimmed
    }

    public static func detectHexColor(in text: String) -> ParsedRGBColor? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("#") else { return nil }
        let hexBody = String(trimmed.dropFirst())

        let expanded: String
        switch hexBody.count {
        case 3:
            expanded = hexBody.map { "\($0)\($0)" }.joined()
        case 6:
            expanded = hexBody
        case 8:
            expanded = String(hexBody.prefix(6))
        default:
            return nil
        }

        guard expanded.allSatisfy(\.isHexDigit),
              let value = UInt64(expanded, radix: 16) else {
            return nil
        }

        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        return ParsedRGBColor(hex: "#\(expanded.uppercased())", red: r, green: g, blue: b)
    }

    public static func characterAndLineSummary(for text: String) -> String {
        let charCount = text.count
        var lineCount = 1
        for ch in text where ch == "\n" {
            lineCount += 1
        }
        if lineCount > 1 {
            return "\(lineCount) lines • \(charCount) chars"
        }
        return "\(charCount) \(charCount == 1 ? "char" : "chars")"
    }
}
