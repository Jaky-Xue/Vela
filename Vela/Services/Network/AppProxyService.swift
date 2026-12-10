//
//  AppProxyService.swift
//  Vela
//
//  Manages in-app proxy profiles, Keychain credentials, live WebKit data store
//  binding, and three-stage protocol connectivity diagnostics.
//

import Foundation
import Network
import Observation
import WebKit

public extension Notification.Name {
    static let velaProxySettingsChanged = Notification.Name("org.vela.browser.proxy-settings-changed")
}

@MainActor
@Observable
public final class AppProxyService {
    private let settings: SettingsService
    private let keychain: KeychainStore
    private let runtime: AppProxyRuntime

    public private(set) var isTesting = false
    public private(set) var lastTestResult: ProxyProbeResult?
    public private(set) var profileLatencies: [String: Int] = [:]

    /// Fast HTTPS 204/200 probe endpoints. Cloudflare's 204 endpoint responds
    /// with zero body; Apple's success page serves as a clean fallback.
    public static let defaultProbeURL = URL(string: "https://cp.cloudflare.com/generate_204")!
    public static let fallbackProbeURL = URL(string: "https://www.apple.com/library/test/success.html")!

    public init(
        settings: SettingsService,
        keychainService: String = AppProxySettings.keychainService,
        runtime: AppProxyRuntime = .shared
    ) {
        self.settings = settings
        self.keychain = KeychainStore(service: keychainService)
        self.runtime = runtime
    }

    public var proxySettings: AppProxySettings {
        settings.proxySettings
    }

    public var activeProfile: ProxyProfile? {
        settings.proxySettings.activeProfile
    }

    public var statusDetail: String {
        guard settings.proxySettings.isEffectivelyEnabled, let profile = activeProfile else {
            return ""
        }
        return "已开启 · \(profile.protocolType.displayName)"
    }

    public func latency(forProfileId id: String) -> Int? {
        profileLatencies[id]
    }

    public func password(forProfileId id: String) -> String {
        guard let data = keychain.read(account: id),
              let value = String(data: data, encoding: .utf8) else {
            return ""
        }
        return value
    }

    public func applyCurrentProxy() {
        let current = settings.proxySettings
        let webConfigs = AppProxyBuilder.makeConfigurations(settings: current) { [keychain] id in
            guard let data = keychain.read(account: id) else { return nil }
            return String(data: data, encoding: .utf8)
        }
        let appServiceConfigs = current.applyToAppServices ? webConfigs : []

        let activeCredential: (username: String, password: String)?
        if current.enabled,
           let profile = current.activeProfile,
           profile.requiresAuth {
            let user = profile.username.trimmingCharacters(in: .whitespacesAndNewlines)
            let pass = password(forProfileId: profile.id)
            activeCredential = (!user.isEmpty && !pass.isEmpty) ? (user, pass) : nil
        } else {
            activeCredential = nil
        }

        runtime.update(
            webConfigurations: webConfigs,
            appServiceConfigurations: appServiceConfigs,
            credential: activeCredential
        )
        WKWebsiteDataStore.default().proxyConfigurations = runtime.webConfigurations
        NotificationCenter.default.post(name: .velaProxySettingsChanged, object: self)
    }

    public func apply(to dataStore: WKWebsiteDataStore) {
        dataStore.proxyConfigurations = runtime.webConfigurations
    }

    public func setEnabled(_ enabled: Bool) {
        settings.updateProxySettings { proxy in
            proxy.enabled = enabled
            if enabled, proxy.activeProfileId == nil {
                proxy.activeProfileId = proxy.profiles.first?.id
            }
        }
        applyCurrentProxy()
    }

    public func setApplyToAppServices(_ apply: Bool) {
        settings.updateProxySettings { proxy in
            proxy.applyToAppServices = apply
        }
        applyCurrentProxy()
    }

    public func selectProfile(id: String?) {
        settings.updateProxySettings { proxy in
            proxy.activeProfileId = id
        }
        applyCurrentProxy()
    }

    public func saveProfile(_ profile: ProxyProfile, password: String) throws {
        try AppProxyBuilder.validate(profile, password: password)

        var normalized = profile
        normalized.host = profile.cleanedHost
        normalized.username = profile.username.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.bypassDomains = AppProxyBuilder.normalizeDomains(profile.bypassDomains)
        normalized.matchDomains = AppProxyBuilder.normalizeDomains(profile.matchDomains)
        normalized.updatedAt = Date()

        if normalized.requiresAuth {
            try keychain.save(account: normalized.id, data: Data(password.utf8))
        } else {
            try? keychain.delete(account: normalized.id)
        }

        settings.updateProxySettings { proxy in
            let wasEmpty = proxy.profiles.isEmpty
            if let index = proxy.profiles.firstIndex(where: { $0.id == normalized.id }) {
                proxy.profiles[index] = normalized
            } else {
                proxy.profiles.append(normalized)
            }
            if proxy.activeProfileId == nil {
                proxy.activeProfileId = normalized.id
            }
            if wasEmpty {
                proxy.enabled = true
            }
        }
        profileLatencies.removeValue(forKey: normalized.id)
        applyCurrentProxy()
    }

    public func switchProtocol(forProfileId id: String, to newProtocol: ProxyProtocol) {
        settings.updateProxySettings { proxy in
            if let index = proxy.profiles.firstIndex(where: { $0.id == id }) {
                proxy.profiles[index].protocolType = newProtocol
                proxy.profiles[index].updatedAt = Date()
            }
        }
        profileLatencies.removeValue(forKey: id)
        applyCurrentProxy()
    }

    public func deleteProfile(id: String) {
        try? keychain.delete(account: id)
        profileLatencies.removeValue(forKey: id)
        settings.updateProxySettings { proxy in
            proxy.profiles.removeAll { $0.id == id }
            if proxy.activeProfileId == id {
                proxy.activeProfileId = proxy.profiles.first?.id
            }
            if proxy.profiles.isEmpty {
                proxy.enabled = false
            }
        }
        applyCurrentProxy()
    }

    public func testProxy(
        profile: ProxyProfile,
        password: String,
        probeURL: URL? = nil
    ) async -> ProxyProbeResult {
        isTesting = true
        defer { isTesting = false }

        let config: ProxyConfiguration
        do {
            config = try AppProxyBuilder.makeConfiguration(
                for: profile,
                password: password,
                forProbe: true
            )
        } catch {
            let result = ProxyProbeResult.failure(stage: .validation, message: error.localizedDescription)
            lastTestResult = result
            return result
        }

        // Stages 1 & 2: Direct TCP reachability + real SOCKS5 / HTTP(S) CONNECT
        // handshake with automatic protocol-mismatch detection.
        let handshake = await ProxyProbeEngine.probeHandshake(
            profile: profile,
            password: password,
            targetHost: probeURL?.host ?? Self.defaultProbeURL.host ?? "cp.cloudflare.com",
            targetPort: UInt16(probeURL?.port ?? 443),
            timeoutSeconds: 6
        )

        let tcpMs: Int
        switch handshake {
        case let .established(measuredTcpMs, _):
            tcpMs = measuredTcpMs
        case let .protocolMismatch(suggested, measuredTcpMs):
            let result = ProxyProbeResult.protocolMismatch(suggested: suggested, tcpMs: measuredTcpMs)
            lastTestResult = result
            return result
        case let .failure(stage, message):
            let result = ProxyProbeResult.failure(stage: stage, message: message)
            lastTestResult = result
            return result
        }

        // Stage 3: End-to-end HTTPS request through Network.ProxyConfiguration
        // with HTTP/3 disabled so TCP-only proxies never stall on QUIC.
        let targets: [URL] = if let probeURL {
            [probeURL]
        } else {
            [Self.defaultProbeURL, Self.fallbackProbeURL]
        }

        let credential: (username: String, password: String)? = profile.requiresAuth
            ? (profile.username.trimmingCharacters(in: .whitespacesAndNewlines), password)
            : nil

        var lastFailure: ProxyProbeResult?
        for (index, targetURL) in targets.enumerated() {
            let attempt = await runProxiedHTTPProbe(
                url: targetURL,
                configuration: config,
                protocolType: profile.protocolType,
                tcpMs: tcpMs,
                credential: credential
            )
            switch attempt {
            case let .success(_, totalMs, _):
                profileLatencies[profile.id] = totalMs
                lastTestResult = attempt
                return attempt
            case .protocolMismatch:
                lastTestResult = attempt
                return attempt
            case let .failure(stage, message):
                lastFailure = .failure(stage: stage, message: message)
                if stage == .auth {
                    lastTestResult = lastFailure
                    return lastFailure!
                }
                if index + 1 == targets.count {
                    lastTestResult = lastFailure
                    return lastFailure!
                }
            }
        }

        let fallback = lastFailure ?? .failure(stage: .https, message: "代理测试失败")
        lastTestResult = fallback
        return fallback
    }

    public nonisolated static func isLocalNetworkHost(_ host: String) -> Bool {
        let lower = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.hasSuffix(".local") || lower.hasSuffix(".lan") || lower.hasSuffix(".home.arpa") {
            return true
        }
        if lower.hasPrefix("192.168.") || lower.hasPrefix("10.") || lower.hasPrefix("169.254.") {
            return true
        }
        if lower.hasPrefix("172.") {
            let parts = lower.split(separator: ".")
            if parts.count == 4, let second = Int(parts[1]), (16...31).contains(second) {
                return true
            }
        }
        if lower.hasPrefix("fc") || lower.hasPrefix("fd") || lower.hasPrefix("fe80:") {
            return true
        }
        return false
    }

    // MARK: - Stage 3: End-to-end proxied HTTPS GET probe

    private func runProxiedHTTPProbe(
        url: URL,
        configuration: ProxyConfiguration,
        protocolType: ProxyProtocol,
        tcpMs: Int,
        credential: (username: String, password: String)?
    ) async -> ProxyProbeResult {
        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.httpCookieStorage = nil
        sessionConfiguration.urlCredentialStorage = nil
        sessionConfiguration.urlCache = nil
        sessionConfiguration.waitsForConnectivity = false
        sessionConfiguration.requestCachePolicy = .reloadIgnoringLocalCacheData
        sessionConfiguration.timeoutIntervalForRequest = 6
        sessionConfiguration.timeoutIntervalForResource = 8
        sessionConfiguration.proxyConfigurations = [configuration]

        let delegate = ProxyProbeSessionDelegate(credential: credential)
        let session = URLSession(configuration: sessionConfiguration, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.assumesHTTP3Capable = false
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("close", forHTTPHeaderField: "Connection")

        let start = Date()
        do {
            let (_, response) = try await session.data(for: request)
            let totalMs = max(tcpMs, Int(Date().timeIntervalSince(start) * 1000))
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 200
            if statusCode == 407 {
                return .failure(stage: .auth, message: "代理认证失败（HTTP 407）")
            }
            return .success(tcpMs: tcpMs, totalMs: totalMs, statusCode: statusCode)
        } catch {
            return Self.describeProbeError(error, protocolType: protocolType)
        }
    }

    private static func describeProbeError(_ error: Error, protocolType: ProxyProtocol) -> ProxyProbeResult {
        let nsError = error as NSError
        if nsError.domain == NSPOSIXErrorDomain && nsError.code == 80 {
            return .failure(stage: .auth, message: "代理身份认证失败")
        }
        switch nsError.code {
        case NSURLErrorTimedOut:
            return .failure(stage: .https, message: "代理握手已通，但目标 HTTPS 响应超时")
        case NSURLErrorCannotConnectToHost, NSURLErrorNetworkConnectionLost:
            return .failure(stage: .https, message: "代理转发连接被重置（\(protocolType.displayName)）")
        case NSURLErrorCannotFindHost:
            return .failure(stage: .https, message: "代理上游无法解析目标域名")
        case NSURLErrorUserAuthenticationRequired:
            return .failure(stage: .auth, message: "代理需要身份认证")
        case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted,
             NSURLErrorServerCertificateHasUnknownRoot, NSURLErrorServerCertificateNotYetValid:
            return .failure(stage: .https, message: "目标 TLS 校验失败（\(nsError.code)）")
        default:
            return .failure(stage: .https, message: "代理请求失败：\(error.localizedDescription)")
        }
    }
}

private final class ProxyProbeSessionDelegate: NSObject, URLSessionDelegate, URLSessionTaskDelegate, Sendable {
    private let username: String?
    private let password: String?

    init(credential: (username: String, password: String)?) {
        self.username = credential?.username
        self.password = credential?.password
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        handle(challenge: challenge, completionHandler: completionHandler)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        handle(challenge: challenge, completionHandler: completionHandler)
    }

    private func handle(
        challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        if challenge.protectionSpace.isProxy() {
            if challenge.previousFailureCount == 0,
               let username,
               let password,
               !username.isEmpty,
               !password.isEmpty {
                let cred = URLCredential(user: username, password: password, persistence: .forSession)
                completionHandler(.useCredential, cred)
            } else {
                completionHandler(.cancelAuthenticationChallenge, nil)
            }
            return
        }
        completionHandler(.performDefaultHandling, nil)
    }
}
