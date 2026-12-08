import AppKit
import SwiftUI

public struct ClipboardRowView: View {
    public let item: ClipboardItem
    public let indexBadge: Int?
    public let isSelected: Bool
    public let isActiveOnClipboard: Bool
    public let storage: DiskStorage
    public let onHoverSelect: () -> Void
    public let onActivate: (_ plainTextOnly: Bool) -> Void
    public let onTogglePin: () -> Void
    public let onPreview: () -> Void
    public let onDelete: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered: Bool = false
    @State private var thumbnail: NSImage?

    /// Rows draw images at 72×48 pt; 200 px covers 2× Retina with aspect-fill cropping.
    private static let thumbnailPixelSize = 200

    public init(
        item: ClipboardItem,
        indexBadge: Int?,
        isSelected: Bool,
        isActiveOnClipboard: Bool,
        storage: DiskStorage,
        onHoverSelect: @escaping () -> Void,
        onActivate: @escaping (_ plainTextOnly: Bool) -> Void,
        onTogglePin: @escaping () -> Void,
        onPreview: @escaping () -> Void,
        onDelete: @escaping () -> Void
    ) {
        self.item = item
        self.indexBadge = indexBadge
        self.isSelected = isSelected
        self.isActiveOnClipboard = isActiveOnClipboard
        self.storage = storage
        self.onHoverSelect = onHoverSelect
        self.onActivate = onActivate
        self.onTogglePin = onTogglePin
        self.onPreview = onPreview
        self.onDelete = onDelete
    }

    private var canPreview: Bool {
        switch item.kind {
        case .image:
            return true
        case .text:
            // utf8.count is O(1); `count` (grapheme clusters) would walk the whole string on every render.
            let text = item.textContent ?? ""
            return text.utf8.count > 110 || text.utf8.contains(10)
        case .file:
            return false
        }
    }

    public var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Button {
                let plainOnly = NSEvent.modifierFlags.contains(.shift)
                onActivate(plainOnly)
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    mainBodyContent

                    HStack(spacing: 5) {
                        sourceAppBadge

                        Text("·")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.quaternary)

                        Text(Self.shortRelativeTime(from: item.createdAt))
                            .font(.system(size: 10, weight: .regular))
                            .foregroundStyle(.tertiary)

                        if item.kind == .image, let bytes = item.imageByteSize {
                            Text("·")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.quaternary)
                            Text(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
                                .font(.system(size: 10, weight: .regular))
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: isHovered ? 88 : 8)

                        trailingIdleBadges
                            .opacity(isHovered ? 0 : 1)
                    }
                    .frame(height: 18)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)

            if isHovered {
                hoverActionButtons
                    .padding(.trailing, 8)
                    .padding(.bottom, 6)
            }
        }
        .background(platterBackground)
        .task(id: item.id) { await loadThumbnailIfNeeded() }
        .onHover { hovering in
            isHovered = hovering
            if hovering {
                onHoverSelect()
            }
        }
        .contextMenu {
            Button("Copy") {
                onActivate(false)
            }
            if item.kind == .text {
                Button("Copy as Plain Text") {
                    onActivate(true)
                }
            }
            if canPreview {
                Button("Quick Preview (⌘Y)") {
                    onPreview()
                }
            }
            if let urlStr = item.detectedURL, let url = URL(string: urlStr) {
                Button("Open Link in Browser") {
                    NSWorkspace.shared.open(url)
                }
            }
            Divider()
            Button(item.isPinned ? "Unpin" : "Pin to Top") {
                onTogglePin()
            }
            Button("Delete", role: .destructive) {
                onDelete()
            }
        }
    }

    @ViewBuilder
    private var mainBodyContent: some View {
        switch item.kind {
        case .text:
            HStack(alignment: .top, spacing: 8) {
                if let color = item.detectedColor {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color(red: color.red, green: color.green, blue: color.blue))
                        .frame(width: 14, height: 14)
                        .overlay(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5)
                        )
                        .padding(.top, 2)
                }

                Text(item.primaryDisplayTitle)
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(.primary)
                    .lineSpacing(1.5)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

        case .image:
            HStack(alignment: .center, spacing: 10) {
                if let thumb = thumbnail {
                    Image(nsImage: thumb)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 72, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.10), lineWidth: 0.5)
                        )
                } else {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                        .frame(width: 72, height: 48)
                        .overlay(
                            Image(systemName: "photo")
                                .font(.system(size: 14))
                                .foregroundStyle(.secondary)
                        )
                }

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(item.primaryDisplayTitle)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text("⌘Y to preview")
                        .font(.system(size: 10.5, weight: .regular))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }

        case .file:
            EmptyView()
        }
    }

    @ViewBuilder
    private var sourceAppBadge: some View {
        HStack(spacing: 4) {
            ZStack(alignment: .bottomTrailing) {
                if let icon = AppIconCache.shared.icon(forBundleID: item.sourceAppBundleID) {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 14, height: 14)
                        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                } else {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }

                if isActiveOnClipboard {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 5.5, height: 5.5)
                        .overlay(Circle().stroke(Color.black.opacity(0.35), lineWidth: 0.7))
                        .offset(x: 2, y: 1.5)
                }
            }

            if let appName = item.sourceAppName, !appName.isEmpty {
                Text(appName)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private var trailingIdleBadges: some View {
        HStack(spacing: 6) {
            if item.detectedURL != nil {
                Image(systemName: "link")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            if item.isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.orange)
            }

            if let badge = indexBadge, (1...9).contains(badge) {
                Text("⌘\(badge)")
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }
        }
    }

    @ViewBuilder
    private var hoverActionButtons: some View {
        HStack(spacing: 2) {
            if let urlStr = item.detectedURL, let url = URL(string: urlStr) {
                rowIconButton(systemName: "arrow.up.right", helpText: "Open URL") {
                    NSWorkspace.shared.open(url)
                }
            }

            if canPreview {
                rowIconButton(systemName: "eye", helpText: "Quick Preview (⌘Y)") {
                    onPreview()
                }
            }

            rowIconButton(
                systemName: item.isPinned ? "pin.slash.fill" : "pin",
                tint: item.isPinned ? .orange : .secondary,
                helpText: item.isPinned ? "Unpin" : "Pin to Top (⌘P)"
            ) {
                onTogglePin()
            }

            rowIconButton(systemName: "xmark", helpText: "Delete (⌘⌫)") {
                onDelete()
            }
        }
    }

    private func rowIconButton(
        systemName: String,
        tint: Color = .secondary,
        helpText: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 21, height: 18)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.07))
                )
        }
        .buttonStyle(.plain)
        .help(helpText)
    }

    /// Neutral, `primary`-based fills (same as RecBar / PulseBar), so rows never tint the glass milky-white.
    private var platterBackground: some View {
        let dark = colorScheme == .dark
        let fillColor: Color = (isSelected || isHovered)
            ? Color.primary.opacity(dark ? 0.09 : 0.065)
            : Color.primary.opacity(dark ? 0.03 : 0.022)
        let borderColor: Color = isSelected ? Color.primary.opacity(dark ? 0.12 : 0.09) : .clear

        return RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(fillColor)
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 0.5)
            )
    }

    /// Decodes the thumbnail off the main thread (ImageIO), then caches it.
    private func loadThumbnailIfNeeded() async {
        guard item.kind == .image else { return }
        let size = Self.thumbnailPixelSize
        if let cached = storage.cachedThumbnail(for: item, maxPixelSize: size) {
            thumbnail = cached
            return
        }
        let item = self.item, storage = self.storage
        guard let cg = await Task.detached(priority: .userInitiated, operation: {
            storage.decodeThumbnail(for: item, maxPixelSize: size)
        }).value else { return }
        let image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        storage.storeThumbnail(image, cgImage: cg, for: item, maxPixelSize: size)
        thumbnail = image
    }

    private static func shortRelativeTime(from date: Date) -> String {
        let seconds = max(0, Int(Date().timeIntervalSince(date)))
        if seconds < 45 { return "now" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes)m" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours)h" }
        let days = hours / 24
        return "\(days)d"
    }
}
