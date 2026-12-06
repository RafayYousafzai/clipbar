import AppKit
import QuartzCore
import SwiftUI

private final class LiquidGlassPanel: NSPanel {
    var onKeyAction: ((NSEvent) -> Bool)?
    var onEscapePressed: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscapePressed?()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if onKeyAction?(event) == true {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, onKeyAction?(event) == true {
            return
        }
        super.sendEvent(event)
    }
}

private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class PassThroughRimView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Renders a smooth rounded drop shadow strictly OUTSIDE the 26pt Liquid Glass card
/// (masked out on the interior via even-odd rule so the translucent glass is never darkened).
private final class ExteriorRoundedShadowView: NSView {
    var cardFrameInSelf: NSRect = .zero {
        didSet { needsLayout = true }
    }
    var cornerRadius: CGFloat = 26.0

    private let shadowCaster = CALayer()
    private let cutoutMask = CAShapeLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        guard let root = layer else { return }

        shadowCaster.shadowColor = NSColor.black.cgColor
        shadowCaster.shadowOpacity = 0.26
        shadowCaster.shadowRadius = 15.0
        shadowCaster.shadowOffset = CGSize(width: 0, height: -6)
        root.addSublayer(shadowCaster)

        cutoutMask.fillRule = .evenOdd
        root.mask = cutoutMask
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        shadowCaster.frame = bounds
        let cardPath = CGPath(
            roundedRect: cardFrameInSelf,
            cornerWidth: cornerRadius,
            cornerHeight: cornerRadius,
            transform: nil
        )
        shadowCaster.shadowPath = cardPath

        let maskPath = CGMutablePath()
        maskPath.addRect(bounds.insetBy(dx: -40, dy: -40))
        maskPath.addPath(cardPath)
        cutoutMask.frame = bounds
        cutoutMask.path = maskPath

        CATransaction.commit()
    }
}

@MainActor
public final class StatusBarController: NSObject {
    private static let cardCornerRadius: CGFloat = 26.0
    private static let shadowMarginSide: CGFloat = 24.0
    private static let shadowMarginBottom: CGFloat = 28.0
    private static let shadowMarginTop: CGFloat = 6.0

    private let store: ClipboardStore
    private let statusItem: NSStatusItem
    private var hotKeyManager: GlobalHotKeyManager!
    private var panel: LiquidGlassPanel!
    private var hostingView: FirstMouseHostingView<ClipBarRootView>!
    private var exteriorShadowView: ExteriorRoundedShadowView!

    private var globalClickMonitor: Any?
    private var workspaceActivateObserver: NSObjectProtocol?
    private var iconObserver: NSObjectProtocol?
    private var hotKeyObserver: NSObjectProtocol?
    private var isPanelVisible = false
    private weak var previousFrontmostApp: NSRunningApplication?

    public init(store: ClipboardStore) {
        self.store = store
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        configureLiquidGlassPanel()
        configureStatusButton()
        configureHotKey()

        store.onStructureChanged = { [weak self] in
            DispatchQueue.main.async { [weak self] in
                self?.syncPanelHeightIfNeeded()
            }
        }

        store.onItemCopiedRequestClose = { [weak self] shouldAutoPaste in
            guard let self else { return }
            let targetApp = self.previousFrontmostApp
            self.closePopover()

            if shouldAutoPaste {
                targetApp?.activate()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.065) {
                    ClipboardStore.synthesizeCommandVPaste()
                }
            }
        }

        iconObserver = NotificationCenter.default.addObserver(
            forName: .clipBarIconStyleDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshStatusIcon()
            }
        }

        hotKeyObserver = NotificationCenter.default.addObserver(
            forName: .clipBarHotKeySettingDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.hotKeyManager.setEnabled(self.store.preferences.globalHotKeyEnabled)
            }
        }
    }

    private func configureHotKey() {
        hotKeyManager = GlobalHotKeyManager { [weak self] in
            self?.toggleFromHotKey()
        }
        hotKeyManager.setEnabled(store.preferences.globalHotKeyEnabled)
    }

    private func configureLiquidGlassPanel() {
        let rootView = ClipBarRootView(store: store, onLayoutChanged: { [weak self] in
            DispatchQueue.main.async { [weak self] in
                self?.syncPanelHeightIfNeeded()
            }
        })
        let hosting = FirstMouseHostingView(rootView: rootView)
        hosting.translatesAutoresizingMaskIntoConstraints = false

        let cardSize = hosting.fittingSize
        let totalSize = NSSize(
            width: cardSize.width + Self.shadowMarginSide * 2,
            height: cardSize.height + Self.shadowMarginTop + Self.shadowMarginBottom
        )

        let createdPanel = LiquidGlassPanel(
            contentRect: NSRect(origin: .zero, size: totalSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        createdPanel.isFloatingPanel = true
        createdPanel.level = .statusBar
        createdPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        createdPanel.isOpaque = false
        createdPanel.backgroundColor = .clear
        createdPanel.hasShadow = false
        createdPanel.isMovable = false
        createdPanel.hidesOnDeactivate = false

        createdPanel.onEscapePressed = { [weak self] in
            guard let self else { return }
            if self.store.previewingItem != nil {
                self.store.previewingItem = nil
                DispatchQueue.main.async { [weak self] in self?.syncPanelHeightIfNeeded() }
            } else if !self.store.searchQuery.isEmpty {
                self.store.searchQuery = ""
                DispatchQueue.main.async { [weak self] in self?.syncPanelHeightIfNeeded() }
            } else {
                self.closePopover()
            }
        }

        createdPanel.onKeyAction = { [weak self] event in
            self?.handlePanelKeyEvent(event) ?? false
        }

        let outerContainer = NSView(frame: NSRect(origin: .zero, size: totalSize))
        outerContainer.wantsLayer = true
        outerContainer.layer?.backgroundColor = NSColor.clear.cgColor

        let shadowView = ExteriorRoundedShadowView(frame: NSRect(origin: .zero, size: totalSize))
        shadowView.translatesAutoresizingMaskIntoConstraints = false
        shadowView.cornerRadius = Self.cardCornerRadius
        shadowView.cardFrameInSelf = NSRect(
            x: Self.shadowMarginSide,
            y: Self.shadowMarginBottom,
            width: cardSize.width,
            height: cardSize.height
        )
        outerContainer.addSubview(shadowView)
        self.exteriorShadowView = shadowView

        let cardView: NSView
        if #available(macOS 26.0, *) {
            let glassView = NSGlassEffectView(frame: .zero)
            glassView.translatesAutoresizingMaskIntoConstraints = false
            glassView.style = .regular
            glassView.cornerRadius = Self.cardCornerRadius
            if #available(macOS 27.0, *) {
                glassView.effectIsInteractive = false
            }
            glassView.contentView = hosting
            NSLayoutConstraint.activate([
                hosting.leadingAnchor.constraint(equalTo: glassView.leadingAnchor),
                hosting.trailingAnchor.constraint(equalTo: glassView.trailingAnchor),
                hosting.topAnchor.constraint(equalTo: glassView.topAnchor),
                hosting.bottomAnchor.constraint(equalTo: glassView.bottomAnchor)
            ])
            cardView = glassView
        } else {
            let visualEffect = NSVisualEffectView(frame: .zero)
            visualEffect.translatesAutoresizingMaskIntoConstraints = false
            visualEffect.material = .hudWindow
            visualEffect.blendingMode = .behindWindow
            visualEffect.state = .active
            visualEffect.wantsLayer = true
            visualEffect.layer?.cornerRadius = Self.cardCornerRadius
            visualEffect.layer?.cornerCurve = .continuous
            visualEffect.layer?.masksToBounds = true
            visualEffect.addSubview(hosting)
            NSLayoutConstraint.activate([
                hosting.leadingAnchor.constraint(equalTo: visualEffect.leadingAnchor),
                hosting.trailingAnchor.constraint(equalTo: visualEffect.trailingAnchor),
                hosting.topAnchor.constraint(equalTo: visualEffect.topAnchor),
                hosting.bottomAnchor.constraint(equalTo: visualEffect.bottomAnchor)
            ])
            cardView = visualEffect
        }
        outerContainer.addSubview(cardView)

        let rimView = PassThroughRimView(frame: .zero)
        rimView.translatesAutoresizingMaskIntoConstraints = false
        rimView.wantsLayer = true
        if let rimLayer = rimView.layer {
            rimLayer.cornerRadius = Self.cardCornerRadius
            rimLayer.cornerCurve = .continuous
            rimLayer.borderWidth = 0.75
            rimLayer.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
        }
        outerContainer.addSubview(rimView)

        NSLayoutConstraint.activate([
            shadowView.leadingAnchor.constraint(equalTo: outerContainer.leadingAnchor),
            shadowView.trailingAnchor.constraint(equalTo: outerContainer.trailingAnchor),
            shadowView.topAnchor.constraint(equalTo: outerContainer.topAnchor),
            shadowView.bottomAnchor.constraint(equalTo: outerContainer.bottomAnchor),

            cardView.leadingAnchor.constraint(equalTo: outerContainer.leadingAnchor, constant: Self.shadowMarginSide),
            cardView.trailingAnchor.constraint(equalTo: outerContainer.trailingAnchor, constant: -Self.shadowMarginSide),
            cardView.topAnchor.constraint(equalTo: outerContainer.topAnchor, constant: Self.shadowMarginTop),
            cardView.bottomAnchor.constraint(equalTo: outerContainer.bottomAnchor, constant: -Self.shadowMarginBottom),

            rimView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
            rimView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
            rimView.topAnchor.constraint(equalTo: cardView.topAnchor),
            rimView.bottomAnchor.constraint(equalTo: cardView.bottomAnchor)
        ])

        createdPanel.contentView = outerContainer
        self.hostingView = hosting
        self.panel = createdPanel
    }

    private func handlePanelKeyEvent(_ event: NSEvent) -> Bool {
        guard isPanelVisible else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // Escape
        if event.keyCode == 53 {
            if store.previewingItem != nil {
                store.previewingItem = nil
                DispatchQueue.main.async { [weak self] in self?.syncPanelHeightIfNeeded() }
            } else if !store.searchQuery.isEmpty {
                store.searchQuery = ""
                DispatchQueue.main.async { [weak self] in self?.syncPanelHeightIfNeeded() }
            } else {
                closePopover()
            }
            return true
        }

        // Down / Up arrows
        if event.keyCode == 125 && store.previewingItem == nil {
            store.moveSelection(delta: 1)
            return true
        }
        if event.keyCode == 126 && store.previewingItem == nil {
            store.moveSelection(delta: -1)
            return true
        }

        // Return / Enter -> Copy (Shift+Return -> Plain Text)
        if event.keyCode == 36 || event.keyCode == 76 {
            let target = store.previewingItem ?? store.filteredItems.first(where: { $0.id == store.selectedItemID }) ?? store.filteredItems.first
            if let target {
                store.activateItem(target, plainTextOnly: flags.contains(.shift))
                return true
            }
        }

        // Command shortcuts: ⌘1..9 quick copy, ⌘P pin, ⌘Y quick preview, ⌘⌫ delete
        if flags == .command, let chars = event.charactersIgnoringModifiers?.lowercased() {
            if let digit = Int(chars), (1...9).contains(digit) {
                let visible = store.filteredItems
                if digit - 1 < visible.count {
                    store.activateItem(visible[digit - 1], plainTextOnly: false)
                    return true
                }
            }
            if chars == "p" {
                if let id = store.selectedItemID {
                    store.togglePin(for: id)
                    return true
                }
            }
            if chars == "y" {
                if store.previewingItem != nil {
                    store.previewingItem = nil
                } else if let selected = store.filteredItems.first(where: { $0.id == store.selectedItemID }) {
                    store.previewingItem = selected
                }
                DispatchQueue.main.async { [weak self] in self?.syncPanelHeightIfNeeded() }
                return true
            }
        }

        if flags == .command && event.keyCode == 51 { // ⌘Delete
            if let id = store.selectedItemID {
                store.deleteItem(id: id)
                return true
            }
        }

        // Type-to-search when search field isn't focused yet (avoids keeping NSTextField focused on open,
        // which can swallow first mouse clicks inside a non-activating panel)
        if !(panel.firstResponder is NSTextView),
           store.previewingItem == nil,
           flags.intersection([.command, .control, .function]).isEmpty,
           let chars = event.characters,
           !chars.isEmpty,
           let scalar = chars.unicodeScalars.first,
           !CharacterSet.controlCharacters.contains(scalar) {
            store.searchQuery.append(chars)
            store.searchFocusRequestID &+= 1
            return true
        }

        return false
    }

    private func configureStatusButton() {
        guard let button = statusItem.button else { return }
        button.appearsDisabled = false
        button.target = self
        button.action = #selector(handleStatusItemClick(_:))
        button.sendAction(on: [.leftMouseDown, .rightMouseUp])
        refreshStatusIcon()
    }

    public func refreshStatusIcon() {
        guard let button = statusItem.button else { return }
        button.appearsDisabled = false
        button.image = Self.makeMenuBarIcon(style: store.preferences.menuBarIconStyle)
    }

    public static func makeMenuBarIcon(style: MenuBarIconStyle) -> NSImage {
        switch style {
        case .clipboardRounded:
            let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
                NSColor.black.setStroke()
                NSColor.black.setFill()

                // Board outline matching 1.45pt native macOS menu bar stroke weight
                let boardRect = NSRect(x: 3.9, y: 2.3, width: 10.2, height: 12.2)
                let boardPath = NSBezierPath(roundedRect: boardRect, xRadius: 2.5, yRadius: 2.5)
                boardPath.lineWidth = 1.45
                boardPath.stroke()

                // Top clip pill
                let clipRect = NSRect(x: 6.4, y: 13.5, width: 5.2, height: 2.3)
                NSBezierPath(roundedRect: clipRect, xRadius: 1.15, yRadius: 1.15).fill()

                // Two crisp content lines
                let line1 = NSRect(x: 6.2, y: 9.0, width: 5.6, height: 1.35)
                let line2 = NSRect(x: 6.2, y: 6.1, width: 3.9, height: 1.35)
                NSBezierPath(roundedRect: line1, xRadius: 0.67, yRadius: 0.67).fill()
                NSBezierPath(roundedRect: line2, xRadius: 0.67, yRadius: 0.67).fill()
                return true
            }
            img.isTemplate = true
            return img

        case .clipboardCircle:
            let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
                let cx: CGFloat = 9.0
                let cy: CGFloat = 9.0
                let r: CGFloat = 6.25

                NSColor.black.setStroke()
                NSColor.black.setFill()

                let ring = NSBezierPath(ovalIn: NSRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
                ring.lineWidth = 1.45
                ring.stroke()

                // Minimal inner clipboard lines
                let topTab = NSRect(x: cx - 2.2, y: cy + 2.3, width: 4.4, height: 1.4)
                let midBar = NSRect(x: cx - 3.1, y: cy - 0.5, width: 6.2, height: 1.35)
                let botBar = NSRect(x: cx - 3.1, y: cy - 3.0, width: 4.2, height: 1.35)
                NSBezierPath(roundedRect: topTab, xRadius: 0.7, yRadius: 0.7).fill()
                NSBezierPath(roundedRect: midBar, xRadius: 0.67, yRadius: 0.67).fill()
                NSBezierPath(roundedRect: botBar, xRadius: 0.67, yRadius: 0.67).fill()
                return true
            }
            img.isTemplate = true
            return img

        case .stackedCards:
            let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
                NSColor.black.setStroke()
                NSColor.black.setFill()

                // Front card
                let front = NSRect(x: 3.2, y: 3.0, width: 9.8, height: 9.8)
                let frontPath = NSBezierPath(roundedRect: front, xRadius: 2.3, yRadius: 2.3)
                frontPath.lineWidth = 1.45
                frontPath.stroke()

                // Back card L-arc
                let backPath = NSBezierPath()
                backPath.move(to: NSPoint(x: 6.4, y: 14.8))
                backPath.line(to: NSPoint(x: 12.6, y: 14.8))
                backPath.appendArc(
                    withCenter: NSPoint(x: 12.6, y: 12.6),
                    radius: 2.2,
                    startAngle: 90,
                    endAngle: 0,
                    clockwise: true
                )
                backPath.line(to: NSPoint(x: 14.8, y: 6.4))
                backPath.lineWidth = 1.45
                backPath.lineCapStyle = .round
                backPath.stroke()
                return true
            }
            img.isTemplate = true
            return img
        }
    }

    @objc private func handleStatusItemClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePanel(sender)
            return
        }

        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            if isPanelVisible { closePopover() }
            showQuickContextMenu(on: sender)
        } else {
            togglePanel(sender)
        }
    }

    public func toggleFromHotKey() {
        guard let button = statusItem.button else { return }
        togglePanel(button)
    }

    private func togglePanel(_ sender: NSStatusBarButton) {
        if isPanelVisible {
            closePopover()
        } else {
            openPanel(below: sender)
        }
    }

    private func openPanel(below button: NSStatusBarButton) {
        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousFrontmostApp = front
        }

        store.previewingItem = nil
        store.copiedFeedbackItemID = nil
        if store.selectedItemID == nil || !store.filteredItems.contains(where: { $0.id == store.selectedItemID }) {
            store.selectedItemID = store.filteredItems.first?.id
        }

        hostingView.invalidateIntrinsicContentSize()
        hostingView.layoutSubtreeIfNeeded()
        let cardSize = hostingView.fittingSize
        let frame = anchoredWindowFrame(forCardSize: cardSize, below: button)

        panel.setFrame(frame, display: true)
        panel.alphaValue = 1.0
        panel.makeFirstResponder(nil)
        panel.makeKeyAndOrderFront(nil)
        isPanelVisible = true
        button.highlight(true)

        installDismissMonitors()
    }

    public func closePopover() {
        guard isPanelVisible else { return }
        isPanelVisible = false
        statusItem.button?.highlight(false)
        removeDismissMonitors()
        panel.orderOut(nil)
        store.previewingItem = nil
    }

    private func syncPanelHeightIfNeeded() {
        guard isPanelVisible, let button = statusItem.button, button.window != nil else { return }
        hostingView.invalidateIntrinsicContentSize()
        hostingView.layoutSubtreeIfNeeded()
        let cardSize = hostingView.fittingSize
        let nextFrame = anchoredWindowFrame(forCardSize: cardSize, below: button)
        if abs(nextFrame.height - panel.frame.height) > 0.5 {
            panel.setFrame(nextFrame, display: true)
            panel.contentView?.needsLayout = true
            panel.contentView?.layoutSubtreeIfNeeded()
        }
    }

    private func anchoredWindowFrame(forCardSize cardSize: NSSize, below button: NSStatusBarButton) -> NSRect {
        let totalWidth = cardSize.width + Self.shadowMarginSide * 2
        let totalHeight = cardSize.height + Self.shadowMarginTop + Self.shadowMarginBottom

        guard let buttonWindow = button.window else {
            return NSRect(origin: .zero, size: NSSize(width: totalWidth, height: totalHeight))
        }

        let buttonScreenRect = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let screenFrame = buttonWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        var cardOriginX = round(buttonScreenRect.midX - cardSize.width / 2.0)
        cardOriginX = min(cardOriginX, screenFrame.maxX - cardSize.width - 8.0)
        cardOriginX = max(cardOriginX, screenFrame.minX + 8.0)

        let windowOriginX = cardOriginX - Self.shadowMarginSide
        let windowOriginY = round(buttonScreenRect.minY - totalHeight)
        exteriorShadowView?.cardFrameInSelf = NSRect(
            x: Self.shadowMarginSide,
            y: Self.shadowMarginBottom,
            width: cardSize.width,
            height: cardSize.height
        )
        return NSRect(x: windowOriginX, y: windowOriginY, width: totalWidth, height: totalHeight)
    }

    private func isMouseOverStatusButton(_ screenPoint: NSPoint) -> Bool {
        guard let button = statusItem.button, let win = button.window else { return false }
        let rect = win.convertToScreen(button.convert(button.bounds, to: nil)).insetBy(dx: -4, dy: -4)
        return rect.contains(screenPoint)
    }

    private func installDismissMonitors() {
        removeDismissMonitors()

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            let clickLocation = NSEvent.mouseLocation
            Task { @MainActor [weak self] in
                guard let self, self.isPanelVisible else { return }
                if self.isMouseOverStatusButton(clickLocation) || self.panel.frame.contains(clickLocation) {
                    return
                }
                self.closePopover()
            }
        }

        workspaceActivateObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let activatedPID = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated {
                guard let self, self.isPanelVisible else { return }
                if let pid = activatedPID, pid != ProcessInfo.processInfo.processIdentifier {
                    self.closePopover()
                }
            }
        }
    }

    private func removeDismissMonitors() {
        if let monitor = globalClickMonitor {
            NSEvent.removeMonitor(monitor)
            globalClickMonitor = nil
        }
        if let obs = workspaceActivateObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            workspaceActivateObserver = nil
        }
    }

    // MARK: - Right-Click Context Menu

    private func showQuickContextMenu(on button: NSStatusBarButton) {
        let menu = NSMenu()

        let pauseTitle = store.preferences.isCapturePaused ? "Resume Clipboard Capture" : "Pause Clipboard Capture"
        let pauseItem = NSMenuItem(title: pauseTitle, action: #selector(togglePauseAction), keyEquivalent: "")
        pauseItem.target = self
        menu.addItem(pauseItem)

        let clearItem = NSMenuItem(title: "Clear Unpinned History", action: #selector(clearUnpinnedAction), keyEquivalent: "")
        clearItem.target = self
        clearItem.isEnabled = store.unpinnedCount > 0
        menu.addItem(clearItem)

        let iconMenu = NSMenu()
        let currentStyle = store.preferences.menuBarIconStyle
        for style in MenuBarIconStyle.allCases {
            let item = NSMenuItem(title: style.title, action: #selector(selectIconStyleAction(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = style.rawValue
            item.state = (style == currentStyle) ? .on : .off
            iconMenu.addItem(item)
        }
        let iconSubmenuItem = NSMenuItem(title: "Menu Bar Icon", action: nil, keyEquivalent: "")
        iconSubmenuItem.submenu = iconMenu
        menu.addItem(iconSubmenuItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit ClipBar", action: #selector(quitAppAction), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        button.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func togglePauseAction() {
        store.preferences.setCapturePaused(!store.preferences.isCapturePaused)
    }

    @objc private func clearUnpinnedAction() {
        store.clearUnpinned()
    }

    @objc private func selectIconStyleAction(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let style = MenuBarIconStyle(rawValue: raw) else { return }
        store.preferences.setMenuBarIconStyle(style)
    }

    @objc private func quitAppAction() {
        NSApplication.shared.terminate(nil)
    }
}
