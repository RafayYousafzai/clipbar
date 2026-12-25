import AppKit
import Combine

/// The app's icon in the menu bar, which the user can hide. Opening the app again (Spotlight, Applications)
/// is the way back in, so the panel also has to find a place without the icon.
/// Every BarKit app with a menu bar icon has this same file; change it in all of them.
@MainActor
public final class MenuBarIcon: NSObject, ObservableObject {
    private static let wantedKey = "showInMenuBar"
    private static let explainedKey = "menuBarHidingExplained"

    let statusItem: NSStatusItem
    /// The user's choice.
    @Published private(set) var isWanted: Bool
    /// Shows the icon for a while even if the user hides it, for example during a recording.
    var isNeeded = false {
        didSet { if isNeeded != oldValue { apply() } }
    }
    /// Called when the user hides the icon, to close what hangs under it.
    var onHide: (() -> Void)?

    private let defaults: UserDefaults
    private let note: String

    /// `note` is an extra sentence for the message shown the first time the icon is hidden.
    init(note: String = "", defaults: UserDefaults = .standard) {
        self.note = note
        self.defaults = defaults
        isWanted = defaults.object(forKey: Self.wantedKey) as? Bool ?? true
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        apply()
    }

    var isVisible: Bool { isWanted || isNeeded }

    /// A hidden app that the user opens by hand has to show something; at login it stays silent.
    var shouldOpenAtLaunch: Bool { !isWanted && !Self.isLoginLaunch }

    func setWanted(_ wanted: Bool) {
        guard wanted != isWanted else { return }
        isWanted = wanted
        defaults.set(wanted, forKey: Self.wantedKey)
        apply()
        guard !wanted else { return }
        onHide?()
        guard !defaults.bool(forKey: Self.explainedKey) else { return }
        defaults.set(true, forKey: Self.explainedKey)
        // Later, so a menu that is still open can close first.
        DispatchQueue.main.async { [weak self] in self?.explain() }
    }

    /// "Hide from Menu Bar", for the right-click menu.
    func makeHideItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Hide from Menu Bar", action: #selector(hide), keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func hide() { setWanted(false) }

    private func apply() { statusItem.isVisible = isVisible }

    private func explain() {
        let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? ProcessInfo.processInfo.processName
        let alert = NSAlert()
        alert.messageText = "\(name) is hidden from the menu bar"
        alert.informativeText = "It keeps working. To get back to it, open \(name) again from Spotlight or your Applications folder."
            + (note.isEmpty ? "" : " " + note)
        alert.addButton(withTitle: "OK")
        NSApp.activate()
        alert.runModal()
    }

    // MARK: - Placing the panel

    /// Where a card of this size goes: under the icon, or at the top right of the screen when there is no icon.
    /// `screen` is where the panel already is; a panel that opens uses the screen with the pointer.
    func cardFrame(size: NSSize, gap: CGFloat, on screen: NSScreen? = nil) -> NSRect {
        if let icon = iconOnScreen {
            return Self.cardFrame(size: size, under: icon.rect, in: icon.screen.visibleFrame, gap: gap)
        }
        let pointer = NSEvent.mouseLocation
        let screen = screen ?? NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? .zero
        return Self.cardFrame(size: size, under: NSRect(x: area.maxX, y: area.maxY, width: 0, height: 0), in: area, gap: gap)
    }

    static func cardFrame(size: NSSize, under icon: NSRect, in area: NSRect, gap: CGFloat) -> NSRect {
        var x = (icon.midX - size.width / 2).rounded()
        x = min(x, area.maxX - size.width - 8)
        x = max(x, area.minX + 8)
        return NSRect(x: x, y: (icon.minY - size.height - gap).rounded(), width: size.width, height: size.height)
    }

    /// True when the point is on the icon, so a click there isn't also taken as a click outside the panel.
    func contains(_ point: NSPoint) -> Bool {
        iconOnScreen?.rect.insetBy(dx: -4, dy: -4).contains(point) ?? false
    }

    private var iconOnScreen: (rect: NSRect, screen: NSScreen)? {
        guard isVisible, let button = statusItem.button, let window = button.window, let screen = window.screen else { return nil }
        let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
        return screen.frame.intersects(rect) ? (rect, screen) : nil
    }

    // MARK: - Launch

    /// True when the app was most likely started by "Open at Login": the user's session (its `loginwindow`
    /// process) began only moments ago. macOS doesn't say how an app was started.
    private static var isLoginLaunch: Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.loginwindow").contains { app in
            var info = kinfo_proc()
            var size = MemoryLayout<kinfo_proc>.stride
            var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, app.processIdentifier]
            guard sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return false }
            let started = info.kp_proc.p_un.__p_starttime
            return Date().timeIntervalSince1970 - TimeInterval(started.tv_sec) < 180
        }
    }
}
