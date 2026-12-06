import AppKit
import SwiftUI

public struct ItemQuickPreviewView: View {
    public let item: ClipboardItem
    public let storage: DiskStorage
    public let onBack: () -> Void
    public let onCopy: (_ plainTextOnly: Bool) -> Void

    @Environment(\.colorScheme) private var colorScheme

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
            HStack {
                Button(action: onBack) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10.5, weight: .bold))
                        Text("Back")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background(
                        Capsule()
                            .fill(Color.white.opacity(colorScheme == .dark ? 0.10 : 0.42))
                    )
                }
                .buttonStyle(.plain)

                Spacer()

                Text(item.subtitleSummary)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)

                Spacer()

                Button {
                    onCopy(false)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "doc.on.doc.fill")
                            .font(.system(size: 10))
                        Text("Copy")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4.5)
                    .background(
                        Capsule()
                            .fill(Color.accentColor)
                    )
                }
                .buttonStyle(.plain)
            }

            Group {
                switch item.kind {
                case .image, .file:
                    if let largeImage = storage.thumbnailImage(for: item, maxPixelSize: 1200) {
                        Image(nsImage: largeImage)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: .infinity, maxHeight: 280)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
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
                            .padding(10)
                    }
                    .frame(maxHeight: 260)
                }
            }
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(Color.white.opacity(colorScheme == .dark ? 0.06 : 0.30))
                    .overlay(
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.12 : 0.45), lineWidth: 0.5)
                    )
            )
        }
    }
}
