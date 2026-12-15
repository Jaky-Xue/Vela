//
//  PermissionModels.swift
//  Vela
//
//  What a site asked for, what the browser answered, and how long that answer
//  lasts. The record is the value the 网站权限 screen reads as 访问记录.
//

import Foundation

/// The answer a site received.
public enum SitePermissionDecision: String, Codable, Sendable, CaseIterable {
    case allowed
    case denied

    public var displayName: String {
        switch self {
        case .allowed: return String(localized: "允许", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .denied: return String(localized: "拒绝", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        }
    }
}

/// How long the answer applies.
///
/// The distinction is the whole point of the log: "允许一次" and "这个网站永远
/// 允许" look identical on screen until the next visit, so the record says which
/// one happened.
public enum SitePermissionScope: String, Codable, Sendable, CaseIterable {
    /// The answer applied to the one request and was not remembered.
    case once
    /// Held for the rest of this session, including relaunch-free tab closure.
    case session
    /// Stored against the site in 设置 ▸ 网站权限.
    case site
    /// The request never reached a prompt: the site or global default decided it.
    case `default`

    public var displayName: String {
        switch self {
        case .once: return String(localized: "一次", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .session: return String(localized: "本次会话", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .site: return String(localized: "此网站", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .default: return String(localized: "默认规则", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        }
    }
}

/// What kind of permission event occurred.
public enum SitePermissionEventType: String, Codable, Sendable, CaseIterable {
    case request
    case usage
    case systemDenied

    public var displayName: String {
        switch self {
        case .request: return String(localized: "请求授权", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .usage: return String(localized: "实际调用", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .systemDenied: return String(localized: "系统未授权", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        }
    }
}

/// One line in the access record.
public struct SitePermissionRecord: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var host: String
    public var kind: SitePermissionKind
    public var decision: SitePermissionDecision
    public var scope: SitePermissionScope
    public var createdAt: Date
    /// Optional for decode compatibility with older persisted records.
    public var pageURL: String?
    public var pageTitle: String?
    public var eventType: SitePermissionEventType?

    public init(
        id: UUID = UUID(),
        host: String,
        kind: SitePermissionKind,
        decision: SitePermissionDecision,
        scope: SitePermissionScope,
        createdAt: Date = Date(),
        pageURL: String? = nil,
        pageTitle: String? = nil,
        eventType: SitePermissionEventType? = nil
    ) {
        self.id = id
        self.host = host
        self.kind = kind
        self.decision = decision
        self.scope = scope
        self.createdAt = createdAt
        self.pageURL = pageURL
        self.pageTitle = pageTitle
        self.eventType = eventType
    }

    public var resolvedEventType: SitePermissionEventType {
        eventType ?? .request
    }

    /// Human-readable "where" summary combining page title and URL path.
    public var locationDisplay: String {
        let title = pageTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let pathSummary: String = {
            guard let raw = pageURL, let url = URL(string: raw) else { return "" }
            let path = url.path
            if path.isEmpty || path == "/" {
                return url.host ?? host
            }
            return "\(url.host ?? host)\(path)"
        }()

        if !title.isEmpty && !pathSummary.isEmpty {
            return "\(title) · \(pathSummary)"
        }
        if !pathSummary.isEmpty {
            return pathSummary
        }
        if !title.isEmpty {
            return title
        }
        return host
    }
}
