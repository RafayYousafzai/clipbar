import AppKit
import SwiftUI

public struct ClipBarRootView: View {
    @Bindable public var store: ClipboardStore
    public var onLayoutChanged: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var isSearchFocused: Bool
    @State private var launchAtLogin: Bool = false

    public init(store: ClipboardStore, onLayoutChanged: (() -> Void)? = nil) {
        self.store = store
        self.onLayoutChanged = onLayoutChanged
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            searchHeaderSection

            filterTabsRow

            if let previewItem = store.previewingItem {
                ItemQuickPreviewView(
                    item: previewItem,
                    storage: store.storage,
                    onBack: {
                        store.previewingItem = nil
                        onLayoutChanged?()
                    },
                    onCopy: { plainOnly in
                        store.activateItem(previewItem, plainTextOnly: plainOnly)
                    }
                )
            } else {
                historyListSection
            }

            footerSection
        }
        .padding(13)
        .frame(width: 352)
        .onAppear {
            launchAtLogin = store.preferences.launchAtLoginEnabled
        }
        .onChange(of: store.searchFocusRequestID) { _, _ in
            isSearchFocused = true
        }
        .onChange(of: store.searchQuery) { _, _ in
            store.selectedItemID = store.filteredItems.first?.id
            onLayoutChanged?()
        }
        .onChange(of: store.selectedFilter) { _, _ in
            store.previewingItem = nil
            store.selectedItemID = store.filteredItems.first?.id
            onLayoutChanged?()
        }
    }

    // MARK: - Search Header

    private var searchHeaderSection: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)

            TextField("Search text, images, apps…", text: $store.searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5, weight: .medium))
                .focused($isSearchFocused)

            if store.preferences.isCapturePaused {
                HStack(spacing: 3) {
                    Image(systemName: "pause.fill")
                        .font(.system(size: 8.5))
                    Text("Paused")
                        .font(.system(size: 9.5, weight: .semibold))
                }
                .foregroundStyle(.orange)
                .padding(.horizontal, 6)
                .padding(.vertical, 2.5)
                .background(Capsule().fill(Color.orange.opacity(0.16)))
            }

            if !store.searchQuery.isEmpty {
                Button {
                    store.searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            } else if store.preferences.globalHotKeyEnabled {
                Text("⌥⌘V")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary.opacity(0.75))
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 2)
                    .background(
                        Capsule()
                            .fill(Color.white.opacity(colorScheme == .dark ? 0.08 : 0.36))
                    )
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8.5)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(colorScheme == .dark ? 0.075 : 0.36))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.14 : 0.50), lineWidth: 0.5)
                )
        )
    }

    // MARK: - Filter Pills

    private var filterTabsRow: some View {
        HStack(spacing: 5) {
            ForEach(ClipboardFilter.allCases, id: \.rawValue) { filter in
                let isActive = (store.selectedFilter == filter)
                Button {
                    store.selectedFilter = filter
                } label: {
                    Text(filter.rawValue)
                        .font(.system(size: 11, weight: isActive ? .semibold : .medium))
                        .foregroundStyle(isActive ? .primary : .secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4.5)
                        .background(
                            Capsule()
                                .fill(
                                    isActive
                                        ? Color.white.opacity(colorScheme == .dark ? 0.16 : 0.62)
                                        : Color.white.opacity(colorScheme == .dark ? 0.04 : 0.18)
                                )
                                .overlay(
                                    Capsule()
                                        .strokeBorder(
                                            Color.white.opacity(isActive ? (colorScheme == .dark ? 0.22 : 0.70) : 0.0),
                                            lineWidth: 0.5
                                        )
                                )
                        )
                }
                .buttonStyle(.plain)
            }

            Spacer()

            Text("\(store.filteredItems.count)")
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
                .padding(.trailing, 4)
        }
    }

    // MARK: - History List

    @ViewBuilder
    private var historyListSection: some View {
        let visible = store.filteredItems
        if visible.isEmpty {
            HStack(spacing: 9) {
                Image(systemName: store.searchQuery.isEmpty ? "doc.on.clipboard" : "magnifyingglass")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                Text(emptyStateMessage)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 18)
            .background(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(Color.white.opacity(colorScheme == .dark ? 0.06 : 0.30))
                    .overlay(
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.11 : 0.45), lineWidth: 0.5)
                    )
            )
        } else if visible.count <= 4 {
            VStack(spacing: 6) {
                rowsContent(for: visible)
            }
        } else {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 6) {
                        rowsContent(for: visible)
                    }
                }
                .frame(maxHeight: 356)
                .onChange(of: store.selectedItemID) { _, newID in
                    if let newID {
                        withAnimation(.easeOut(duration: 0.12)) {
                            proxy.scrollTo(newID, anchor: .center)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func rowsContent(for visible: [ClipboardItem]) -> some View {
        ForEach(Array(visible.enumerated()), id: \.element.id) { idx, item in
            ClipboardRowView(
                item: item,
                indexBadge: idx < 9 ? (idx + 1) : nil,
                isSelected: store.selectedItemID == item.id,
                isActiveOnClipboard: store.activeClipboardHash == item.contentHash,
                storage: store.storage,
                onHoverSelect: {
                    if store.selectedItemID != item.id {
                        store.selectedItemID = item.id
                    }
                },
                onActivate: { plainOnly in
                    store.activateItem(item, plainTextOnly: plainOnly)
                },
                onTogglePin: {
                    store.togglePin(for: item.id)
                },
                onPreview: {
                    store.previewingItem = item
                    onLayoutChanged?()
                },
                onDelete: {
                    store.deleteItem(id: item.id)
                }
            )
            .id(item.id)
        }
    }

    private var emptyStateMessage: String {
        if !store.searchQuery.isEmpty {
            return "No clips matching \"\(store.searchQuery)\""
        }
        switch store.selectedFilter {
        case .all:
            return "Copy any message or image to get started"
        case .text:
            return "No text or messages copied yet"
        case .images:
            return "No screenshots or images copied yet"
        case .pinned:
            return "No pinned items yet — hover an item to pin"
        }
    }

    // MARK: - Footer & Settings Menu

    private var footerSection: some View {
        HStack {
            Text("Click or ↵ to copy • ⇧Click plain text")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary.opacity(0.78))

            Spacer()

            if store.unpinnedCount > 0 {
                Button("Clear") {
                    store.clearUnpinned()
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .help("Clear all unpinned items (pinned items are kept)")
                .padding(.trailing, 4)
            }

            settingsMenu
        }
        .padding(.horizontal, 4)
    }

    private var settingsMenu: some View {
        Menu {
            Toggle("Pause Clipboard Capture", isOn: Binding(
                get: { store.preferences.isCapturePaused },
                set: { store.preferences.setCapturePaused($0) }
            ))

            Toggle("Global Shortcut (⌥⌘V)", isOn: Binding(
                get: { store.preferences.globalHotKeyEnabled },
                set: { store.preferences.setGlobalHotKeyEnabled($0) }
            ))

            Toggle("Paste Directly on Select", isOn: Binding(
                get: { store.preferences.pasteDirectlyOnSelect },
                set: { enabled in
                    if enabled && !ClipboardStore.hasAccessibilityPermissionForAutoPaste {
                        _ = ClipboardStore.promptForAccessibilityIfNeeded()
                    }
                    store.preferences.setPasteDirectlyOnSelect(enabled)
                }
            ))

            Divider()

            Menu("History Limit") {
                ForEach(PreferencesStore.availableHistoryLimits, id: \.self) { limit in
                    Button {
                        store.preferences.setMaxHistoryCount(limit)
                    } label: {
                        if store.preferences.maxHistoryCount == limit {
                            Label("\(limit) items", systemImage: "checkmark")
                        } else {
                            Text("\(limit) items")
                        }
                    }
                }
            }

            Menu("Menu Bar Icon") {
                ForEach(MenuBarIconStyle.allCases, id: \.rawValue) { style in
                    Button {
                        store.preferences.setMenuBarIconStyle(style)
                    } label: {
                        if store.preferences.menuBarIconStyle == style {
                            Label(style.title, systemImage: "checkmark")
                        } else {
                            Text(style.title)
                        }
                    }
                }
            }

            Toggle("Launch at Login", isOn: Binding(
                get: { launchAtLogin },
                set: { newVal in
                    launchAtLogin = newVal
                    store.preferences.launchAtLoginEnabled = newVal
                }
            ))

            if store.unpinnedCount > 0 {
                Button("Clear Unpinned History") {
                    store.clearUnpinned()
                }
            }

            Divider()

            Button("Quit ClipBar") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        } label: {
            Image(systemName: "gearshape.fill")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 22)
                .background(
                    Circle()
                        .fill(Color.white.opacity(colorScheme == .dark ? 0.08 : 0.35))
                )
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }
}
