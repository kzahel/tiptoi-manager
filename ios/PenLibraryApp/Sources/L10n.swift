import Foundation
import PenLibraryCore
import SwiftUI

public enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case system = "system"
    case en = "en"
    case de = "de"
    case fr = "fr"
    case it = "it"

    public var id: String { rawValue }

    public static func parse(_ raw: String?) -> AppLanguage {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !trimmed.isEmpty else {
            return .system
        }
        return allCases.first(where: { $0.rawValue == trimmed }) ?? .system
    }

    /// Native display name for the language picker (or localized "System language" for `.system`).
    public func displayName(using l10n: L10n) -> String {
        switch self {
        case .system: return l10n.s("ios_language_system")
        case .en: return "English"
        case .de: return "Deutsch"
        case .fr: return "Français"
        case .it: return "Italiano"
        }
    }

    public func resolvedCode(preferredLocalizations: [String] = Bundle.main.preferredLocalizations) -> String {
        switch self {
        case .en, .de, .fr, .it:
            return rawValue
        case .system:
            for tag in preferredLocalizations {
                let prefix = String(tag.prefix(2)).lowercased()
                if ["en", "de", "fr", "it"].contains(prefix) {
                    return prefix
                }
            }
            return "en"
        }
    }
}

/// Live in-app localization resolver backed by compiled `.lproj/Localizable.strings` and `.stringsdict`.
/// Switching `AppLanguage` takes effect immediately across SwiftUI views without restarting the app.
public struct L10n: @unchecked Sendable {
    public let language: AppLanguage
    public let languageCode: String
    public let bundle: Bundle
    public let locale: Locale

    public init(language: AppLanguage = .system, mainBundle: Bundle = .main) {
        self.language = language
        let code = language.resolvedCode(preferredLocalizations: mainBundle.preferredLocalizations)
        self.languageCode = code
        if let path = mainBundle.path(forResource: code, ofType: "lproj"),
           let localized = Bundle(path: path) {
            self.bundle = localized
        } else if let enPath = mainBundle.path(forResource: "en", ofType: "lproj"),
                  let enBundle = Bundle(path: enPath) {
            self.bundle = enBundle
        } else {
            self.bundle = mainBundle
        }
        self.locale = Locale(identifier: code)
    }

    public func s(_ key: String) -> String {
        bundle.localizedString(forKey: key, value: nil, table: nil)
    }

    public func f(_ key: String, _ args: CVarArg...) -> String {
        let format = s(key)
        return String(format: format, locale: locale, arguments: args)
    }

    public func plural(_ key: String, _ args: CVarArg...) -> String {
        let format = bundle.localizedString(forKey: key, value: nil, table: nil)
        return String(format: format, locale: locale, arguments: args)
    }

    public func formatBytes(_ bytes: Int64) -> String {
        let clamped = max(0, bytes)
        let gbThreshold: Int64 = 1_000_000_000
        if clamped >= gbThreshold {
            let gb = Double(clamped) / 1_000_000_000.0
            return f("ui_gb", gb)
        }
        let mb = Double(clamped) / 1_000_000.0
        if mb >= 0.1 || clamped == 0 {
            return f("ui_mb", mb)
        }
        return f("ui_mb", 0.1)
    }

    public func formatDate(_ epochMs: Int64) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(epochMs) / 1000.0)
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    public func formatDateTime(_ epochMs: Int64) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(epochMs) / 1000.0)
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    public func demoCopy() -> DemoCopy {
        DemoCopy(
            homePenName: s("demo_home"),
            travelPenName: s("demo_travel"),
            forestTitle: s("demo_forest"),
            spaceTitle: s("demo_space"),
            musicTitle: s("demo_music"),
            series: s("demo_series"),
            description: s("demo_description")
        )
    }

    public func productKindLabel(_ kind: ProductKind) -> String {
        switch kind {
        case .book: return s("kind_book")
        case .game: return s("kind_game")
        case .audio: return s("kind_audio")
        case .custom: return s("kind_custom")
        case .title: return s("kind_title")
        }
    }

    public func catalogLanguageName(_ lang: CatalogLanguage) -> String {
        switch lang {
        case .de: return s("catalog_language_de")
        case .fr: return s("catalog_language_fr")
        case .it: return s("catalog_language_it")
        }
    }

    public func themeLabel(_ pref: ThemePreference) -> String {
        switch pref {
        case .system: return s("more_theme_system")
        case .light: return s("more_theme_light")
        case .dark: return s("more_theme_dark")
        }
    }

    public func retentionLabel(_ ret: AudioRetention) -> String {
        switch ret {
        case .transferOnly: return s("label_transfer_only")
        case .keep: return s("label_keep_downloads")
        }
    }

    public func penSortLabel(_ sort: PenSort) -> String {
        switch sort {
        case .title: return s("label_title")
        case .largest: return s("pen_sort_largest")
        case .newest: return s("pen_sort_newest")
        case .oldest: return s("pen_sort_oldest")
        }
    }
}

private struct L10nKey: EnvironmentKey {
    static let defaultValue = L10n(language: .system)
}

public extension EnvironmentValues {
    var l10n: L10n {
        get { self[L10nKey.self] }
        set { self[L10nKey.self] = newValue }
    }
}
