//
//  CustomHomeModels.swift
//  Vela
//
//  Settings model for the customizable new-tab homepage (native shelf,
//  user-supplied HTML document, or custom URL).
//

import Foundation

public enum HomePageMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case native
    case customHTML
    case customURL

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .native: return String(localized: "原生主页", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .customHTML: return String(localized: "自定义 HTML", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .customURL: return String(localized: "自定义网址", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        }
    }

    public var symbolName: String {
        switch self {
        case .native: return "square.grid.2x2"
        case .customHTML: return "chevron.left.forwardslash.chevron.right"
        case .customURL: return "globe"
        }
    }
}

public struct CustomHomeSettings: Codable, Equatable, Sendable {
    public var mode: HomePageMode
    public var customURL: String
    public var transparentBackground: Bool
    public var applyToPrivateTabs: Bool
    /// Bumped whenever the local HTML file changes so open home tabs reload.
    public var contentStamp: Double

    public init(
        mode: HomePageMode = .native,
        customURL: String = "",
        transparentBackground: Bool = true,
        applyToPrivateTabs: Bool = false,
        contentStamp: Double = 0
    ) {
        self.mode = mode
        self.customURL = customURL
        self.transparentBackground = transparentBackground
        self.applyToPrivateTabs = applyToPrivateTabs
        self.contentStamp = contentStamp
    }

    public static let `default` = CustomHomeSettings()

    public var normalizedCustomURL: URL? {
        let trimmed = customURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let candidate = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: candidate),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = url.host,
              !host.isEmpty else {
            return nil
        }
        return url
    }

    public func isCustomActive(isPrivate: Bool) -> Bool {
        guard mode != .native else { return false }
        if isPrivate && !applyToPrivateTabs { return false }
        if mode == .customURL {
            return normalizedCustomURL != nil
        }
        return true
    }
}
