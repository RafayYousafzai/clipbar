import AppKit
import Foundation
import Testing
@testable import ClipBarCore

@Suite("Clipboard Store & Disk Storage Tests")
@MainActor
struct ClipboardStoreAndStorageTests {
    private func makeIsolatedEnvironment() throws -> (URL, UserDefaults, String, PreferencesStore, DiskStorage, ClipboardStore, NSPasteboard) {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("ClipBarTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let suiteName = "com.rafay.clipbar.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let prefs = PreferencesStore(defaults: defaults)
        let storage = DiskStorage(baseDirectoryURL: tempDir)
        let testPasteboard = NSPasteboard.withUniqueName()
        let store = ClipboardStore(preferences: prefs, storage: storage, pasteboard: testPasteboard)
        return (tempDir, defaults, suiteName, prefs, storage, store, testPasteboard)
    }

    private func makeSamplePNGData(width: Int = 64, height: Int = 40) -> Data {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.systemBlue.setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: width, height: height)).fill()
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }

    @Test("An unreadable history file is kept, not overwritten")
    func unreadableHistoryIsKept() throws {
        let (tempDir, defaults, suiteName, prefs, storage, _, pb) = try makeIsolatedEnvironment()
        defer {
            pb.releaseGlobally()
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }
        let damaged = Data("[{\"id\": broken".utf8)
        try damaged.write(to: storage.metadataFileURL)

        let store = ClipboardStore(preferences: prefs, storage: storage, pasteboard: pb)
        #expect(store.items.isEmpty)
        store.shutdown() // saves the (empty) history

        let kept = try FileManager.default.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("items-unreadable-") }
        #expect(kept.count == 1)
        #expect(try Data(contentsOf: #require(kept.first)) == damaged)
    }

    @Test("An image that can't be saved doesn't become a broken item")
    func unsavableImageIsSkipped() throws {
        let (tempDir, defaults, suiteName, _, storage, store, pb) = try makeIsolatedEnvironment()
        defer {
            pb.releaseGlobally()
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }
        // A plain file where the image folder should be makes every image write fail.
        try FileManager.default.removeItem(at: storage.blobsDirectoryURL)
        try Data().write(to: storage.blobsDirectoryURL)
        store.ingest(
            CapturedPasteboardPayload(contentHash: "x", body: .image(pngData: makeSamplePNGData(), width: 64, height: 40),
                                      sourceAppBundleID: nil, sourceAppName: nil),
            persistSynchronously: true
        )
        #expect(store.items.isEmpty)
    }

    @Test("Deduplicates repeated copies and preserves pinned items across clear & pruning")
    func deduplicationPinningAndPruning() throws {
        let (tempDir, defaults, suiteName, prefs, _, store, pb) = try makeIsolatedEnvironment()
        defer {
            pb.releaseGlobally()
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        prefs.setMaxHistoryCount(5)

        let t0 = Date(timeIntervalSince1970: 1_000)
        for i in 1...6 {
            let text = "Message \(i)"
            store.ingest(
                CapturedPasteboardPayload(
                    contentHash: TextMetadataDetector.sha256Hex(of: text),
                    body: .text(plain: text, rtfData: nil, detectedURL: nil, detectedColor: nil),
                    sourceAppBundleID: "com.apple.MobileSMS",
                    sourceAppName: "Messages"
                ),
                now: t0.addingTimeInterval(Double(i)),
                persistSynchronously: true
            )
        }

        // Oldest ("Message 1") should be evicted by maxHistoryCount = 5
        #expect(store.items.count == 5)
        #expect(!store.items.contains(where: { $0.textContent == "Message 1" }))
        #expect(store.items.first?.textContent == "Message 6")

        // Pin "Message 3"
        let msg3 = try #require(store.items.first(where: { $0.textContent == "Message 3" }))
        store.togglePin(for: msg3.id, persistSynchronously: true)
        #expect(store.items.first?.id == msg3.id)

        // Re-copying "Message 4" promotes it without creating a duplicate
        store.ingest(
            CapturedPasteboardPayload(
                contentHash: TextMetadataDetector.sha256Hex(of: "Message 4"),
                body: .text(plain: "Message 4", rtfData: nil, detectedURL: nil, detectedColor: nil),
                sourceAppBundleID: "com.apple.Safari",
                sourceAppName: "Safari"
            ),
            now: t0.addingTimeInterval(100),
            persistSynchronously: true
        )
        #expect(store.items.count == 5)
        #expect(store.items[0].id == msg3.id) // pinned stays first
        #expect(store.items[1].textContent == "Message 4")
        #expect(store.items[1].sourceAppName == "Safari")

        // Clearing unpinned keeps pinned "Message 3"
        store.clearUnpinned(persistSynchronously: true)
        #expect(store.items.count == 1)
        #expect(store.items.first?.textContent == "Message 3")
    }

    @Test("Captures images, generates thumbnails, restores plain/rich pasteboard, and cleans up blobs")
    func imageCaptureThumbnailAndPasteboardRestore() throws {
        let (tempDir, defaults, suiteName, _, storage, store, pb) = try makeIsolatedEnvironment()
        defer {
            pb.releaseGlobally()
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        // 1. Put PNG image onto test pasteboard and extract via PasteboardMonitor
        let pngData = makeSamplePNGData(width: 80, height: 50)
        pb.clearContents()
        pb.setData(pngData, forType: .png)

        let extractedImage = try #require(PasteboardMonitor.extractPayload(
            from: pb,
            sourceAppBundleID: "com.apple.screencaptureui",
            sourceAppName: "Screenshot"
        ))
        store.ingest(extractedImage, persistSynchronously: true)

        let imageItem = try #require(store.items.first)
        #expect(imageItem.kind == .image)
        #expect(imageItem.imagePixelWidth == 80)
        #expect(imageItem.imagePixelHeight == 50)

        let thumb = storage.thumbnailImage(for: imageItem, maxPixelSize: 64)
        #expect(thumb != nil)

        // Restore image to another unique pasteboard and verify selfWrite marker + PNG bytes
        let outPB = NSPasteboard.withUniqueName()
        defer { outPB.releaseGlobally() }
        store.writeItemToPasteboard(imageItem, pasteboard: outPB)
        #expect(outPB.data(forType: .png) == pngData)
        #expect(PasteboardMonitor.extractPayload(from: outPB, sourceAppBundleID: nil, sourceAppName: nil) == nil)

        // 2. Ingest Rich Text and test plain-text stripping
        let rtfSample = Data("{\\rtf1\\ansi\\b Bold Hello\\b0}".utf8)
        store.ingest(
            CapturedPasteboardPayload(
                contentHash: TextMetadataDetector.sha256Hex(of: "Bold Hello"),
                body: .text(plain: "Bold Hello", rtfData: rtfSample, detectedURL: nil, detectedColor: nil),
                sourceAppBundleID: "com.apple.Notes",
                sourceAppName: "Notes"
            ),
            persistSynchronously: true
        )
        let textItem = try #require(store.items.first(where: { $0.kind == .text }))

        store.writeItemToPasteboard(textItem, plainTextOnly: false, pasteboard: outPB)
        #expect(outPB.string(forType: .string) == "Bold Hello")
        #expect(outPB.data(forType: .rtf) == rtfSample)

        store.writeItemToPasteboard(textItem, plainTextOnly: true, pasteboard: outPB)
        #expect(outPB.string(forType: .string) == "Bold Hello")
        #expect(outPB.data(forType: .rtf) == nil)

        // 3. Reload from DiskStorage and verify round-trip persistence + blob cleanup
        let reloaded = storage.loadItemsSynchronously()
        #expect(reloaded.count == 2)

        store.deleteItem(id: imageItem.id, persistSynchronously: true)
        let blobName = try #require(imageItem.imageBlobFileName)
        #expect(storage.readBlobData(fileName: blobName) == nil)
    }

    @Test("Ignores non-image Finder files (.mp4, .pdf) and clears file URLs when text is selected")
    func ignoresMP4AndPDFFilesAndClearsPasteboardOnTextSelect() throws {
        let (tempDir, defaults, suiteName, _, _, store, pb) = try makeIsolatedEnvironment()
        defer {
            pb.releaseGlobally()
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        // Simulate Finder copying an .mp4 file (Finder writes fileURL + icon TIFF + filename string)
        let mp4URL = tempDir.appendingPathComponent("Sote_Dil_Ka_Sukoon.mp4")
        try Data([0x00, 0x01, 0x02]).write(to: mp4URL)
        let iconPNG = makeSamplePNGData(width: 32, height: 32)

        pb.clearContents()
        let finderItem = NSPasteboardItem()
        finderItem.setString(mp4URL.absoluteString, forType: .fileURL)
        finderItem.setString("Sote_Dil_Ka_Sukoon.mp4", forType: .string)
        finderItem.setData(iconPNG, forType: .png)
        pb.writeObjects([finderItem])

        let extractedMP4 = PasteboardMonitor.extractPayload(
            from: pb,
            sourceAppBundleID: "com.apple.finder",
            sourceAppName: "Finder"
        )
        #expect(extractedMP4 == nil)

        // Simulate Finder copying a real .png image file -> SHOULD be captured as .image
        let pngURL = tempDir.appendingPathComponent("Screenshot.png")
        try makeSamplePNGData(width: 120, height: 90).write(to: pngURL)

        pb.clearContents()
        pb.writeObjects([pngURL as NSURL])
        let extractedPNGFile = try #require(PasteboardMonitor.extractPayload(
            from: pb,
            sourceAppBundleID: "com.apple.finder",
            sourceAppName: "Finder"
        ))
        store.ingest(extractedPNGFile, persistSynchronously: true)
        #expect(store.items.first?.kind == .image)
        #expect(store.items.first?.imagePixelWidth == 120)

        // Now put an .mp4 file on pasteboard, then select a text item in ClipBar -> .fileURL must be wiped
        pb.clearContents()
        pb.writeObjects([mp4URL as NSURL])
        #expect((pb.types ?? []).contains(.fileURL))

        store.ingest(
            CapturedPasteboardPayload(
                contentHash: TextMetadataDetector.sha256Hex(of: "LeadPilot-review"),
                body: .text(plain: "LeadPilot-review", rtfData: nil, detectedURL: nil, detectedColor: nil),
                sourceAppBundleID: "com.apple.Safari",
                sourceAppName: "Safari"
            ),
            persistSynchronously: true
        )
        let textItem = try #require(store.items.first(where: { $0.kind == .text }))
        store.writeItemToPasteboard(textItem, pasteboard: pb)

        #expect(!(pb.types ?? []).contains(.fileURL))
        #expect(pb.string(forType: .string) == "LeadPilot-review")
    }
}
