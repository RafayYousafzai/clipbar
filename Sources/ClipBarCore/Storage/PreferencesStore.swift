import Foundation
import Observation
import ServiceManagement

public enum MenuBarIconStyle: String, CaseIterable, Codable, Sendable {
    case clipboardRounded
    case clipboardCircle
    case stackedCards

    public var title: String {
        switch self {
        case .clipboardRounded: return "Clipboard"
        case .clipboardCircle: return "Clipboard Circle"
        case .stackedCards: return "Stacked Cards"
        }
    }
}

public extension Notification.Name {
    static let clipBarIconStyleDidChange = Notification.Name("com.rafay.clipbar.iconStyleDidChange")
    static let clipBarHotKeySettingDidChange = Notification.Name("com.rafay.clipbar.hotKeySettingDidChange")
}

@Observable
@MainActor
public final class PreferencesStore {
    public static let availableHistoryLimits: [Int] = [25, 50, 100, 200]

    private enum Keys {
        static let maxHistoryCount = "maxHistoryCount"
        static let isCapturePaused = "isCapturePaused"
        static let pasteDirectlyOnSelect = "pasteDirectlyOnSelect"
        static let globalHotKeyEnabled = "globalHotKeyEnabled"
        static let menuBarIconStyle = "menuBarIconStyle"
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let ioQueue = DispatchQueue(label: "com.rafay.clipbar.prefs", qos: .utility)

    @ObservationIgnored public var onMaxHistoryChanged: ((Int) -> Void)?
    @ObservationIgnored public var onCapturePausedChanged: ((Bool) -> Void)?

    public private(set) var maxHistoryCount: Int
    public private(set) var isCapturePaused: Bool
    public private(set) var pasteDirectlyOnSelect: Bool
    public private(set) var globalHotKeyEnabled: Bool
    public private(set) var menuBarIconStyle: MenuBarIconStyle

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        let storedLimit = defaults.integer(forKey: Keys.maxHistoryCount)
        self.maxHistoryCount = storedLimit > 0 ? storedLimit : 50
        self.isCapturePaused = defaults.bool(forKey: Keys.isCapturePaused)
        self.pasteDirectlyOnSelect = defaults.bool(forKey: Keys.pasteDirectlyOnSelect)
        if defaults.object(forKey: Keys.globalHotKeyEnabled) == nil {
            self.globalHotKeyEnabled = true
        } else {
            self.globalHotKeyEnabled = defaults.bool(forKey: Keys.globalHotKeyEnabled)
        }
        if let raw = defaults.string(forKey: Keys.menuBarIconStyle),
           let parsed = MenuBarIconStyle(rawValue: raw) {
            self.menuBarIconStyle = parsed
        } else {
            self.menuBarIconStyle = .clipboardRounded
        }
    }

    public func setMaxHistoryCount(_ count: Int) {
        let clamped = max(5, count)
        guard maxHistoryCount != clamped else { return }
        maxHistoryCount = clamped
        persistAsync(clamped, forKey: Keys.maxHistoryCount)
        onMaxHistoryChanged?(clamped)
    }

    public func setCapturePaused(_ paused: Bool) {
        guard isCapturePaused != paused else { return }
        isCapturePaused = paused
        persistAsync(paused, forKey: Keys.isCapturePaused)
        onCapturePausedChanged?(paused)
    }

    public func setPasteDirectlyOnSelect(_ enabled: Bool) {
        guard pasteDirectlyOnSelect != enabled else { return }
        pasteDirectlyOnSelect = enabled
        persistAsync(enabled, forKey: Keys.pasteDirectlyOnSelect)
    }

    public func setGlobalHotKeyEnabled(_ enabled: Bool) {
        guard globalHotKeyEnabled != enabled else { return }
        globalHotKeyEnabled = enabled
        persistAsync(enabled, forKey: Keys.globalHotKeyEnabled)
        NotificationCenter.default.post(name: .clipBarHotKeySettingDidChange, object: nil)
    }

    public func setMenuBarIconStyle(_ style: MenuBarIconStyle) {
        guard menuBarIconStyle != style else { return }
        menuBarIconStyle = style
        persistAsync(style.rawValue, forKey: Keys.menuBarIconStyle)
        NotificationCenter.default.post(name: .clipBarIconStyleDidChange, object: nil)
    }

    public var launchAtLoginEnabled: Bool {
        get {
            SMAppService.mainApp.status == .enabled
        }
        set {
            do {
                if newValue {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                // Ignore registration failure when running unbundled during swift test
            }
        }
    }

    private func persistAsync(_ value: Sendable, forKey key: String) {
        nonisolated(unsafe) let targetDefaults = defaults
        ioQueue.async {
            targetDefaults.set(value, forKey: key)
        }
    }
}
