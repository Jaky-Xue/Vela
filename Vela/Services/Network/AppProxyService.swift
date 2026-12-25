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
    static let velaSecureDnsSettingsChanged = Notification.Name("org.vela.browser.secure-dns-settings-changed")
}

@MainActor
@Observable
public final class AppProxyService {
    private let settings: SettingsService
    private let keychain: KeychainStore
    private let runtime: AppProxyRuntime
    private let isExternalProxyActive: @Sendable () -> Bool
    private struct AppliedProxySnapshot: Equatable {
        let profileId: String
        let profileUpdatedAt: Date
        let applyToAppServices: Bool
        let overrideExternalProxy: Bool
        let dohEnabled: Bool
        let usesDirectNative: Bool
    }

    private var relayServer: LocalAppProxyServer?
    private var applyTask: Task<Void, Never>?
    private var lastAppliedSnapshot: AppliedProxySnapshot?
    @ObservationIgnored private let secureDnsObserver = NotificationObserverToken()
    @ObservationIgnored private let externalProxyObserver = NotificationObserverToken()

    public private(set) var isRelayRunning = false
    public private(set) var isUsingDirectNativeProxy = false
    public private(set) var isPausedForExternalProxy = false
    public private(set) var listeningPort: UInt16?
    public private(set) var relayError: String?
    public private(set) var relayStats: ProxyRelayStats = .zero
    public private(set) var isTesting = false
    public private(set) var isTestingAllProfiles = false
    public private(set) var lastTestResult: ProxyProbeResult?
    public private(set) var profileLatencies: [String: Int] = [:]
    public private(set) var isCheckingExitIP = false
    public private(set) var exitIPInfo: ProxyExitIPInfo?
    public private(set) var exitIPError: String?

    /// Fast HTTPS 204 probe endpoints for global connectivity verification.
    /// Cloudflare's 204 endpoint responds with zero body; Google's gstatic 204
    /// endpoint serves as a global fallback (avoiding domestic-only false positives).
    public static let defaultProbeURL = URL(string: "https://cp.cloudflare.com/generate_204")!
    public static let fallbackProbeURL = URL(string: "https://www.gstatic.com/generate_204")!

    public init(
        settings: SettingsService,
        keychainService: String = AppProxySettings.keychainService,
        runtime: AppProxyRuntime = .shared,
        isExternalProxyActive: @escaping @Sendable () -> Bool = ExternalProxyDetector.detectCurrent
    ) {
        self.settings = settings
        self.keychain = KeychainStore(service: keychainService)
        self.runtime = runtime
        self.isExternalProxyActive = isExternalProxyActive
        self.secureDnsObserver.token = NotificationCenter.default.addObserver(
            forName: .velaSecureDnsSettingsChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.settings.proxySettings.isEffectivelyEnabled else { return }
                self.applyCurrentProxy()
            }
        }
        self.externalProxyObserver.token = NotificationCenter.default.addObserver(
            forName: .velaExternalProxyStateChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.settings.proxySettings.isEffectivelyEnabled else { return }
                self.applyCurrentProxy()
            }
        }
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
        if isPausedForExternalProxy {
            return "已避让外部代理"
        }
        if isUsingDirectNativeProxy {
            return "运行中 · \(profile.protocolType.displayName)"
        }
        if isRelayRunning {
            return "中继中 · \(profile.protocolType.displayName)"
        }
        return "已开启 · \(profile.protocolType.displayName)"
    }

    public func latency(forProfileId id: String) -> Int? {
        profileLatencies[id]
    }

    public func refreshStats() {
        relayStats = relayServer?.statsSnapshot() ?? .zero
    }

    public func resetStats() {
        relayServer?.resetStats()
        relayStats = .zero
    }

    public func routeDecision(forHost host: String) -> ProxyRouteDecision? {
        guard settings.proxySettings.isEffectivelyEnabled,
              let profile = activeProfile else {
            return nil
        }
        return ProxyRuleMatcher.decide(host: host, for: profile)
    }

    /// Toggles whether `host` goes through the active proxy or connects directly.
    /// Returns the new routing decision for `host`, or `nil` if no active profile.
    @discardableResult
    public func toggleHostRule(_ rawHost: String) -> ProxyRouteDecision? {
        let host = ProxyRuleMatcher.normalizeHost(rawHost)
        guard !host.isEmpty,
              let active = activeProfile,
              !ProxyRuleMatcher.isAlwaysDirectHost(host, proxyHost: active.cleanedHost) else {
            return nil
        }

        let currentDecision = ProxyRuleMatcher.decide(host: host, for: active)
        settings.updateProxySettings { proxy in
            guard let index = proxy.profiles.firstIndex(where: { $0.id == active.id }) else { return }
            switch proxy.profiles[index].routingMode {
            case .global:
                if currentDecision == .proxy {
                    if !proxy.profiles[index].bypassDomains.contains(where: { ProxyRuleMatcher.matches(host: host, rule: $0) }) {
                        proxy.profiles[index].bypassDomains.append(host)
                    }
                } else {
                    proxy.profiles[index].bypassDomains.removeAll { ProxyRuleMatcher.matches(host: host, rule: $0) }
                }
            case .onlyMatchingDomains:
                if currentDecision == .direct {
                    if !proxy.profiles[index].matchDomains.contains(where: { ProxyRuleMatcher.matches(host: host, rule: $0) }) {
                        proxy.profiles[index].matchDomains.append(host)
                    }
                } else {
                    proxy.profiles[index].matchDomains.removeAll { ProxyRuleMatcher.matches(host: host, rule: $0) }
                }
            }
            proxy.profiles[index].updatedAt = Date()
        }
        applyCurrentProxy()
        return routeDecision(forHost: host)
    }

    public func password(forProfileId id: String) -> String {
        guard let data = keychain.read(account: id),
              let value = String(data: data, encoding: .utf8) else {
            return ""
        }
        return value
    }

    public func applyCurrentProxy() {
        applyTask?.cancel()
        applyTask = nil

        let current = settings.proxySettings
        guard current.enabled, let profile = current.activeProfile else {
            isPausedForExternalProxy = false
            stopRelayAndUnbind()
            return
        }

        // Yield to an active external proxy / VPN (Clash, Shadowrocket, Surge,
        // etc.) unless the user explicitly opted into forcing in-app proxy.
        if !current.overrideExternalProxy && isExternalProxyActive() {
            isPausedForExternalProxy = true
            stopRelayAndUnbind()
            return
        }
        isPausedForExternalProxy = false

        let dohEnabled = (runtime.dohPolicy != nil)
        let needsRelay = AppProxyBuilder.requiresLocalRelay(for: profile, dohEnabled: dohEnabled)
        let desiredSnapshot = AppliedProxySnapshot(
            profileId: profile.id,
            profileUpdatedAt: profile.updatedAt,
            applyToAppServices: current.applyToAppServices,
            overrideExternalProxy: current.overrideExternalProxy,
            dohEnabled: dohEnabled,
            usesDirectNative: !needsRelay
        )
        let alreadyAppliedAndLive: Bool = {
            guard lastAppliedSnapshot == desiredSnapshot else { return false }
            if !needsRelay {
                return isUsingDirectNativeProxy && runtime.hasUserWebProxyConfiguration
            }
            return relayServer?.isRunning == true && isRelayRunning && runtime.hasUserWebProxyConfiguration
        }()
        if alreadyAppliedAndLive {
            return
        }

        let pass = password(forProfileId: profile.id)
        do {
            try AppProxyBuilder.validate(profile, password: pass)
        } catch {
            relayError = error.localizedDescription
            stopRelayAndUnbind(preserveError: true)
            return
        }

        let directCredential: (username: String, password: String)? = {
            guard profile.requiresAuth else { return nil }
            let user = profile.username.trimmingCharacters(in: .whitespacesAndNewlines)
            return (!user.isEmpty && !pass.isEmpty) ? (user, pass) : nil
        }()

        // Prefer iOS 17+ native Network.ProxyConfiguration directly whenever
        // neither CIDR rules nor public-domain DoH handoff require the local
        // loopback relay. Setting `usesUnifiedRelay: true` also prevents
        // `LocalDoHProxyServer` from chaining behind the user's explicit proxy.
        if !needsRelay {
            relayServer?.stop()
            relayServer = nil
            isRelayRunning = false
            listeningPort = nil
            relayStats = .zero

            do {
                let nativeConfig = try AppProxyBuilder.makeConfiguration(for: profile, password: pass, forProbe: false)
                isUsingDirectNativeProxy = true
                relayError = nil
                lastAppliedSnapshot = desiredSnapshot
                runtime.resetProxyFailures()
                runtime.update(
                    webConfigurations: [nativeConfig],
                    appServiceConfigurations: current.applyToAppServices ? [nativeConfig] : [],
                    credential: directCredential,
                    usesUnifiedRelay: true
                )
                syncWebKitDataStores()
                return
            } catch {
                lastAppliedSnapshot = nil
                relayError = error.localizedDescription
                stopRelayAndUnbind(preserveError: true)
                return
            }
        }

        isUsingDirectNativeProxy = false
        let policy = LocalAppProxyServer.UpstreamPolicy(profile: profile, password: pass)

        // If the loopback relay is already running, hot-swap the upstream policy
        // in place without changing the listening port or disrupting WebKit.
        if let existingServer = relayServer, existingServer.isRunning {
            existingServer.updatePolicy(policy, disconnectActiveSessions: true)
            runtime.resetProxyFailures()
            if let relayConfig = existingServer.makeProxyConfiguration() {
                lastAppliedSnapshot = desiredSnapshot
                publishRelayConfiguration(
                    relayConfig,
                    applyToAppServices: current.applyToAppServices,
                    port: existingServer.port
                )
                refreshStats()
                return
            }
        }

        // Publish a direct fallback ProxyConfiguration immediately while the
        // loopback relay starts (takes a few ms) so early requests never leak direct.
        let fallbackConfigs = AppProxyBuilder.makeConfigurations(settings: current) { [keychain] id in
            guard let data = keychain.read(account: id) else { return nil }
            return String(data: data, encoding: .utf8)
        }
        runtime.update(
            webConfigurations: fallbackConfigs,
            appServiceConfigurations: current.applyToAppServices ? fallbackConfigs : [],
            credential: directCredential,
            usesUnifiedRelay: false
        )
        syncWebKitDataStores()

        let applyToAppServices = current.applyToAppServices
        applyTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let server: LocalAppProxyServer
            if let existing = self.relayServer {
                existing.updatePolicy(policy, disconnectActiveSessions: true)
                server = existing
            } else {
                let created = LocalAppProxyServer(policy: policy, runtime: self.runtime)
                created.onListenerFailure = { [weak self] error in
                    Task { @MainActor [weak self] in
                        self?.handleRelayDropped(error: error)
                    }
                }
                self.relayServer = created
                server = created
            }

            do {
                let boundPort = try await server.start()
                guard !Task.isCancelled else { return }
                if let relayConfig = server.makeProxyConfiguration() {
                    self.lastAppliedSnapshot = desiredSnapshot
                    self.publishRelayConfiguration(
                        relayConfig,
                        applyToAppServices: applyToAppServices,
                        port: boundPort
                    )
                    self.refreshStats()
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.lastAppliedSnapshot = nil
                self.isRelayRunning = false
                self.listeningPort = nil
                self.relayError = error.localizedDescription
            }
        }
    }

    /// Re-verifies the loopback relay when the app returns to foreground,
    /// because iOS may reclaim listening sockets while an app is suspended.
    public func ensureRunningIfNeeded() {
        guard settings.proxySettings.isEffectivelyEnabled, let profile = activeProfile else { return }
        let shouldPause = !settings.proxySettings.overrideExternalProxy && isExternalProxyActive()
        if shouldPause != isPausedForExternalProxy {
            applyCurrentProxy()
            return
        }
        if shouldPause { return }
        let dohEnabled = (runtime.dohPolicy != nil)
        if !AppProxyBuilder.requiresLocalRelay(for: profile, dohEnabled: dohEnabled) {
            if !isUsingDirectNativeProxy || runtime.webConfigurations.isEmpty {
                applyCurrentProxy()
            }
            return
        }
        if let relayServer, relayServer.isRunning, relayServer.port != nil {
            refreshStats()
            return
        }
        applyCurrentProxy()
    }

    private func publishRelayConfiguration(
        _ relayConfig: ProxyConfiguration,
        applyToAppServices: Bool,
        port: UInt16?
    ) {
        listeningPort = port
        isRelayRunning = (port != nil)
        relayError = nil
        runtime.update(
            webConfigurations: [relayConfig],
            appServiceConfigurations: applyToAppServices ? [relayConfig] : [],
            credential: nil,
            usesUnifiedRelay: true
        )
        syncWebKitDataStores()
    }

    private func handleRelayDropped(error: Error) {
        lastAppliedSnapshot = nil
        isRelayRunning = false
        isUsingDirectNativeProxy = false
        listeningPort = nil
        relayError = error.localizedDescription
        // Attempt clean recovery if proxy is still enabled.
        if settings.proxySettings.isEffectivelyEnabled {
            applyCurrentProxy()
        }
    }

    private func stopRelayAndUnbind(preserveError: Bool = false) {
        applyTask?.cancel()
        applyTask = nil
        let hadActiveState = relayServer != nil
            || isRelayRunning
            || isUsingDirectNativeProxy
            || listeningPort != nil
            || runtime.hasUserWebProxyConfiguration
        lastAppliedSnapshot = nil
        relayServer?.stop()
        relayServer = nil
        isRelayRunning = false
        isUsingDirectNativeProxy = false
        listeningPort = nil
        if !preserveError {
            relayError = nil
        }
        relayStats = .zero
        runtime.resetProxyFailures()
        runtime.update(
            webConfigurations: [],
            appServiceConfigurations: [],
            credential: nil,
            usesUnifiedRelay: false
        )
        if hadActiveState {
            syncWebKitDataStores()
        }
    }

    private func syncWebKitDataStores() {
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

    public func setOverrideExternalProxy(_ override: Bool) {
        settings.updateProxySettings { proxy in
            proxy.overrideExternalProxy = override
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
        lastAppliedSnapshot = nil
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

    /// Probes all saved profiles sequentially/concurrently and populates `profileLatencies`.
    public func testAllProfiles() async {
        guard !isTestingAllProfiles else { return }
        let profiles = settings.proxySettings.profiles
        guard !profiles.isEmpty else { return }

        isTestingAllProfiles = true
        defer { isTestingAllProfiles = false }

        for profile in profiles {
            let pass = password(forProfileId: profile.id)
            let result = await testProxy(profile: profile, password: pass)
            if case let .success(_, totalMs, _) = result {
                profileLatencies[profile.id] = totalMs
            } else {
                profileLatencies.removeValue(forKey: profile.id)
            }
        }
    }

    /// Fetches the current public exit IP (and location/ISP when available)
    /// through the active in-app proxy (or directly if disabled) so the user
    /// can verify that traffic is genuinely exiting via the proxy.
    public func checkExitIP() async -> ProxyExitIPInfo? {
        guard !isCheckingExitIP else { return exitIPInfo }
        isCheckingExitIP = true
        exitIPError = nil
        defer {
            isCheckingExitIP = false
            refreshStats()
        }

        let viaProxy = settings.proxySettings.isEffectivelyEnabled
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.httpCookieStorage = nil
        sessionConfig.urlCredentialStorage = nil
        sessionConfig.urlCache = nil
        sessionConfig.waitsForConnectivity = false
        sessionConfig.requestCachePolicy = .reloadIgnoringLocalCacheData
        sessionConfig.timeoutIntervalForRequest = 8
        sessionConfig.timeoutIntervalForResource = 12

        var probeCredential: (username: String, password: String)?
        if viaProxy, let profile = activeProfile {
            let pass = password(forProfileId: profile.id)
            if profile.requiresAuth {
                let user = profile.username.trimmingCharacters(in: .whitespacesAndNewlines)
                if !user.isEmpty && !pass.isEmpty {
                    probeCredential = (user, pass)
                }
            }
            // In native direct mode or domain-scoped mode, probe with a dedicated
            // `forProbe: true` configuration so exit-IP check always traverses the
            // active upstream proxy cleanly (even if exit-IP hosts aren't in matchDomains).
            if isUsingDirectNativeProxy || profile.routingMode == .onlyMatchingDomains,
               let directConfig = try? AppProxyBuilder.makeConfiguration(for: profile, password: pass, forProbe: true) {
                sessionConfig.proxyConfigurations = [directConfig]
            } else {
                let activeConfigs = runtime.webConfigurations
                if !activeConfigs.isEmpty {
                    sessionConfig.proxyConfigurations = activeConfigs
                }
            }
        }

        let delegate = ProxyProbeSessionDelegate(credential: probeCredential)
        let session = URLSession(configuration: sessionConfig, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        var lastErrorDescription: String?

        // 1. Cloudflare trace: ultra-fast, globally available, never rate-limited.
        if let cfURL = URL(string: "https://www.cloudflare.com/cdn-cgi/trace") {
            var req = URLRequest(url: cfURL)
            req.assumesHTTP3Capable = false
            req.cachePolicy = .reloadIgnoringLocalCacheData
            do {
                let (data, response) = try await session.data(for: req)
                if (response as? HTTPURLResponse)?.statusCode == 200,
                   let parsed = Self.parseCloudflareTrace(data, viaProxy: viaProxy) {
                    exitIPInfo = parsed
                    return parsed
                }
            } catch {
                lastErrorDescription = Self.describeExitIPError(error, trustDetail: delegate.lastServerTrustDetail)
            }
        }

        // 2. api.ip.sb: fast global GeoIP JSON (ip, country, city, isp).
        if let ipsbURL = URL(string: "https://api.ip.sb/geoip") {
            var req = URLRequest(url: ipsbURL)
            req.assumesHTTP3Capable = false
            req.cachePolicy = .reloadIgnoringLocalCacheData
            req.setValue("curl/8.0", forHTTPHeaderField: "User-Agent")
            do {
                let (data, response) = try await session.data(for: req)
                if (response as? HTTPURLResponse)?.statusCode == 200,
                   let parsed = Self.parseExitIPJSON(data, viaProxy: viaProxy) {
                    exitIPInfo = parsed
                    return parsed
                }
            } catch {
                lastErrorDescription = Self.describeExitIPError(error, trustDetail: delegate.lastServerTrustDetail)
            }
        }

        // 3. ipwho.is: returns IP + country/city + ISP.
        if let primaryURL = URL(string: "https://ipwho.is/") {
            var req = URLRequest(url: primaryURL)
            req.assumesHTTP3Capable = false
            req.cachePolicy = .reloadIgnoringLocalCacheData
            do {
                let (data, response) = try await session.data(for: req)
                if (response as? HTTPURLResponse)?.statusCode == 200,
                   let parsed = Self.parseExitIPJSON(data, viaProxy: viaProxy) {
                    exitIPInfo = parsed
                    return parsed
                }
            } catch {
                lastErrorDescription = Self.describeExitIPError(error, trustDetail: delegate.lastServerTrustDetail)
            }
        }

        // 4. api.ipify.org fallback.
        if let fallbackURL = URL(string: "https://api.ipify.org?format=json") {
            var req = URLRequest(url: fallbackURL)
            req.assumesHTTP3Capable = false
            req.cachePolicy = .reloadIgnoringLocalCacheData
            do {
                let (data, response) = try await session.data(for: req)
                if (response as? HTTPURLResponse)?.statusCode == 200,
                   let parsed = Self.parseExitIPJSON(data, viaProxy: viaProxy) {
                    exitIPInfo = parsed
                    return parsed
                }
            } catch {
                lastErrorDescription = Self.describeExitIPError(error, trustDetail: delegate.lastServerTrustDetail)
            }
        }

        exitIPError = lastErrorDescription ?? "无法获取出口 IP，请检查代理连通性"
        return nil
    }

    private static func describeExitIPError(_ error: Error, trustDetail: String? = nil) -> String {
        let nsError = error as NSError
        if nsError.domain == NSPOSIXErrorDomain && nsError.code == 80 {
            return "代理身份认证失败，请核对用户名和密码"
        }
        switch nsError.code {
        case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted,
             NSURLErrorServerCertificateHasUnknownRoot, NSURLErrorServerCertificateNotYetValid:
            let sslStatus = extractSSLStatusCode(from: nsError)
            return describeTLSFailure(
                urlErrorCode: nsError.code,
                sslStatus: sslStatus,
                trustDetail: trustDetail
            )
        case NSURLErrorTimedOut:
            return "检测出口 IP 超时，请检查代理节点连通性"
        case NSURLErrorCannotConnectToHost, NSURLErrorNetworkConnectionLost:
            return "代理连接被中断或无法连接（错误码 \(nsError.code)）"
        default:
            return error.localizedDescription
        }
    }

    public nonisolated static func parseCloudflareTrace(_ data: Data, viaProxy: Bool) -> ProxyExitIPInfo? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        var ip: String?
        var loc: String?
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let key = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let value = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
            if key == "ip", !value.isEmpty {
                ip = value
            } else if key == "loc", !value.isEmpty {
                loc = value
            }
        }
        guard let ip else { return nil }
        return ProxyExitIPInfo(ip: ip, location: loc, isp: nil, checkedAt: Date(), viaProxy: viaProxy)
    }

    public nonisolated static func parseExitIPJSON(_ data: Data, viaProxy: Bool) -> ProxyExitIPInfo? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ip = (object["ip"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !ip.isEmpty else {
            return nil
        }
        let country = (object["country"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let city = (object["city"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let locationParts = [country, city].compactMap { value -> String? in
            guard let value, !value.isEmpty else { return nil }
            return value
        }
        let location = locationParts.isEmpty ? nil : locationParts.joined(separator: " ")

        let isp: String?
        if let connection = object["connection"] as? [String: Any],
           let connISP = (connection["isp"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !connISP.isEmpty {
            isp = connISP
        } else if let directISP = (object["isp"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !directISP.isEmpty {
            isp = directISP
        } else {
            isp = nil
        }

        return ProxyExitIPInfo(ip: ip, location: location, isp: isp, checkedAt: Date(), viaProxy: viaProxy)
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
            return Self.describeProbeError(
                error,
                protocolType: protocolType,
                trustDetail: delegate.lastServerTrustDetail
            )
        }
    }

    private static func extractSSLStatusCode(from nsError: NSError) -> Int? {
        if let code = nsError.userInfo["_kCFStreamErrorCodeKey"] as? Int, code < 0 {
            return code
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
            if let code = underlying.userInfo["_kCFStreamErrorCodeKey"] as? Int, code < 0 {
                return code
            }
            if underlying.code < -9000 && underlying.code > -10000 {
                return underlying.code
            }
        }
        return nil
    }

    private static func describeTLSFailure(
        urlErrorCode: Int,
        sslStatus: Int?,
        trustDetail: String?
    ) -> String {
        let codeLabel = sslStatus.map { "\(urlErrorCode)/\($0)" } ?? "\(urlErrorCode)"
        if let trustDetail, !trustDetail.isEmpty {
            return "TLS 证书校验失败（\(codeLabel)）：\(trustDetail)"
        }
        switch sslStatus {
        case -9806, -9816:
            return "代理隧道在 TLS 握手时被重置（\(codeLabel)），请检查上游节点连通性或是否与系统 VPN 冲突"
        case -9802, -9836:
            return "代理返回了非 TLS 数据（\(codeLabel)），请核对代理协议或节点状态"
        case -9807, -9813, -9843:
            return "目标 TLS 证书不受信任或域名不匹配（\(codeLabel)），若代理开启了 HTTPS 解密请先信任其根证书"
        default:
            return "目标 TLS 校验失败（\(codeLabel)）"
        }
    }

    private static func describeProbeError(
        _ error: Error,
        protocolType: ProxyProtocol,
        trustDetail: String? = nil
    ) -> ProxyProbeResult {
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
            let sslStatus = extractSSLStatusCode(from: nsError)
            return .failure(
                stage: .https,
                message: describeTLSFailure(
                    urlErrorCode: nsError.code,
                    sslStatus: sslStatus,
                    trustDetail: trustDetail
                )
            )
        default:
            return .failure(stage: .https, message: "代理请求失败：\(error.localizedDescription)")
        }
    }
}

private final class ProxyProbeSessionDelegate: NSObject, URLSessionDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    private let username: String?
    private let password: String?
    private let lock = NSLock()
    private var _lastServerTrustDetail: String?

    var lastServerTrustDetail: String? {
        lock.lock()
        defer { lock.unlock() }
        return _lastServerTrustDetail
    }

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
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            var cfError: CFError?
            if !SecTrustEvaluateWithError(trust, &cfError) {
                var subjectSummary: String?
                if let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
                   let leaf = chain.first {
                    subjectSummary = SecCertificateCopySubjectSummary(leaf) as String?
                }
                let reason = (cfError as Error?)?.localizedDescription
                let detail: String
                if let subjectSummary, let reason {
                    detail = "收到证书「\(subjectSummary)」，\(reason)"
                } else if let subjectSummary {
                    detail = "收到不受信任证书「\(subjectSummary)」"
                } else {
                    detail = reason ?? "证书链校验未通过"
                }
                lock.lock()
                _lastServerTrustDetail = detail
                lock.unlock()
            }
        }
        completionHandler(.performDefaultHandling, nil)
    }
}
