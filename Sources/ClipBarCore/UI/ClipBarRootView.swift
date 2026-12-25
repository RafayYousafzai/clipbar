import AppKit
import SwiftUI

public struct ClipBarRootView: View {
    @Bindable public var store: ClipboardStore
    public var onLayoutChanged: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var isSearchFocused: Bool
    @State private var launchAtLogin: Bool = false

    @ObservedObject private var menuBarIcon: MenuBarIcon

    public init(store: ClipboardStore, menuBarIcon: MenuBarIcon, onLayoutChanged: (() -> Void)? = nil) {
        self.menuBarIcon = menuBarIcon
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

            Divider()
                .opacity(colorScheme == .dark ? 0.28 : 0.45)

            footerSection
        }
        .padding(12)
        .frame(width: 360)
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
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)

            TextField("Search clipboard…", text: $store.searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5, weight: .regular))
                .focused($isSearchFocused)

            if store.preferences.isCapturePaused {
                HStack(spacing: 3) {
                    Image(systemName: "pause.fill")
                        .font(.system(size: 8))
                    Text("Paused")
                        .font(.system(size: 9.5, weight: .semibold))
                }
                .foregroundStyle(.orange)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(Color.orange.opacity(0.15)))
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
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7.5)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.055))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.08), lineWidth: 0.5)
                )
        )
    }

    // MARK: - Filter Tabs

    private var filterTabsRow: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                ForEach(ClipboardFilter.allCases, id: \.rawValue) { filter in
                    let isActive = (store.selectedFilter == filter)
                    Button {
                        store.selectedFilter = filter
                    } label: {
                        Text(filter.rawValue)
                            .font(.system(size: 11, weight: isActive ? .semibold : .medium))
                            .foregroundStyle(isActive ? .primary : .secondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(
                                Capsule()
                                    .fill(
                                        isActive
                                            ? Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.10)
                                            : Color.clear
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2.5)
            .background(
                Capsule()
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.05))
            )

            Spacer()

            Text("\(store.filteredItems.count)")
                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                .foregroundStyle(.tertiary)
                .monospacedDigit()
                .padding(.trailing, 4)
        }
    }

    // MARK: - History List

    @ViewBuilder
    private var historyListSection: some View {
        let visible = store.filteredItems
        if visible.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: store.searchQuery.isEmpty ? "doc.on.clipboard" : "magnifyingglass")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.tertiary)
                Text(emptyStateMessage)
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 20)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.04 : 0.035))
            )
        } else if visible.count <= 4 {
            VStack(spacing: 4) {
                rowsContent(for: visible)
            }
        } else {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 4) {
                        rowsContent(for: visible)
                    }
                    .padding(.vertical, 2)
                    .padding(.trailing, 6)
                }
                .frame(maxHeight: 368)
                .onChange(of: store.keyboardScrollRequestID) { _, _ in
                    if let targetID = store.selectedItemID {
                        withAnimation(.easeOut(duration: 0.12)) {
                            proxy.scrollTo(targetID, anchor: nil)
                        }
                    }
                }
                .onChange(of: store.selectedFilter) { _, _ in
                    if let firstID = store.filteredItems.first?.id {
                        proxy.scrollTo(firstID, anchor: .top)
                    }
                }
                .onChange(of: store.searchQuery) { _, _ in
                    if let firstID = store.filteredItems.first?.id {
                        proxy.scrollTo(firstID, anchor: .top)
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
        HStack(spacing: 8) {
            Text("↵ Copy  ·  ⇧Click Plain")
                .font(.system(size: 10, weight: .regular))
                .foregroundStyle(.tertiary)

            Spacer()

            if store.unpinnedCount > 0 {
                Button("Clear") {
                    store.clearUnpinned()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .help("Clear all unpinned items (pinned items are kept)")
            }

            settingsMenu
        }
        .padding(.horizontal, 2)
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

            Toggle("Show in Menu Bar", isOn: Binding(
                get: { menuBarIcon.isWanted },
                set: { menuBarIcon.setWanted($0) }
            ))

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
            Image(systemName: "gearshape")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 20)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }
}
