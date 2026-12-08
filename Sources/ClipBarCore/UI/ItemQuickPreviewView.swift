import AppKit
import SwiftUI

public struct ItemQuickPreviewView: View {
    public let item: ClipboardItem
    public let storage: DiskStorage
    public let onBack: () -> Void
    public let onCopy: (_ plainTextOnly: Bool) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var largeImage: NSImage?
    @State private var didLoad = false

    public init(
        item: ClipboardItem,
        storage: DiskStorage,
        onBack: @escaping () -> Void,
        onCopy: @escaping (_ plainTextOnly: Bool) -> Void
    ) {
        self.item = item
        self.storage = storage
        self.onBack = onBack
        self.onCopy = onCopy
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button(action: onBack) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Back")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06))
                    )
                }
                .buttonStyle(.plain)

                Spacer()

                Text(item.subtitleSummary)
                    .font(.system(size: 10.5, weight: .regular))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer()

                Button {
                    onCopy(false)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 10, weight: .medium))
                        Text("Copy")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4.5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.10))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
                    )
                }
                .buttonStyle(.plain)
            }

            Group {
                switch item.kind {
                case .image, .file:
                    if let largeImage {
                        Image(nsImage: largeImage)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: .infinity, maxHeight: 280)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .padding(8)
                    } else if !didLoad {
                        ProgressView()
                            .controlSize(.small)
                            .frame(maxWidth: .infinity, minHeight: 140)
                    } else {
                        Text("Preview unavailable")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 140)
                    }

                case .text:
                    ScrollView(.vertical, showsIndicators: true) {
                        Text(item.textContent ?? "")
                            .font(.system(size: 11.5, weight: .regular, design: .monospaced))
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                    }
                    .frame(maxHeight: 260)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.04))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.08), lineWidth: 0.5)
                    )
            )
        }
        .task(id: item.id) {
            // 1200 px previews decode off the main thread and aren't cached (they'd evict row thumbnails).
            guard item.kind != .text else { return }
            let item = self.item, storage = self.storage
            let cg = await Task.detached(priority: .userInitiated) {
                storage.decodeThumbnail(for: item, maxPixelSize: 1200)
            }.value
            largeImage = cg.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
            didLoad = true
        }
    }
}
