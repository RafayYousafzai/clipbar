import AppKit
import Testing
@testable import ClipBarCore

@Suite("Pasteboard Privacy Filter Tests")
struct PasteboardPrivacyFilterTests {
    @Test("Allows normal text and image pasteboard types")
    func allowsNormalTypes() {
        let decision = PasteboardPrivacyFilter.evaluate(
            types: [.string, .png],
            sourceBundleID: "com.apple.Safari"
        )
        #expect(decision == .allow)
    }

    @Test("Blocks concealed and transient password manager types")
    func blocksSensitiveTypes() {
        let concealed = PasteboardPrivacyFilter.evaluate(
            types: [.string, .init("org.nspasteboard.ConcealedType")],
            sourceBundleID: "com.apple.Safari"
        )
        #expect(concealed == .concealedOrTransient)

        let transient = PasteboardPrivacyFilter.evaluate(
            types: [.string, .init("org.nspasteboard.TransientType")],
            sourceBundleID: nil
        )
        #expect(transient == .concealedOrTransient)

        let onePassword = PasteboardPrivacyFilter.evaluate(
            types: [.string, .init("com.agilebits.onepassword")],
            sourceBundleID: nil
        )
        #expect(onePassword == .concealedOrTransient)
    }

    @Test("Blocks known password manager source bundles even without concealed marker")
    func blocksPasswordManagerApps() {
        let decision = PasteboardPrivacyFilter.evaluate(
            types: [.string],
            sourceBundleID: "com.apple.Passwords"
        )
        #expect(decision == .concealedOrTransient)
    }

    @Test("Identifies ClipBar self-writes to prevent feedback loops")
    func detectsSelfWriteMarker() {
        let decision = PasteboardPrivacyFilter.evaluate(
            types: [.string, PasteboardPrivacyFilter.selfWriteMarkerType],
            sourceBundleID: "com.rafay.clipbar"
        )
        #expect(decision == .selfWrite)
    }
}
