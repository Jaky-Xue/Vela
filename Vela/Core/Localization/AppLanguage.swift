//
//  AppLanguage.swift
//  Vela
//
//  In-app language selection and immediate runtime locale & bundle resolution.
//
//  iOS hides the per-app "Preferred Language" row inside System Settings
//  whenever a device only has one system language configured, which left
//  Vela's language button jumping to an empty Settings screen. Managing the
//  selection in-app lets users switch among all 16 bundled localizations
//  immediately without restarting:
//  - `AppLocalization.currentBundle` resolves the exact `<lang>.lproj` child
//    bundle inside `Bundle.main` so every `String(localized:bundle:locale:)`
//    call immediately reads the newly chosen language table instead of the
//    launch-time cached localization.
//  - `Bundle.main` is lightly subclassed once via `object_setClass` so any
//    `Bundle.main.localizedString(forKey:value:table:)` lookup also forwards
//    to the active `.lproj` bundle immediately.
//  - `AppleLanguages` in `UserDefaults` is mirrored so UIKit/WebKit system
//    controls and subsequent cold launches remain consistent.
//

import Foundation
import ObjectiveC
import SwiftUI
import os

public enum AppLanguage: String, CaseIterable, Identifiable, Codable, Sendable {
    case system = "system"
    case zhHans = "zh-Hans"
    case zhHantTW = "zh-Hant-TW"
    case zhHantHK = "zh-Hant-HK"
    case en = "en"
    case ja = "ja"
    case ko = "ko"
    case fr = "fr"
    case es = "es"
    case ptBR = "pt-BR"
    case de = "de"
    case it = "it"
    case ru = "ru"
    case ar = "ar"
    case hi = "hi"
    case id = "id"
    case tr = "tr"

    public var id: String { rawValue }

    /// Every concrete language bundled in `Localizable.xcstrings`, excluding `.system`.
    public static var bundledLanguages: [AppLanguage] {
        allCases.filter { $0 != .system }
    }

    /// Always written in the language itself so a user who switches to an
    /// unfamiliar script can always identify and switch back to their own.
    public var nativeName: String {
        switch self {
        case .system:
            return String(
                localized: "跟随系统",
                bundle: AppLocalization.currentBundle,
                locale: AppLocalization.currentLocale
            )
        case .zhHans: return "简体中文"
        case .zhHantTW: return "繁體中文（台灣）"
        case .zhHantHK: return "繁體中文（香港）"
        case .en: return "English"
        case .ja: return "日本語"
        case .ko: return "한국어"
        case .fr: return "Français"
        case .es: return "Español"
        case .ptBR: return "Português (Brasil)"
        case .de: return "Deutsch"
        case .it: return "Italiano"
        case .ru: return "Русский"
        case .ar: return "العربية"
        case .hi: return "हिन्दी"
        case .id: return "Bahasa Indonesia"
        case .tr: return "Türkçe"
        }
    }

    /// The language's name translated into the currently active app locale,
    /// shown as a secondary caption when it differs from `nativeName`.
    public func localizedName(in locale: Locale) -> String? {
        guard self != .system else { return nil }
        guard let name = locale.localizedString(forIdentifier: rawValue),
              !name.isEmpty,
              name.caseInsensitiveCompare(nativeName) != .orderedSame else {
            return nil
        }
        return name
    }

    /// Explicit `Locale` when overridden, or `nil` when following the system.
    public var explicitLocale: Locale? {
        guard self != .system else { return nil }
        return Locale(identifier: rawValue)
    }

    /// Concrete `Locale` used by SwiftUI `.environment(\.locale, ...)` and
    /// `String(localized:bundle:locale:)`.
    public func resolvedLocale(using defaults: UserDefaults = .standard) -> Locale {
        if let explicitLocale {
            return explicitLocale
        }
        return AppLocalization.systemPreferredLocale(from: defaults)
    }

    /// Layout direction for SwiftUI views (RTL for Arabic, LTR otherwise).
    public func resolvedLayoutDirection(using defaults: UserDefaults = .standard) -> LayoutDirection {
        let locale = resolvedLocale(using: defaults)
        let direction = Locale.Language(identifier: locale.identifier).characterDirection
        return direction == .rightToLeft ? .rightToLeft : .leftToRight
    }

    /// Best-effort `Accept-Language` header value for auxiliary network requests
    /// such as search suggestions.
    public func acceptLanguageHeader(using defaults: UserDefaults = .standard) -> String {
        let identifier = resolvedLocale(using: defaults).identifier
            .replacingOccurrences(of: "_", with: "-")
        if identifier.lowercased().hasPrefix("en") {
            return "\(identifier),en;q=0.9"
        }
        return "\(identifier),en;q=0.8"
    }

    /// Short summary label shown on the "应用语言" row in General Settings.
    public var pickerSummary: String {
        switch self {
        case .system:
            return String(
                localized: "跟随系统",
                bundle: AppLocalization.currentBundle,
                locale: AppLocalization.currentLocale
            )
        default:
            return nativeName
        }
    }

    /// Whether the resolved language uses compact CJK labels.
    public func isCompactCJK(using defaults: UserDefaults = .standard) -> Bool {
        let code = resolvedLocale(using: defaults).language.languageCode?.identifier ?? ""
        return code == "zh" || code == "ja" || code == "ko"
    }
}

/// Subclass swapped onto `Bundle.main` once so direct `Bundle.main.localizedString`
/// lookups (including SwiftUI `LocalizedStringKey` and `NSLocalizedString`)
/// resolve against the live in-app `.lproj` bundle without requiring a relaunch.
private final class VelaLocalizedBundle: Bundle, @unchecked Sendable {
    override func localizedString(
        forKey key: String,
        value: String?,
        table tableName: String?
    ) -> String {
        if let subBundle = AppLocalization.resolvedSubBundle, subBundle !== self {
            return subBundle.localizedString(forKey: key, value: value, table: tableName)
        }
        return super.localizedString(forKey: key, value: value, table: tableName)
    }
}

/// Process-wide, thread-safe locale and `.lproj` bundle state updated
/// synchronously whenever `SettingsService.appLanguage` changes.
public enum AppLocalization {
    private struct State: @unchecked Sendable {
        var language: AppLanguage = .system
        var resolvedLocale: Locale = .autoupdatingCurrent
        var subBundle: Bundle? = nil
        var bundleForwardingInstalled: Bool = false
    }

    private static let lock = OSAllocatedUnfairLock(initialState: State())

    /// Current active `AppLanguage` selection (`.system` or a specific override).
    public static var currentLanguage: AppLanguage {
        lock.withLock { $0.language }
    }

    /// Current active `Locale` passed to `String(localized:bundle:locale:)` and
    /// locale-sensitive formatters.
    public static var currentLocale: Locale {
        lock.withLock { $0.resolvedLocale }
    }

    /// Concrete `.lproj` child bundle for the active language, or `Bundle.main`
    /// when no separate `.lproj` directory matches.
    public static var currentBundle: Bundle {
        lock.withLock { $0.subBundle } ?? .main
    }

    /// Internal accessor used by `VelaLocalizedBundle` to avoid re-entering
    /// `Bundle.main`.
    fileprivate static var resolvedSubBundle: Bundle? {
        lock.withLock { $0.subBundle }
    }

    /// Current resolved BCP-47 language code (e.g. `"zh-Hans"`, `"en"`).
    public static var currentLanguageIdentifier: String {
        currentLocale.identifier.replacingOccurrences(of: "_", with: "-")
    }

    /// Applies `language` immediately in memory (both `Locale` and `.lproj`
    /// `Bundle`) and mirrors it to `AppleLanguages` in `defaults`.
    public static func apply(
        _ language: AppLanguage,
        to defaults: UserDefaults = .standard,
        syncAppleLanguages: Bool = true
    ) {
        if syncAppleLanguages {
            if language == .system {
                defaults.removeObject(forKey: "AppleLanguages")
            } else {
                defaults.set([language.rawValue], forKey: "AppleLanguages")
            }
        }

        let resolvedLocale = language.resolvedLocale(using: defaults)
        let subBundle = resolveSubBundle(for: language, defaults: defaults)

        lock.withLock { state in
            if !state.bundleForwardingInstalled {
                state.bundleForwardingInstalled = true
                if object_getClass(Bundle.main) === Bundle.self {
                    object_setClass(Bundle.main, VelaLocalizedBundle.self)
                }
            }
            state.language = language
            state.resolvedLocale = resolvedLocale
            state.subBundle = subBundle
        }
    }

    /// Resolves the device's system preferred languages from `NSGlobalDomain`,
    /// ignoring any app-domain `AppleLanguages` override written earlier.
    public static func systemPreferredLanguages(from defaults: UserDefaults = .standard) -> [String] {
        if let globalLanguages = defaults.volatileDomain(forName: UserDefaults.globalDomain)["AppleLanguages"] as? [String],
           !globalLanguages.isEmpty {
            return globalLanguages
        }
        return Locale.preferredLanguages
    }

    /// Resolves the device's system preferred locale even when the process
    /// originally launched under an earlier `AppleLanguages` override.
    public static func systemPreferredLocale(from defaults: UserDefaults = .standard) -> Locale {
        if let first = systemPreferredLanguages(from: defaults).first, !first.isEmpty {
            return Locale(identifier: first)
        }
        return Locale.autoupdatingCurrent
    }

    /// Locates the compiled `<lang>.lproj` sub-bundle inside `Bundle.main`
    /// corresponding to `language`.
    private static func resolveSubBundle(
        for language: AppLanguage,
        defaults: UserDefaults
    ) -> Bundle? {
        let baseBundle = Bundle.main
        let preferences: [String] = language == .system
            ? systemPreferredLanguages(from: defaults)
            : [language.rawValue]

        var candidates: [String] = []
        if language != .system {
            candidates.append(language.rawValue)
        }
        let matched = Bundle.preferredLocalizations(
            from: baseBundle.localizations,
            forPreferences: preferences
        )
        candidates.append(contentsOf: matched)

        for code in candidates {
            if let path = baseBundle.path(forResource: code, ofType: "lproj"),
               let bundle = Bundle(path: path) {
                return bundle
            }
        }
        return nil
    }
}
