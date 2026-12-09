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
        case .global: return "全局代理"
        case .onlyMatchingDomains: return "仅指定域名"
        }
    }

    public var subtitle: String {
        switch self {
        case .global: return "除绕过列表外，所有连接均经过代理"
        case .onlyMatchingDomains: return "仅匹配列表中的域名经过代理，其余直连"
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
        self.updatedAt = updatedAt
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
        return hostText.isEmpty ? "未命名代理" : "\(hostText):\(port)"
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

    public init(
        enabled: Bool = false,
        activeProfileId: String? = nil,
        profiles: [ProxyProfile] = [],
        applyToAppServices: Bool = true
    ) {
        self.enabled = enabled
        self.activeProfileId = activeProfileId
        self.profiles = profiles
        self.applyToAppServices = applyToAppServices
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
