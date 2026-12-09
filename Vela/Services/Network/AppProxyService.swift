//
//  AppProxyService.swift
//  Vela
//
//  Manages in-app proxy profiles, Keychain credentials, live WebKit data store
//  binding, and two-stage connectivity tests.
//

import Foundation
import Network
import Observation
import WebKit

public extension Notification.Name {
    static let velaProxySettingsChanged = Notification.Name("org.vela.browser.proxy-settings-changed")
}

public enum ProxyProbeResult: Equatable, Sendable {
    case success(statusCode: Int, latencyMs: Int)
    case failure(message: String)

    public var isSuccess: Bool {
        if case .success = self { return true }
        return false
    }

    public var summaryText: String {
        switch self {
        case let .success(statusCode, latencyMs):
            return "代理连通正常（HTTP \(statusCode)，耗时 \(latencyMs) ms）。"
        case let .failure(message):
            return message
        }
    }
}

@MainActor
@Observable
public final class AppProxyService {
    private let settings: SettingsService
    private let keychain: KeychainStore
    private let runtime: AppProxyRuntime

    public private(set) var isTesting = false
    public private(set) var lastTestResult: ProxyProbeResult?

    /// Reliable HTTPS probe endpoints. `captive.apple.com` is HTTP-only on many
    /// networks and often fails on port 443, so we probe `www.apple.com`'s
    /// tiny HTTPS success page first and fall back to Cloudflare's 204 endpoint.
    public static let defaultProbeURL = URL(string: "https://www.apple.com/library/test/success.html")!
    public static let fallbackProbeURL = URL(string: "https://cp.cloudflare.com/generate_204")!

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
        applyCurrentProxy()
    }

    public func deleteProfile(id: String) {
        try? keychain.delete(account: id)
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
            let result = ProxyProbeResult.failure(message: error.localizedDescription)
            lastTestResult = result
            return result
        }

        // Stage 1: Verify TCP reachability directly to the proxy endpoint so we
        // can separate local-network blocks, closed ports, and DNS errors from
        // proxy protocol / upstream issues.
        if let tcpFailure = await probeTCPReachability(
            host: profile.cleanedHost,
            port: profile.port,
            timeoutSeconds: 5
        ) {
            lastTestResult = tcpFailure
            return tcpFailure
        }

        // Stage 2: Execute a real HTTPS GET through the proxy configuration with
        // explicit proxy authentication challenge support.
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
                credential: credential
            )
            switch attempt {
            case .success:
                lastTestResult = attempt
                return attempt
            case let .failure(message):
                lastFailure = .failure(message: message)
                // Do not retry secondary endpoint on explicit auth failure.
                if message.contains("407") || message.contains("身份认证") {
                    lastTestResult = lastFailure
                    return lastFailure!
                }
                if index + 1 == targets.count {
                    lastTestResult = lastFailure
                    return lastFailure!
                }
            }
        }

        let fallback = lastFailure ?? .failure(message: "代理测试失败，请检查代理配置。")
        lastTestResult = fallback
        return fallback
    }

    // MARK: - Stage 1: TCP reachability

    private func probeTCPReachability(
        host: String,
        port: Int,
        timeoutSeconds: Double
    ) async -> ProxyProbeResult? {
        guard let numericPort = UInt16(exactly: port),
              let nwPort = NWEndpoint.Port(rawValue: numericPort) else {
            return .failure(message: AppProxyValidationError.invalidPort.localizedDescription)
        }

        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: nwPort)
        let connection = NWConnection(to: endpoint, using: .tcp)
        let queue = DispatchQueue(label: "org.vela.proxy.probe.tcp", qos: .userInitiated)
        let isLAN = Self.isLocalNetworkHost(host)

        return await withCheckedContinuation { continuation in
            let gate = ProxyProbeGate()

            @Sendable func finish(_ result: ProxyProbeResult?) {
                guard gate.tryClaim() else { return }
                connection.stateUpdateHandler = nil
                connection.cancel()
                continuation.resume(returning: result)
            }

            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + timeoutSeconds)
            timer.setEventHandler {
                timer.cancel()
                let msg = isLAN
                    ? "连接局域网代理 \(host):\(port) 超时。请确认代理已允许局域网连接，且 iOS「设置 ▸ 隐私与安全性 ▸ 本地网络」已允许 Vela。"
                    : "连接代理服务器 \(host):\(port) 超时，请检查地址、端口及网络可达性。"
                finish(.failure(message: msg))
            }
            timer.resume()

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    timer.cancel()
                    finish(nil)
                case let .waiting(error):
                    if let message = Self.describeFatalTCPWaitError(error, host: host, port: port, isLAN: isLAN) {
                        timer.cancel()
                        finish(.failure(message: message))
                    }
                case let .failed(error):
                    timer.cancel()
                    finish(.failure(message: Self.describeTCPError(error, host: host, port: port, isLAN: isLAN)))
                case .cancelled:
                    timer.cancel()
                    finish(.failure(message: "代理连接被取消。"))
                default:
                    break
                }
            }

            connection.start(queue: queue)
        }
    }

    private static func describeFatalTCPWaitError(
        _ error: NWError,
        host: String,
        port: Int,
        isLAN: Bool
    ) -> String? {
        switch error {
        case let .posix(code):
            switch code {
            case .ECONNREFUSED:
                return "代理端口 \(port) 拒绝连接，请确认代理客户端已启动且监听端口正确。"
            case .EHOSTUNREACH, .ENETUNREACH, .EPERM, .EACCES:
                if isLAN {
                    return "无法访问局域网代理 \(host):\(port)。请在 iOS「设置 ▸ 隐私与安全性 ▸ 本地网络」中允许 Vela 访问本地网络，并确认设备处于同一局域网。"
                }
                return "无法路由到代理服务器 \(host):\(port)，请检查网络连接。"
            default:
                return nil
            }
        case .dns:
            return "无法解析代理服务器域名「\(host)」，请检查地址拼写。"
        default:
            return nil
        }
    }

    private static func describeTCPError(
        _ error: NWError,
        host: String,
        port: Int,
        isLAN: Bool
    ) -> String {
        if let fatal = describeFatalTCPWaitError(error, host: host, port: port, isLAN: isLAN) {
            return fatal
        }
        return "无法连接到代理服务器 \(host):\(port)（\(error.localizedDescription)）。"
    }

    public static func isLocalNetworkHost(_ host: String) -> Bool {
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

    // MARK: - Stage 2: Proxied HTTPS GET probe

    private func runProxiedHTTPProbe(
        url: URL,
        configuration: ProxyConfiguration,
        protocolType: ProxyProtocol,
        credential: (username: String, password: String)?
    ) async -> ProxyProbeResult {
        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.httpCookieStorage = nil
        sessionConfiguration.urlCredentialStorage = nil
        sessionConfiguration.urlCache = nil
        sessionConfiguration.requestCachePolicy = .reloadIgnoringLocalCacheData
        sessionConfiguration.timeoutIntervalForRequest = 10
        sessionConfiguration.timeoutIntervalForResource = 12
        sessionConfiguration.proxyConfigurations = [configuration]

        let delegate = ProxyProbeSessionDelegate(credential: credential)
        let session = URLSession(configuration: sessionConfiguration, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("close", forHTTPHeaderField: "Connection")

        let start = Date()
        do {
            let (_, response) = try await session.data(for: request)
            let latencyMs = max(1, Int(Date().timeIntervalSince(start) * 1000))
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 200
            if statusCode == 407 {
                return .failure(message: "代理服务器拒绝认证（HTTP 407），请检查用户名和密码。")
            }
            return .success(statusCode: statusCode, latencyMs: latencyMs)
        } catch {
            return .failure(message: Self.describeProbeError(error, protocolType: protocolType))
        }
    }

    private static func describeProbeError(_ error: Error, protocolType: ProxyProtocol) -> String {
        let nsError = error as NSError
        if nsError.domain == NSPOSIXErrorDomain && nsError.code == 80 {
            return "代理身份认证失败，请核对用户名和密码。"
        }
        switch nsError.code {
        case NSURLErrorTimedOut:
            return "代理握手或目标请求超时，请检查代理节点是否可用以及协议类型（当前为 \(protocolType.displayName)）是否匹配。"
        case NSURLErrorCannotConnectToHost, NSURLErrorNetworkConnectionLost:
            return "代理握手失败或连接被重置，请确认端口对应的协议是否为 \(protocolType.displayName)。"
        case NSURLErrorCannotFindHost:
            return "找不到代理服务器域名。"
        case NSURLErrorUserAuthenticationRequired:
            return "代理服务器要求身份认证，请核对用户名和密码。"
        case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted,
             NSURLErrorServerCertificateHasUnknownRoot, NSURLErrorServerCertificateNotYetValid:
            return "代理 TLS 握手失败（\(nsError.code)），若代理端口为明文 HTTP 请切换协议为 HTTP。"
        default:
            return "代理测试失败：\(error.localizedDescription)"
        }
    }
}

private final class ProxyProbeGate: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func tryClaim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !claimed else { return false }
        claimed = true
        return true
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
        if challenge.protectionSpace.isProxy
            || challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodHTTPProxy {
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
