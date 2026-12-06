import AppKit
import ApplicationServices
import Foundation
import Observation

@Observable
@MainActor
public final class ClipboardStore {
    public let preferences: PreferencesStore
    public let storage: DiskStorage
    public let monitor: PasteboardMonitor

    public private(set) var items: [ClipboardItem] = []
    public var searchQuery: String = ""
    public var selectedFilter: ClipboardFilter = .all
    public var selectedItemID: UUID?
    public var activeClipboardHash: String?
    public var previewingItem: ClipboardItem?
    public var copiedFeedbackItemID: UUID?
    public var searchFocusRequestID: Int = 0

    @ObservationIgnored
    public var onStructureChanged: (() -> Void)?

    @ObservationIgnored
    public var onItemCopiedRequestClose: ((Bool) -> Void)?

    public init(
        preferences: PreferencesStore? = nil,
        storage: DiskStorage? = nil,
        pasteboard: NSPasteboard = .general
    ) {
        let resolvedPrefs = preferences ?? PreferencesStore()
        let resolvedStorage = storage ?? DiskStorage()
        let resolvedMonitor = PasteboardMonitor(pasteboard: pasteboard)

        self.preferences = resolvedPrefs
        self.storage = resolvedStorage
        self.monitor = resolvedMonitor

        // Drop any legacy non-image Finder file items (.mp4, .pdf, etc.)
        let loadedItems = resolvedStorage.loadItemsSynchronously().filter { $0.kind != .file }
        self.items = Self.sortedItems(loadedItems)
        if loadedItems.count != resolvedStorage.loadItemsSynchronously().count {
            resolvedStorage.saveItemsAsync(self.items)
        }
        self.selectedItemID = self.items.first?.id
        self.activeClipboardHash = self.items.first?.contentHash

        resolvedPrefs.onMaxHistoryChanged = { [weak self] _ in
            self?.enforceRetentionLimitAndPersist()
        }

        resolvedMonitor.isPausedProvider = { [weak resolvedPrefs] in
            resolvedPrefs?.isCapturePaused ?? false
        }

        resolvedMonitor.onCapture = { [weak self] payload in
            self?.ingest(payload)
        }

        resolvedMonitor.onExternalUncapturedChange = { [weak self] in
            self?.activeClipboardHash = nil
        }
    }

    public func startMonitoring() {
        monitor.start()
    }

    public func shutdown() {
        monitor.stop()
        storage.saveItemsSynchronously(items)
    }

    // MARK: - Filtered View

    public var filteredItems: [ClipboardItem] {
        items.filter { item in
            let matchesTab: Bool
            switch selectedFilter {
            case .all:
                matchesTab = true
            case .text:
                matchesTab = (item.kind == .text || item.kind == .file)
            case .images:
                matchesTab = (item.kind == .image || (item.kind == .file && (item.filePaths?.first.map(DiskStorage.isImageFilePath) ?? false)))
            case .pinned:
                matchesTab = item.isPinned
            }
            guard matchesTab else { return false }
            return item.matchesSearch(searchQuery)
        }
    }

    public var unpinnedCount: Int {
        items.filter { !$0.isPinned }.count
    }

    // MARK: - Ingest & Deduplication

    public func ingest(_ payload: CapturedPasteboardPayload, now: Date = Date(), persistSynchronously: Bool = false) {
        let incomingKind: ClipboardItemKind = {
            switch payload.body {
            case .text: return .text
            case .image: return .image
            case .files: return .filesKind
            }
        }()

        // Deduplicate: promote existing matching item to top while preserving pin status
        if let existingIndex = items.firstIndex(where: { $0.contentHash == payload.contentHash && $0.kind == incomingKind }) {
            var updated = items[existingIndex]
            updated.createdAt = now
            if let bundle = payload.sourceAppBundleID { updated.sourceAppBundleID = bundle }
            if let appName = payload.sourceAppName { updated.sourceAppName = appName }
            items.remove(at: existingIndex)
            items.append(updated)
            items = Self.sortedItems(items)
            selectedItemID = updated.id
            activeClipboardHash = updated.contentHash
            persist(synchronously: persistSynchronously)
            onStructureChanged?()
            return
        }

        let itemID = UUID()
        let newItem: ClipboardItem

        switch payload.body {
        case let .text(plain, rtfData, detectedURL, detectedColor):
            var rtfFileName: String?
            if let rtfData, !rtfData.isEmpty {
                let fileName = "\(itemID.uuidString).rtf"
                if persistSynchronously {
                    storage.writeBlobSynchronously(rtfData, fileName: fileName)
                } else {
                    storage.writeBlobAsync(rtfData, fileName: fileName)
                }
                rtfFileName = fileName
            }
            newItem = ClipboardItem(
                id: itemID,
                contentHash: payload.contentHash,
                kind: .text,
                createdAt: now,
                textContent: plain,
                rtfBlobFileName: rtfFileName,
                detectedURL: detectedURL,
                detectedColor: detectedColor,
                sourceAppBundleID: payload.sourceAppBundleID,
                sourceAppName: payload.sourceAppName
            )

        case let .image(pngData, width, height):
            let fileName = "\(itemID.uuidString).png"
            // Write PNG synchronously before appending so immediate thumbnail rendering finds the file on disk
            storage.writeBlobSynchronously(pngData, fileName: fileName)
            newItem = ClipboardItem(
                id: itemID,
                contentHash: payload.contentHash,
                kind: .image,
                createdAt: now,
                imageBlobFileName: fileName,
                imagePixelWidth: width,
                imagePixelHeight: height,
                imageByteSize: pngData.count,
                sourceAppBundleID: payload.sourceAppBundleID,
                sourceAppName: payload.sourceAppName
            )

        case let .files(paths):
            newItem = ClipboardItem(
                id: itemID,
                contentHash: payload.contentHash,
                kind: .file,
                createdAt: now,
                filePaths: paths,
                sourceAppBundleID: payload.sourceAppBundleID,
                sourceAppName: payload.sourceAppName
            )
        }

        items.append(newItem)
        enforceRetentionLimitInternal(persistSynchronously: persistSynchronously)
        selectedItemID = newItem.id
        activeClipboardHash = newItem.contentHash
        onStructureChanged?()
    }

    // MARK: - Actions

    public func activateItem(
        _ item: ClipboardItem,
        plainTextOnly: Bool = false,
        targetPasteboard: NSPasteboard = .general
    ) {
        writeItemToPasteboard(item, plainTextOnly: plainTextOnly, pasteboard: targetPasteboard)
        if targetPasteboard == .general {
            monitor.syncChangeCount()
        }

        if let idx = items.firstIndex(where: { $0.id == item.id }) {
            items[idx].createdAt = Date()
            items = Self.sortedItems(items)
            persist(synchronously: false)
        }

        selectedItemID = item.id
        activeClipboardHash = item.contentHash
        copiedFeedbackItemID = item.id
        let shouldAutoPaste = preferences.pasteDirectlyOnSelect
        onItemCopiedRequestClose?(shouldAutoPaste)
    }

    public func writeItemToPasteboard(
        _ item: ClipboardItem,
        plainTextOnly: Bool = false,
        pasteboard: NSPasteboard = .general
    ) {
        pasteboard.clearContents()

        switch item.kind {
        case .text:
            let text = item.textContent ?? ""
            let pbItem = NSPasteboardItem()
            pbItem.setData(Data([1]), forType: PasteboardPrivacyFilter.selfWriteMarkerType)
            pbItem.setString(text, forType: .string)
            if !plainTextOnly,
               let rtfFile = item.rtfBlobFileName,
               let rtfData = storage.readBlobData(fileName: rtfFile) {
                pbItem.setData(rtfData, forType: .rtf)
            }
            pasteboard.writeObjects([pbItem])

        case .image:
            guard let fileName = item.imageBlobFileName,
                  let pngData = storage.readBlobData(fileName: fileName) else { return }
            let pbItem = NSPasteboardItem()
            pbItem.setData(Data([1]), forType: PasteboardPrivacyFilter.selfWriteMarkerType)
            pbItem.setData(pngData, forType: .png)
            if let tiffData = NSBitmapImageRep(data: pngData)?.tiffRepresentation {
                pbItem.setData(tiffData, forType: .tiff)
            }
            pasteboard.writeObjects([pbItem])

        case .file:
            break
        }
    }

    public func togglePin(for itemID: UUID, persistSynchronously: Bool = false) {
        guard let idx = items.firstIndex(where: { $0.id == itemID }) else { return }
        items[idx].isPinned.toggle()
        items = Self.sortedItems(items)
        enforceRetentionLimitInternal(persistSynchronously: persistSynchronously)
        onStructureChanged?()
    }

    public func deleteItem(id itemID: UUID, persistSynchronously: Bool = false) {
        guard let idx = items.firstIndex(where: { $0.id == itemID }) else { return }
        let removed = items.remove(at: idx)
        if previewingItem?.id == itemID {
            previewingItem = nil
        }
        if selectedItemID == itemID {
            selectedItemID = filteredItems.first?.id
        }
        if let img = removed.imageBlobFileName {
            storage.deleteBlob(fileName: img)
        }
        if let rtf = removed.rtfBlobFileName {
            storage.deleteBlob(fileName: rtf)
        }
        persist(synchronously: persistSynchronously)
        cleanupOrphanBlobs(synchronously: persistSynchronously)
        onStructureChanged?()
    }

    public func clearUnpinned(persistSynchronously: Bool = false) {
        items.removeAll { !$0.isPinned }
        previewingItem = nil
        selectedItemID = filteredItems.first?.id
        persist(synchronously: persistSynchronously)
        cleanupOrphanBlobs(synchronously: persistSynchronously)
        onStructureChanged?()
    }

    // MARK: - Keyboard Navigation Helpers

    public func moveSelection(delta: Int) {
        let visible = filteredItems
        guard !visible.isEmpty else {
            selectedItemID = nil
            return
        }
        guard let currentID = selectedItemID,
              let currentIndex = visible.firstIndex(where: { $0.id == currentID }) else {
            selectedItemID = visible.first?.id
            return
        }
        let nextIndex = max(0, min(visible.count - 1, currentIndex + delta))
        selectedItemID = visible[nextIndex].id
    }

    public static var hasAccessibilityPermissionForAutoPaste: Bool {
        AXIsProcessTrusted()
    }

    public static func promptForAccessibilityIfNeeded() -> Bool {
        let key = "AXTrustedCheckOptionPrompt" as CFString
        let options = [key: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    public static func synthesizeCommandVPaste() {
        guard AXIsProcessTrusted(),
              let source = CGEventSource(stateID: .combinedSessionState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: false) else {
            return
        }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }

    // MARK: - Retention & Sorting

    private func enforceRetentionLimitAndPersist() {
        enforceRetentionLimitInternal(persistSynchronously: false)
        onStructureChanged?()
    }

    private func enforceRetentionLimitInternal(persistSynchronously: Bool) {
        let sorted = Self.sortedItems(items)
        let pinned = sorted.filter(\.isPinned)
        let unpinned = sorted.filter { !$0.isPinned }
        let keptUnpinned = Array(unpinned.prefix(preferences.maxHistoryCount))
        items = pinned + keptUnpinned
        persist(synchronously: persistSynchronously)
        cleanupOrphanBlobs(synchronously: persistSynchronously)
    }

    private func persist(synchronously: Bool) {
        if synchronously {
            storage.saveItemsSynchronously(items)
        } else {
            storage.saveItemsAsync(items)
        }
    }

    private func cleanupOrphanBlobs(synchronously: Bool) {
        var validBlobs = Set<String>()
        for item in items {
            if let img = item.imageBlobFileName { validBlobs.insert(img) }
            if let rtf = item.rtfBlobFileName { validBlobs.insert(rtf) }
        }
        if synchronously {
            storage.pruneOrphanBlobsSynchronously(keeping: validBlobs)
        } else {
            storage.pruneOrphanBlobsAsync(keeping: validBlobs)
        }
    }

    private static func sortedItems(_ list: [ClipboardItem]) -> [ClipboardItem] {
        list.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned {
                return lhs.isPinned && !rhs.isPinned
            }
            return lhs.createdAt > rhs.createdAt
        }
    }
}

private extension ClipboardItemKind {
    static let filesKind: ClipboardItemKind = .file
}
