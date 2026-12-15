//
//  ProxyModels.swift
//  Vela
//
//  In-app proxy models built for iOS 17+ native `Network.ProxyConfiguration`.
//
//  Passwords never live in this document: they are stored per-profile in the
//  Keychain (`ThisDeviceOnly`) under `AppProxySettings.keychainService`.
//

import Foundation

public enum ProxyProtocol: String, Codable, CaseIterable, Identifiable, Sendable {
    case http
    case https
    case socks5

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .http: return "HTTP"
        case .https: return "HTTPS"
        case .socks5: return "SOCKS5"
        }
    }

    public var defaultPort: Int {
        switch self {
        case .http: return 8080
        case .https: return 8443
        case .socks5: return 1080
        }
    }
}

public enum ProxyRoutingMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case global
    case onlyMatchingDomains

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .global: return String(localized: "全局代理", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .onlyMatchingDomains: return String(localized: "仅指定域名", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        }
    }

    public var subtitle: String {
        switch self {
        case .global: return String(localized: "除绕过列表外，所有连接均经过代理", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .onlyMatchingDomains: return String(localized: "仅匹配列表中的域名经过代理，其余直连", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        }
    }
}

public struct ProxyProfile: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var protocolType: ProxyProtocol
    public var host: String
    public var port: Int
    public var requiresAuth: Bool
    public var username: String
    public var routingMode: ProxyRoutingMode
    public var bypassDomains: [String]
    public var matchDomains: [String]
    public var allowInsecureTLS: Bool
    public var updatedAt: Date

    public init(
        id: String = UUID().uuidString,
        name: String = "",
        protocolType: ProxyProtocol = .socks5,
        host: String = "",
        port: Int = 1080,
        requiresAuth: Bool = false,
        username: String = "",
        routingMode: ProxyRoutingMode = .global,
        bypassDomains: [String] = AppProxySettings.defaultBypassDomains,
        matchDomains: [String] = [],
        allowInsecureTLS: Bool = false,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.protocolType = protocolType
        self.host = host
        self.port = port
        self.requiresAuth = requiresAuth
        self.username = username
        self.routingMode = routingMode
        self.bypassDomains = bypassDomains
        self.matchDomains = matchDomains
        self.allowInsecureTLS = allowInsecureTLS
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, protocolType, host, port, requiresAuth, username
        case routingMode, bypassDomains, matchDomains, allowInsecureTLS, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        protocolType = try container.decode(ProxyProtocol.self, forKey: .protocolType)
        host = try container.decode(String.self, forKey: .host)
        port = try container.decode(Int.self, forKey: .port)
        requiresAuth = try container.decode(Bool.self, forKey: .requiresAuth)
        username = try container.decode(String.self, forKey: .username)
        routingMode = try container.decode(ProxyRoutingMode.self, forKey: .routingMode)
        bypassDomains = try container.decode([String].self, forKey: .bypassDomains)
        matchDomains = try container.decode([String].self, forKey: .matchDomains)
        allowInsecureTLS = try container.decodeIfPresent(Bool.self, forKey: .allowInsecureTLS) ?? false
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
    }

    public var cleanedHost: String {
        Self.extractHostAndPort(from: host).host
    }

    /// Extracts a normalized host and optional port from user input such as
    /// `"http://192.168.1.5:7890/path"`, `"[::1]:1080"`, or `"proxy.example.com"`.
    public static func extractHostAndPort(from raw: String) -> (host: String, port: Int?) {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = value.range(of: "://") {
            value = String(value[range.upperBound...])
        }
        if let slash = value.firstIndex(of: "/") {
            value = String(value[..<slash])
        }
        if let at = value.lastIndex(of: "@") {
            value = String(value[value.index(after: at)...])
        }
        if value.hasPrefix("["), let closeBracket = value.firstIndex(of: "]") {
            let ipv6 = String(value[value.index(after: value.startIndex)..<closeBracket])
            let remainder = value[value.index(after: closeBracket)...]
            if remainder.hasPrefix(":"),
               let parsedPort = Int(remainder.dropFirst()),
               (1...65_535).contains(parsedPort) {
                return (ipv6, parsedPort)
            }
            return (ipv6, nil)
        }
        // Single colon indicates host:port (multiple colons indicate raw IPv6).
        let colonIndices = value.indices.filter { value[$0] == ":" }
        if colonIndices.count == 1, let colon = colonIndices.first {
            let hostPart = String(value[..<colon])
            let portPart = String(value[value.index(after: colon)...])
            if !hostPart.isEmpty,
               let parsedPort = Int(portPart),
               (1...65_535).contains(parsedPort) {
                return (hostPart, parsedPort)
            }
        }
        return (value, nil)
    }

    public var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        let hostText = cleanedHost
        return hostText.isEmpty ? String(localized: "未命名代理", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : "\(hostText):\(port)"
    }

    public var endpointSummary: String {
        let hostText = cleanedHost.isEmpty ? "未填写地址" : cleanedHost
        return "\(protocolType.displayName) · \(hostText):\(port)"
    }
}

public struct AppProxySettings: Codable, Equatable, Sendable {
    public static let keychainService = "org.vela.browser.proxy"
    public static let defaultBypassDomains: [String] = [
        "localhost",
        "127.0.0.1",
        "::1",
        "*.local"
    ]

    public var enabled: Bool
    public var activeProfileId: String?
    public var profiles: [ProxyProfile]
    public var applyToAppServices: Bool
    /// When `false` (default), in-app proxy automatically pauses and yields
    /// whenever an external system proxy / VPN (such as Clash) is active,
    /// avoiding double-proxying and DNS interference.
    public var overrideExternalProxy: Bool

    public init(
        enabled: Bool = false,
        activeProfileId: String? = nil,
        profiles: [ProxyProfile] = [],
        applyToAppServices: Bool = true,
        overrideExternalProxy: Bool = false
    ) {
        self.enabled = enabled
        self.activeProfileId = activeProfileId
        self.profiles = profiles
        self.applyToAppServices = applyToAppServices
        self.overrideExternalProxy = overrideExternalProxy
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, activeProfileId, profiles, applyToAppServices, overrideExternalProxy
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        activeProfileId = try container.decodeIfPresent(String.self, forKey: .activeProfileId)
        profiles = try container.decodeIfPresent([ProxyProfile].self, forKey: .profiles) ?? []
        applyToAppServices = try container.decodeIfPresent(Bool.self, forKey: .applyToAppServices) ?? true
        overrideExternalProxy = try container.decodeIfPresent(Bool.self, forKey: .overrideExternalProxy) ?? false
    }

    public static let `default` = AppProxySettings()

    public var activeProfile: ProxyProfile? {
        if let activeProfileId,
           let matched = profiles.first(where: { $0.id == activeProfileId }) {
            return matched
        }
        return profiles.first
    }

    public var isEffectivelyEnabled: Bool {
        enabled && activeProfile != nil
    }
}

public enum ProxyRouteDecision: Equatable, Sendable {
    case proxy
    case direct
}

public struct ProxyConnectionEvent: Equatable, Identifiable, Sendable {
    public let id: UUID
    public let target: String
    public let isDomain: Bool
    public let route: ProxyRouteDecision
    public let succeeded: Bool
    public let detail: String?
    public let timestamp: Date

    public init(
        id: UUID = UUID(),
        target: String,
        isDomain: Bool,
        route: ProxyRouteDecision,
        succeeded: Bool,
        detail: String? = nil,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.target = target
        self.isDomain = isDomain
        self.route = route
        self.succeeded = succeeded
        self.detail = detail
        self.timestamp = timestamp
    }
}

public struct ProxyRelayStats: Equatable, Sendable {
    public var activeConnections: Int
    public var totalProxiedConnections: Int
    public var totalDirectConnections: Int
    public var totalFailedConnections: Int
    public var bytesSent: UInt64
    public var bytesReceived: UInt64
    public var lastError: String?
    public var lastErrorAt: Date?
    public var recentEvents: [ProxyConnectionEvent]

    public init(
        activeConnections: Int = 0,
        totalProxiedConnections: Int = 0,
        totalDirectConnections: Int = 0,
        totalFailedConnections: Int = 0,
        bytesSent: UInt64 = 0,
        bytesReceived: UInt64 = 0,
        lastError: String? = nil,
        lastErrorAt: Date? = nil,
        recentEvents: [ProxyConnectionEvent] = []
    ) {
        self.activeConnections = activeConnections
        self.totalProxiedConnections = totalProxiedConnections
        self.totalDirectConnections = totalDirectConnections
        self.totalFailedConnections = totalFailedConnections
        self.bytesSent = bytesSent
        self.bytesReceived = bytesReceived
        self.lastError = lastError
        self.lastErrorAt = lastErrorAt
        self.recentEvents = recentEvents
    }

    public static let zero = ProxyRelayStats()
}

public struct ProxyExitIPInfo: Equatable, Sendable {
    public var ip: String
    public var location: String?
    public var isp: String?
    public var checkedAt: Date
    public var viaProxy: Bool

    public init(
        ip: String,
        location: String? = nil,
        isp: String? = nil,
        checkedAt: Date = Date(),
        viaProxy: Bool = true
    ) {
        self.ip = ip
        self.location = location
        self.isp = isp
        self.checkedAt = checkedAt
        self.viaProxy = viaProxy
    }

    public var summaryText: String {
        var parts = [ip]
        if let location, !location.isEmpty {
            parts.append(location)
        }
        if let isp, !isp.isEmpty {
            parts.append(isp)
        }
        return parts.joined(separator: " · ")
    }
}
