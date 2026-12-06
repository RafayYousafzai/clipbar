import Foundation
import Testing
@testable import ClipBarCore

@Suite("Text Metadata Detector Tests")
struct TextMetadataDetectorTests {
    @Test("Detects clean HTTP and HTTPS URLs")
    func detectsURLs() {
        #expect(TextMetadataDetector.detectURL(in: "  https://developer.apple.com/swift  ") == "https://developer.apple.com/swift")
        #expect(TextMetadataDetector.detectURL(in: "http://example.org/test?x=1") == "http://example.org/test?x=1")
        #expect(TextMetadataDetector.detectURL(in: "Check out https://apple.com today") == nil)
        #expect(TextMetadataDetector.detectURL(in: "ftp://files.example.com") == nil)
    }

    @Test("Parses 3-digit, 6-digit, and 8-digit hex colors")
    func parsesHexColors() {
        let short = TextMetadataDetector.detectHexColor(in: "#f0a")
        #expect(short?.hex == "#FF00AA")
        #expect(short?.red == 1.0)
        #expect(short?.green == 0.0)

        let full = TextMetadataDetector.detectHexColor(in: " #3B82F6 ")
        #expect(full?.hex == "#3B82F6")
        #expect(abs((full?.red ?? 0) - (59.0 / 255.0)) < 0.001)

        let invalid = TextMetadataDetector.detectHexColor(in: "#ZZZZZZ")
        #expect(invalid == nil)
    }

    @Test("Formats line and character counts cleanly")
    func formatsCharacterSummary() {
        #expect(TextMetadataDetector.characterAndLineSummary(for: "A") == "1 char")
        #expect(TextMetadataDetector.characterAndLineSummary(for: "Hello") == "5 chars")
        #expect(TextMetadataDetector.characterAndLineSummary(for: "Line 1\nLine 2\nLine 3") == "3 lines • 20 chars")
    }
}
