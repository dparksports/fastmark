import AppKit

enum ReadingFontStyle: String {
    case sans = "sans"
    case serif = "serif"
}

enum AppearancePreference: String {
    case system = "system"
    case light = "light"
    case dark = "dark"
}

/// Persistent user preferences stored in `UserDefaults`.
final class AppSettings {
    static let shared = AppSettings()
    static let didChangeNotification = Notification.Name("FastmarkSettingsDidChange")

    private let defaults = UserDefaults.standard

    private enum Key {
        static let zoom = "reading.zoom"
        static let fontStyle = "reading.fontStyle"
        static let appearance = "ui.appearance"
        static let lastFolder = "state.lastFolder"
        static let lastFile = "state.lastFile"
        static let showSidebar = "ui.showSidebar"
        static let showOutline = "ui.showOutline"
    }

    var zoom: CGFloat {
        get {
            let v = defaults.double(forKey: Key.zoom)
            return v > 0.4 ? CGFloat(v) : 1.0
        }
        set {
            let clamped = max(0.7, min(newValue, 2.2))
            defaults.set(Double(clamped), forKey: Key.zoom)
            postChange()
        }
    }

    var fontStyle: ReadingFontStyle {
        get {
            guard let raw = defaults.string(forKey: Key.fontStyle),
                  let style = ReadingFontStyle(rawValue: raw) else { return .sans }
            return style
        }
        set {
            defaults.set(newValue.rawValue, forKey: Key.fontStyle)
            postChange()
        }
    }

    var appearance: AppearancePreference {
        get {
            guard let raw = defaults.string(forKey: Key.appearance),
                  let pref = AppearancePreference(rawValue: raw) else { return .system }
            return pref
        }
        set {
            defaults.set(newValue.rawValue, forKey: Key.appearance)
            applyAppearance()
            postChange()
        }
    }

    var lastFolderURL: URL? {
        get { defaults.string(forKey: Key.lastFolder).map { URL(fileURLWithPath: $0) } }
        set { defaults.set(newValue?.path, forKey: Key.lastFolder) }
    }

    var lastFileURL: URL? {
        get { defaults.string(forKey: Key.lastFile).map { URL(fileURLWithPath: $0) } }
        set { defaults.set(newValue?.path, forKey: Key.lastFile) }
    }

    func readingByte(for url: URL) -> UInt32? {
        let map = defaults.dictionary(forKey: "state.readingBytes") as? [String: NSNumber]
        return map?[url.standardizedFileURL.path]?.uint32Value
    }

    func setReadingByte(_ byte: UInt32, for url: URL) {
        var map = (defaults.dictionary(forKey: "state.readingBytes") as? [String: NSNumber]) ?? [:]
        if map.count > 50 {
            map.removeAll(keepingCapacity: true)
        }
        map[url.standardizedFileURL.path] = NSNumber(value: byte)
        defaults.set(map, forKey: "state.readingBytes")
    }

    var showSidebar: Bool {
        get { defaults.object(forKey: Key.showSidebar) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.showSidebar) }
    }

    var showOutline: Bool {
        get { defaults.object(forKey: Key.showOutline) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.showOutline) }
    }

    func applyAppearance() {
        switch appearance {
        case .system:
            NSApp.appearance = nil
        case .light:
            NSApp.appearance = NSAppearance(named: .aqua)
        case .dark:
            NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    private func postChange() {
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }
}
