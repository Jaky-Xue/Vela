//
//  AppProxyBuilder.swift
//  Vela
//
//  Translates `AppProxySettings` into iOS 17+ `Network.ProxyConfiguration`
//  values and exposes a thread-safe runtime snapshot for URLSession factories.
//

import Foundation
import Network
import Security

public enum AppProxyValidationError: LocalizedError, Equatable, Sendable {
    case emptyHost
    case invalidHost
    case invalidPort
    case missingCredentials
    case emptyMatchDomains

    public var errorDescription: String? {
        switch self {
        case .emptyHost:
            return "请填写代理服务器地址。"
        case .invalidHost:
            return "代理服务器地址格式无效。"
        case .invalidPort:
            return "端口号必须在 1 到 65535 之间。"
        case .missingCredentials:
            return "启用认证后请填写用户名和密码。"
        case .emptyMatchDomains:
            return "「仅指定域名」模式下至少需要填写一个域名。"
        }
    }
}

public struct ProxyRoutingRules: Equatable, Sendable {
    public var matchDomains: [String]
    public var excludedDomains: [String]

    public init(matchDomains: [String] = [], excludedDomains: [String] = []) {
        self.matchDomains = matchDomains
        self.excludedDomains = excludedDomains
    }
}

public enum AppProxyBuilder {
    public static func routingRules(for profile: ProxyProfile) -> ProxyRoutingRules {
        switch profile.routingMode {
        case .global:
            return ProxyRoutingRules(excludedDomains: normalizeDomains(profile.bypassDomains))
        case .onlyMatchingDomains:
            return ProxyRoutingRules(matchDomains: normalizeDomains(profile.matchDomains))
        }
    }

    /// Splits user-entered domain rules separated by newlines, commas,
    /// semicolons, or whitespace into normalized host patterns.
    public static func parseDomainList(_ text: String) -> [String] {
        let separators = CharacterSet.newlines
            .union(.whitespaces)
            .union(CharacterSet(charactersIn: ",;，；"))
        let raw = text.components(separatedBy: separators)
        return normalizeDomains(raw)
    }

    /// Normalizes domain patterns for `ProxyConfiguration.excludedDomains` /
    /// `matchDomains`, removing schemes, paths, whitespace, and duplicates.
    public static func normalizeDomains(_ domains: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in domains {
            var token = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !token.isEmpty else { continue }
            if let range = token.range(of: "://") {
                token = String(token[range.upperBound...])
            }
            if !ProxyRuleMatcher.isCIDR(token) {
                if let slash = token.firstIndex(of: "/") {
                    token = String(token[..<slash])
                }
            }
            if let query = token.firstIndex(of: "?") {
                token = String(token[..<query])
            }
            if token.hasPrefix("."), token.count > 1 {
                token = "*" + token
            }
            guard !token.isEmpty, seen.insert(token).inserted else { continue }
            result.append(token)
        }
        return result
    }

    public static func sanitizePortInput(_ raw: String) -> String {
        var digits = ""
        digits.reserveCapacity(5)
        for scalar in raw.unicodeScalars {
            let asciiDigit: Character?
            if scalar.value >= 0x30 && scalar.value <= 0x39 {
                asciiDigit = Character(scalar)
            } else if scalar.value >= 0xFF10 && scalar.value <= 0xFF19 {
                asciiDigit = UnicodeScalar(scalar.value - 0xFF10 + 0x30).map(Character.init)
            } else {
                asciiDigit = nil
            }
            if let asciiDigit {
                digits.append(asciiDigit)
                if digits.count >= 5 { break }
            }
        }
        return digits
    }

    /// Identifies well-known tunnel/VPN URI schemes that require a standalone
    /// client rather than an HTTP/HTTPS/SOCKS5 endpoint.
    public static func unsupportedProxyScheme(in raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let unsupported = ["ss://", "ssr://", "vmess://", "vless://", "trojan://", "hysteria://", "hysteria2://", "hy2://", "tuic://", "wg://", "wireguard://"]
        for prefix in unsupported where trimmed.hasPrefix(prefix) {
            return String(prefix.dropLast(3)).uppercased()
        }
        return nil
    }

    public static func parseProxyURI(_ raw: String) -> (profile: ProxyProfile, password: String)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              let rawHost = components.host?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawHost.isEmpty else {
            return nil
        }

        let protocolType: ProxyProtocol
        switch scheme {
        case "http":
            protocolType = .http
        case "https":
            protocolType = .https
        case "socks", "socks5", "socks5h":
            protocolType = .socks5
        default:
            return nil
        }

        let port: Int
        if let explicitPort = components.port {
            guard (1...65_535).contains(explicitPort) else { return nil }
            port = explicitPort
        } else {
            port = protocolType.defaultPort
        }

        let username = (components.user ?? "").removingPercentEncoding ?? (components.user ?? "")
        let password = (components.password ?? "").removingPercentEncoding ?? (components.password ?? "")
        let requiresAuth = !username.isEmpty || !password.isEmpty
        let name = (components.fragment ?? "").removingPercentEncoding ?? ""

        let profile = ProxyProfile(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            protocolType: protocolType,
            host: rawHost,
            port: port,
            requiresAuth: requiresAuth,
            username: username
        )
        return (profile, password)
    }

    public static func validate(_ profile: ProxyProfile, password: String) throws {
        let host = profile.cleanedHost
        guard !host.isEmpty else { throw AppProxyValidationError.emptyHost }
        guard !host.contains(where: { $0.isWhitespace || $0.isNewline }) else {
            throw AppProxyValidationError.invalidHost
        }
        guard (1...65_535).contains(profile.port) else {
            throw AppProxyValidationError.invalidPort
        }
        if profile.requiresAuth {
            let user = profile.username.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !user.isEmpty, !password.isEmpty else {
                throw AppProxyValidationError.missingCredentials
            }
        }
        if profile.routingMode == .onlyMatchingDomains,
           normalizeDomains(profile.matchDomains).isEmpty {
            throw AppProxyValidationError.emptyMatchDomains
        }
    }

    public static func effectiveExcludedDomains(for profile: ProxyProfile) -> [String] {
        var excluded = routingRules(for: profile).excludedDomains
        if profile.routingMode == .global {
            let proxyHost = profile.cleanedHost.lowercased()
            if !proxyHost.isEmpty && !excluded.contains(proxyHost) {
                excluded.append(proxyHost)
            }
        }
        return excluded
    }

    /// Returns true only when the local loopback relay engine is needed:
    /// - Secure DNS (DoH) is active alongside the proxy (to resolve direct/bypassed
    ///   traffic via DoH without chaining two WebKit proxies), OR
    /// - The active profile uses IPv4/IPv6 CIDR routing rules that Apple's native
    ///   `ProxyConfiguration.excludedDomains` / `matchDomains` cannot express.
    ///
    /// For standard HTTP/HTTPS/SOCKS5 profiles without CIDR or DoH, binding
    /// Apple's native `Network.ProxyConfiguration` directly avoids the extra
    /// loopback hop, background listener suspension, and TLS relay overhead.
    public static func requiresLocalRelay(for profile: ProxyProfile, dohEnabled: Bool) -> Bool {
        let rules: [String]
        switch profile.routingMode {
        case .global:
            rules = normalizeDomains(profile.bypassDomains)
        case .onlyMatchingDomains:
            rules = normalizeDomains(profile.matchDomains)
        }
        if rules.contains(where: { ProxyRuleMatcher.isCIDR($0) }) {
            return true
        }
        guard dohEnabled else {
            return false
        }
        switch profile.routingMode {
        case .onlyMatchingDomains:
            return true
        case .global:
            // In global mode, all public domains already resolve remotely at the
            // upstream proxy. Only start the local relay for DoH if the user
            // explicitly bypassed a non-local public domain.
            let localOnly: Set<String> = ["localhost", "127.0.0.1", "::1", "*.local", "*.localhost"]
            return rules.contains { !localOnly.contains($0) && !AppProxyService.isLocalNetworkHost($0) }
        }
    }

    public static func makeConfiguration(
        for profile: ProxyProfile,
        password: String,
        forProbe: Bool = false
    ) throws -> ProxyConfiguration {
        try validate(profile, password: password)
        guard (1...65_535).contains(profile.port),
              let numericPort = UInt16(exactly: profile.port),
              let port = NWEndpoint.Port(rawValue: numericPort) else {
            throw AppProxyValidationError.invalidPort
        }
        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(profile.cleanedHost), port: port)

        var configuration: ProxyConfiguration
        switch profile.protocolType {
        case .http:
            configuration = ProxyConfiguration(httpCONNECTProxy: endpoint, tlsOptions: nil)
        case .https:
            let tlsOptions = NWProtocolTLS.Options()
            if profile.allowInsecureTLS {
                sec_protocol_options_set_verify_block(
                    tlsOptions.securityProtocolOptions,
                    { _, _, completion in completion(true) },
                    DispatchQueue.global(qos: .userInitiated)
                )
            }
            configuration = ProxyConfiguration(httpCONNECTProxy: endpoint, tlsOptions: tlsOptions)
        case .socks5:
            configuration = ProxyConfiguration(socksv5Proxy: endpoint)
        }

        // Explicit user proxies must not silently fail open to direct traffic
        // when the proxy is unreachable or during connectivity probes.
        configuration.allowFailover = false

        if profile.requiresAuth {
            configuration.applyCredential(
                username: profile.username.trimmingCharacters(in: .whitespacesAndNewlines),
                password: password
            )
        }

        if !forProbe {
            let rules = routingRules(for: profile)
            let excluded = effectiveExcludedDomains(for: profile)
            if !excluded.isEmpty {
                configuration.excludedDomains = excluded
            }
            if !rules.matchDomains.isEmpty {
                configuration.matchDomains = rules.matchDomains
            }
        }

        return configuration
    }

    public static func makeConfigurations(
        settings: AppProxySettings,
        passwordProvider: (String) -> String?
    ) -> [ProxyConfiguration] {
        guard settings.enabled, let profile = settings.activeProfile else {
            return []
        }
        let password = passwordProvider(profile.id) ?? ""
        guard let config = try? makeConfiguration(for: profile, password: password) else {
            return []
        }
        return [config]
    }

    public static func apply(
        _ configurations: [ProxyConfiguration],
        to sessionConfiguration: URLSessionConfiguration
    ) {
        sessionConfiguration.proxyConfigurations = configurations
    }
}

public struct AppProxyDoHPolicy: Sendable {
    public let resolver: DoHResolver
    public let allowSystemFallback: Bool
    public let endpointHost: String?

    public init(resolver: DoHResolver, allowSystemFallback: Bool, endpointHost: String?) {
        self.resolver = resolver
        self.allowSystemFallback = allowSystemFallback
        self.endpointHost = endpointHost
    }
}

public struct RecentProxyFailure: Equatable, Sendable {
    public let host: String
    public let message: String
    public let recordedAt: Date

    public init(host: String, message: String, recordedAt: Date = Date()) {
        self.host = host
        self.message = message
        self.recordedAt = recordedAt
    }
}

/// Thread-safe snapshot of active in-app proxy configurations (including the
/// loopback app proxy relay and optional loopback Secure DNS DoH proxy) so
/// off-main-actor `URLSession` factories and WebKit data stores can read them
/// synchronously.
public final class AppProxyRuntime: @unchecked Sendable {
    public static let shared = AppProxyRuntime()

    private let lock = NSLock()
    private var _webConfigurations: [ProxyConfiguration] = []
    private var _appServiceConfigurations: [ProxyConfiguration] = []
    private var _dohConfiguration: ProxyConfiguration?
    private var _dohPolicy: AppProxyDoHPolicy?
    private var _activeCredential: (username: String, password: String)?
    private var _usesUnifiedRelay = false
    private var _configurationVersion: UInt64 = 0
    private var _recentProxyFailures: [String: RecentProxyFailure] = [:]
    private let failureWindowSeconds: TimeInterval = 15

    public init() {}

    /// Monotonic version incremented whenever effective proxy/DoH configurations change.
    public var configurationVersion: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return _configurationVersion
    }

    /// True when an explicit user proxy configuration is currently published.
    public var hasUserWebProxyConfiguration: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !_webConfigurations.isEmpty || !_appServiceConfigurations.isEmpty || _activeCredential != nil || _usesUnifiedRelay
    }

    /// True when a local DoH loopback configuration or policy is currently published.
    public var hasDoHConfiguration: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _dohConfiguration != nil || _dohPolicy != nil
    }

    /// Active proxy credentials for `URLAuthenticationChallenge` fallback when
    /// WebKit or URLSession issues an `NSURLAuthenticationMethodHTTPProxy` challenge.
    public var activeCredential: (username: String, password: String)? {
        lock.lock()
        defer { lock.unlock() }
        return _activeCredential
    }

    /// Active DoH policy published by `SecureDnsService` so `LocalAppProxyServer`
    /// can resolve bypassed/direct hosts via DoH without chaining two WebKit proxies.
    public var dohPolicy: AppProxyDoHPolicy? {
        lock.lock()
        defer { lock.unlock() }
        return _dohPolicy
    }

    /// Effective proxy configurations for WebKit data stores.
    /// When the unified local app proxy relay is running, it already handles
    /// DoH resolution for bypassed/direct traffic, so we publish only the relay
    /// configuration to avoid WebKit dual-proxy conflicts.
    public var webConfigurations: [ProxyConfiguration] {
        lock.lock()
        defer { lock.unlock() }
        if _usesUnifiedRelay && !_webConfigurations.isEmpty {
            return _webConfigurations
        }
        if let doh = _dohConfiguration {
            return _webConfigurations + [doh]
        }
        return _webConfigurations
    }

    /// Explicit user-configured proxy configurations for app services, excluding
    /// the local DoH loopback proxy (used by `DoHResolver` to avoid recursion).
    public var userAppServiceConfigurations: [ProxyConfiguration] {
        lock.lock()
        defer { lock.unlock() }
        return _appServiceConfigurations
    }

    /// Effective proxy configurations for foreground app-service URLSessions.
    public var appServiceConfigurations: [ProxyConfiguration] {
        lock.lock()
        defer { lock.unlock() }
        if _usesUnifiedRelay && !_appServiceConfigurations.isEmpty {
            return _appServiceConfigurations
        }
        if let doh = _dohConfiguration {
            return _appServiceConfigurations + [doh]
        }
        return _appServiceConfigurations
    }

    /// True only when an explicit user proxy is active for app services.
    /// Background download sessions check this because out-of-process
    /// `nsurlsessiond` does not reliably honor user proxy configs, whereas
    /// local DoH should not disable background download resumption.
    public var hasActiveAppServiceProxy: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !_appServiceConfigurations.isEmpty
    }

    public func update(
        webConfigurations: [ProxyConfiguration],
        appServiceConfigurations: [ProxyConfiguration],
        credential: (username: String, password: String)? = nil,
        usesUnifiedRelay: Bool = false
    ) {
        lock.lock()
        let wasEmpty = _webConfigurations.isEmpty && _appServiceConfigurations.isEmpty
            && _activeCredential == nil && !_usesUnifiedRelay
        let becomesEmpty = webConfigurations.isEmpty && appServiceConfigurations.isEmpty
            && credential == nil && !usesUnifiedRelay
        _webConfigurations = webConfigurations
        _appServiceConfigurations = appServiceConfigurations
        _activeCredential = credential
        _usesUnifiedRelay = usesUnifiedRelay
        if !(wasEmpty && becomesEmpty) {
            _configurationVersion &+= 1
        }
        lock.unlock()
    }

    public func updateDoHConfiguration(_ configuration: ProxyConfiguration?, policy: AppProxyDoHPolicy? = nil) {
        lock.lock()
        let wasEmpty = _dohConfiguration == nil && _dohPolicy == nil
        let becomesEmpty = configuration == nil && policy == nil
        _dohConfiguration = configuration
        _dohPolicy = policy
        if !(wasEmpty && becomesEmpty) {
            _configurationVersion &+= 1
        }
        lock.unlock()
    }

    public func recordProxyFailure(host rawHost: String, message: String) {
        let host = ProxyRuleMatcher.normalizeHost(rawHost)
        guard !host.isEmpty else { return }
        let now = Date()
        lock.lock()
        _recentProxyFailures = _recentProxyFailures.filter {
            now.timeIntervalSince($0.value.recordedAt) <= failureWindowSeconds
        }
        _recentProxyFailures[host] = RecentProxyFailure(host: host, message: message, recordedAt: now)
        lock.unlock()
    }

    public func clearProxyFailure(host rawHost: String) {
        let host = ProxyRuleMatcher.normalizeHost(rawHost)
        guard !host.isEmpty else { return }
        lock.lock()
        _recentProxyFailures.removeValue(forKey: host)
        lock.unlock()
    }

    public func recentProxyFailure(forHost rawHost: String) -> RecentProxyFailure? {
        let host = ProxyRuleMatcher.normalizeHost(rawHost)
        guard !host.isEmpty else { return nil }
        let now = Date()
        lock.lock()
        defer { lock.unlock() }
        guard let failure = _recentProxyFailures[host],
              now.timeIntervalSince(failure.recordedAt) <= failureWindowSeconds else {
            return nil
        }
        return failure
    }

    public func resetProxyFailures() {
        lock.lock()
        _recentProxyFailures.removeAll()
        lock.unlock()
    }

    public func applyToAppServiceSession(_ configuration: URLSessionConfiguration) {
        let active = appServiceConfigurations
        if !active.isEmpty {
            configuration.proxyConfigurations = active
        }
    }

    public func makeEphemeralSession(
        timeoutForRequest: TimeInterval = 30,
        timeoutForResource: TimeInterval = 60,
        delegate: URLSessionDelegate? = nil,
        delegateQueue: OperationQueue? = nil
    ) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = timeoutForRequest
        configuration.timeoutIntervalForResource = timeoutForResource
        applyToAppServiceSession(configuration)
        return URLSession(configuration: configuration, delegate: delegate, delegateQueue: delegateQueue)
    }
}
