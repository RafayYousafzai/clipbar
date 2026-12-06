import AppKit

@MainActor
public final class AppIconCache {
    public static let shared = AppIconCache()

    private var iconsByBundleID: [String: NSImage] = [:]

    private init() {}

    public func icon(forBundleID bundleID: String?) -> NSImage? {
        guard let bundleID, !bundleID.isEmpty else { return nil }
        if let cached = iconsByBundleID[bundleID] {
            return cached
        }
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return nil
        }
        let icon = NSWorkspace.shared.icon(forFile: appURL.path)
        icon.size = NSSize(width: 16, height: 16)
        iconsByBundleID[bundleID] = icon
        return icon
    }
}
