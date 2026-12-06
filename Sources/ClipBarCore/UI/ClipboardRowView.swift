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
            let text = item.textContent ?? ""
            return text.count > 110 || text.contains("\n")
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
                VStack(alignment: .leading, spacing: 7) {
                    mainBodyContent

                    HStack(spacing: 5) {
                        sourceAppBadge

                        Text("•")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)

                        Text(item.subtitleSummary)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        Spacer(minLength: isHovered ? 84 : 4)

                        if !isHovered {
                            trailingIdleBadges
                        }
                    }
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            }
            .buttonStyle(.plain)

            if isHovered {
                hoverActionButtons
                    .padding(.trailing, 9)
                    .padding(.bottom, 7)
            }
        }
        .background(platterBackground)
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
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color(red: color.red, green: color.green, blue: color.blue))
                        .frame(width: 16, height: 16)
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.45), lineWidth: 0.75)
                        )
                        .padding(.top, 1)
                }

                Text(item.primaryDisplayTitle)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

        case .image:
            HStack(alignment: .center, spacing: 10) {
                if let thumb = storage.thumbnailImage(for: item, maxPixelSize: 320) {
                    Image(nsImage: thumb)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 86, height: 54)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.16 : 0.45), lineWidth: 0.6)
                        )
                } else {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                        .frame(width: 86, height: 54)
                        .overlay(
                            Image(systemName: "photo")
                                .font(.system(size: 16))
                                .foregroundStyle(.secondary)
                        )
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Image(systemName: "photo.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color.accentColor)
                        Text(item.primaryDisplayTitle)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    Text("Click to copy full PNG • ⌘Y to zoom")
                        .font(.system(size: 10, weight: .regular))
                        .foregroundStyle(.secondary)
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
        HStack(spacing: 5) {
            if item.detectedURL != nil {
                Image(systemName: "link")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }

            if item.isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.orange)
            }

            Text(Self.shortRelativeTime(from: item.createdAt))
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.tertiary)

            if let badge = indexBadge, (1...9).contains(badge) {
                Text("⌘\(badge)")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary.opacity(0.75))
                    .padding(.horizontal, 4.5)
                    .padding(.vertical, 1.5)
                    .background(
                        Capsule()
                            .fill(Color.white.opacity(colorScheme == .dark ? 0.07 : 0.35))
                    )
            }
        }
    }

    @ViewBuilder
    private var hoverActionButtons: some View {
        HStack(spacing: 4) {
            if let urlStr = item.detectedURL, let url = URL(string: urlStr) {
                rowIconButton(systemName: "arrow.up.right", helpText: "Open URL") {
                    NSWorkspace.shared.open(url)
                }
            }

            if canPreview {
                rowIconButton(systemName: "arrow.up.left.and.arrow.down.right", helpText: "Quick Preview (⌘Y)") {
                    onPreview()
                }
            }

            rowIconButton(
                systemName: item.isPinned ? "pin.slash.fill" : "pin.fill",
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
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 20, height: 18)
                .background(
                    Circle()
                        .fill(Color.white.opacity(colorScheme == .dark ? 0.14 : 0.52))
                )
        }
        .buttonStyle(.plain)
        .help(helpText)
    }

    private var platterBackground: some View {
        let baseAlpha: Double = {
            if isSelected {
                return colorScheme == .dark ? 0.13 : 0.54
            } else if isHovered {
                return colorScheme == .dark ? 0.10 : 0.44
            } else {
                return colorScheme == .dark ? 0.06 : 0.30
            }
        }()

        let borderAlpha: Double = {
            if isSelected {
                return colorScheme == .dark ? 0.24 : 0.68
            } else {
                return colorScheme == .dark ? 0.11 : 0.45
            }
        }()

        return RoundedRectangle(cornerRadius: 15, style: .continuous)
            .fill(Color.white.opacity(baseAlpha))
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(
                        isSelected ? Color.accentColor.opacity(0.48) : Color.white.opacity(borderAlpha),
                        lineWidth: isSelected ? 1.0 : 0.5
                    )
            )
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
