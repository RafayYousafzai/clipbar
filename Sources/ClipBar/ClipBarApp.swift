import AppKit
import ClipBarCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var store: ClipboardStore?
    private var statusBar: StatusBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if MoveToApplications.offerIfNeeded() { return }

        let clipboardStore = ClipboardStore()
        clipboardStore.startMonitoring()

        self.store = clipboardStore
        self.statusBar = StatusBarController(store: clipboardStore)
    }

    /// Opening the app again (Spotlight, Applications) shows the panel, also when the menu bar icon is hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        statusBar?.reopen()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        store?.shutdown()
    }
}

@main
enum ClipBarMain {
    @MainActor
    private static var retainedDelegate: AppDelegate?

    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        retainedDelegate = delegate
        app.delegate = delegate
        app.run()
    }
}
