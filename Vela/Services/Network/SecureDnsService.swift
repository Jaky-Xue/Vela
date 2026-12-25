//
//  SecureDnsService.swift
//  Vela
//
//  Orchestrates application-level DoH (DNS-over-HTTPS) resolution: manages
//  built-in and custom DoH profiles, runs the loopback SOCKS5 DoH proxy server,
//  publishes its `ProxyConfiguration` into `AppProxyRuntime` and WebKit data
//  stores, recovers across app backgrounding, and exposes live stats & probes.
//

import CFNetwork
import Foundation
import Network
import Observation
import WebKit

public enum SecureDnsValidationError: LocalizedError, Equatable, Sendable {
    case emptyName
    case invalidEndpoint

    public var errorDescription: String? {
        switch self {
        case .emptyName:
            return "请填写 DNS 服务器名称。"
        case .invalidEndpoint:
            return "请输入有效的 https:// DoH 服务器地址（例如 https://dns.alidns.com/dns-query）。"
        }
    }
}

@MainActor
@Observable
public final class SecureDnsService {
    private let settings: SettingsService
    private let runtime: AppProxyRuntime
    private let dnsRuntime: SecureDnsRuntime
    private let isSystemVPNActive: @Sendable () -> Bool

    private var resolver: DoHResolver?
    private var server: LocalDoHProxyServer?
    private var applyTask: Task<Void, Never>?
    private var lastActiveMode: SecureDnsMode = .automatic
    @ObservationIgnored private let externalProxyObserver = NotificationObserverToken()
    @ObservationIgnored private let appProxyObserver = NotificationObserverToken()

    public private(set) var isProxyRunning = false
    public private(set) var isPausedForSystemVPN = false
    public private(set) var isPausedForAppProxy = false
    public private(set) var listeningPort: UInt16?
    public private(set) var lastError: String?
    public private(set) var isTesting = false
    public private(set) var lastTestResult: DoHProbeResult?
    public private(set) var stats = DoHStatsSnapshot(
        queryCount: 0,
        cacheHits: 0,
        cacheMisses: 0,
        failureCount: 0,
        cachedHostCount: 0,
        lastLatencyMs: nil
    )

    public init(
        settings: SettingsService,
        runtime: AppProxyRuntime = .shared,
        dnsRuntime: SecureDnsRuntime = .shared,
        isSystemVPNActive: @escaping @Sendable () -> Bool = SecureDnsService.detectSystemVPN
    ) {
        self.settings = settings
        self.runtime = runtime
        self.dnsRuntime = dnsRuntime
        self.isSystemVPNActive = isSystemVPNActive
        if settings.secureDns.mode != .off {
            self.lastActiveMode = settings.secureDns.mode
        }
        self.externalProxyObserver.token = NotificationCenter.default.addObserver(
            forName: .velaExternalProxyStateChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.mode != .off else { return }
                self.applyCurrentSettings()
            }
        }
        self.appProxyObserver.token = NotificationCenter.default.addObserver(
            forName: .velaProxySettingsChanged,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            // Ignore notifications posted by SecureDnsService itself to avoid recursion.
            guard !(notification.object is SecureDnsService) else { return }
            Task { @MainActor [weak self] in
                guard let self, self.mode != .off else { return }
                self.applyCurrentSettings()
            }
        }
    }

    /// Detects an active system-level VPN / packet tunnel or system HTTP/SOCKS
    /// proxy (e.g. Clash, Shadowrocket, Surge, Loon, Stash).
    public nonisolated static func detectSystemVPN() -> Bool {
        ExternalProxyDetector.detectCurrent()
    }

    public var secureDnsSettings: SecureDnsSettings {
        settings.secureDns
    }

    public var mode: SecureDnsMode {
        settings.secureDns.mode
    }

    public var selectedProfile: SecureDnsProfile {
        let all = settings.secureDns.allProfiles
        if let matched = all.first(where: { $0.id == settings.secureDns.selectedProfileId }) {
            return matched
        }
        return SecureDnsProfile.builtInProfiles[0]
    }

    public var isEnabled: Bool {
        mode != .off
    }

    public var shortProviderName: String {
        switch selectedProfile.id {
        case "alidns": return "阿里云"
        case "tencent": return "腾讯"
        case "cloudflare": return "Cloudflare"
        case "google": return "Google"
        case "quad9": return "Quad9"
        default: return selectedProfile.name
        }
    }

    public var statusDetail: String {
        switch mode {
        case .off:
            return "已关闭"
        case .automatic:
            if isPausedForSystemVPN {
                return "已避让外部代理"
            }
            if isPausedForAppProxy {
                return "已避让应用内代理"
            }
            return "自动 · \(shortProviderName)"
        case .secure:
            if isPausedForSystemVPN {
                return "已避让外部代理"
            }
            if isPausedForAppProxy {
                return "已避让应用内代理"
            }
            return "严格 · \(shortProviderName)"
        }
    }

    // MARK: - Lifecycle & binding

    public func applyCurrentSettings() {
        applyTask?.cancel()
        let current = settings.secureDns
        let profile = selectedProfile

        guard current.mode != .off else {
            isPausedForSystemVPN = false
            isPausedForAppProxy = false
            stopServerAndUnbind()
            return
        }

        // Priority 1: Always yield to an active external proxy / VPN (Clash,
        // Shadowrocket, Surge, Loon, etc.) in both `.automatic` and `.secure`
        // modes so local DoH never breaks Fake-IP or slows overseas traffic.
        let externalActive = isSystemVPNActive()
        if externalActive {
            let alreadyPaused = isPausedForSystemVPN && !isPausedForAppProxy
            isPausedForSystemVPN = true
            isPausedForAppProxy = false
            if alreadyPaused && server == nil && !isProxyRunning && !runtime.hasDoHConfiguration {
                return
            }
            stopServerAndUnbind()
            return
        }

        // Priority 2: Yield when in-app proxy is actively enabled so remote
        // proxy DNS is used directly without spawning a competing local relay.
        if settings.proxySettings.isEffectivelyEnabled {
            let alreadyPaused = isPausedForAppProxy && !isPausedForSystemVPN
            isPausedForSystemVPN = false
            isPausedForAppProxy = true
            if alreadyPaused && server == nil && !isProxyRunning && !runtime.hasDoHConfiguration {
                return
            }
            stopServerAndUnbind()
            return
        }

        isPausedForSystemVPN = false
        isPausedForAppProxy = false

        lastActiveMode = current.mode
        guard let endpointURL = DNSWireCodec.normalizeDoHURL(profile.template) else {
            lastError = SecureDnsValidationError.invalidEndpoint.localizedDescription
            stopServerAndUnbind()
            return
        }

        let allowFallback = (current.mode == .automatic)
        let activeResolver: DoHResolver
        if let existing = resolver {
            activeResolver = existing
        } else {
            let created = DoHResolver(endpointURL: endpointURL)
            resolver = created
            activeResolver = created
        }

        applyTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await activeResolver.updateEndpoint(endpointURL)
            guard !Task.isCancelled else { return }

            let proxyServer: LocalDoHProxyServer
            if let existingServer = self.server {
                existingServer.updatePolicy(resolver: activeResolver, allowSystemFallback: allowFallback)
                proxyServer = existingServer
            } else {
                let createdServer = LocalDoHProxyServer(
                    resolver: activeResolver,
                    allowSystemFallback: allowFallback,
                    runtime: self.dnsRuntime
                )
                createdServer.onListenerFailure = { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.handleListenerDropped()
                    }
                }
                self.server = createdServer
                proxyServer = createdServer
            }

            do {
                let boundPort = try await proxyServer.start()
                guard !Task.isCancelled else { return }
                self.listeningPort = boundPort
                self.isProxyRunning = true
                self.lastError = nil
                self.publishProxyConfiguration(
                    from: proxyServer,
                    resolver: activeResolver,
                    dohHost: endpointURL.host,
                    allowFailover: allowFallback
                )
                await self.refreshStats()
            } catch {
                guard !Task.isCancelled else { return }
                self.isProxyRunning = false
                self.listeningPort = nil
                self.lastError = error.localizedDescription
                self.runtime.updateDoHConfiguration(nil, policy: nil)
                self.syncWebKitDataStores()
            }
        }
    }

    /// Re-verifies the loopback listener when the app returns to foreground,
    /// because iOS may reclaim listening sockets while an app is suspended.
    public func ensureRunningIfNeeded() {
        guard mode != .off else { return }
        let vpnActive = isSystemVPNActive()
        let appProxyActive = !vpnActive && settings.proxySettings.isEffectivelyEnabled
        if vpnActive != isPausedForSystemVPN || appProxyActive != isPausedForAppProxy {
            applyCurrentSettings()
            return
        }
        if vpnActive || appProxyActive { return }
        if let server, server.isRunning, server.port != nil {
            Task { await refreshStats() }
            return
        }
        applyCurrentSettings()
    }

    private func handleListenerDropped() {
        isProxyRunning = false
        listeningPort = nil
        runtime.updateDoHConfiguration(nil)
        syncWebKitDataStores()
    }

    private func stopServerAndUnbind() {
        applyTask?.cancel()
        applyTask = nil
        let hadActiveState = server != nil
            || isProxyRunning
            || listeningPort != nil
            || runtime.hasDoHConfiguration
        server?.stop()
        server = nil
        isProxyRunning = false
        listeningPort = nil
        lastError = nil
        runtime.updateDoHConfiguration(nil, policy: nil)
        dnsRuntime.reset()
        if hadActiveState {
            syncWebKitDataStores()
        }
    }

    private func publishProxyConfiguration(
        from server: LocalDoHProxyServer,
        resolver: DoHResolver,
        dohHost: String?,
        allowFailover: Bool
    ) {
        let config = server.makeProxyConfiguration(
            dohEndpointHost: dohHost,
            allowFailover: allowFailover
        )
        let policy = AppProxyDoHPolicy(
            resolver: resolver,
            allowSystemFallback: allowFailover,
            endpointHost: dohHost
        )
        runtime.updateDoHConfiguration(config, policy: policy)
        syncWebKitDataStores()
    }

    private func syncWebKitDataStores() {
        WKWebsiteDataStore.default().proxyConfigurations = runtime.webConfigurations
        NotificationCenter.default.post(name: .velaProxySettingsChanged, object: self)
        NotificationCenter.default.post(name: .velaSecureDnsSettingsChanged, object: self)
    }

    // MARK: - Settings mutations

    public func setMode(_ newMode: SecureDnsMode) {
        if newMode != .off {
            lastActiveMode = newMode
        }
        settings.update { $0.secureDns.mode = newMode }
        applyCurrentSettings()
    }

    /// One-tap toggle between `.off` and the user's preferred active DoH mode.
    @discardableResult
    public func toggleQuickMode() -> SecureDnsMode {
        let next: SecureDnsMode = (mode == .off) ? lastActiveMode : .off
        setMode(next)
        return next
    }

    public func selectProfile(id: String) {
        settings.update { preferences in
            preferences.secureDns.selectedProfileId = id
            if preferences.secureDns.mode == .off {
                preferences.secureDns.mode = lastActiveMode
            }
        }
        lastTestResult = nil
        applyCurrentSettings()
    }

    public func saveCustomProfile(
        existingId: String? = nil,
        name: String,
        template: String
    ) throws -> SecureDnsProfile {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw SecureDnsValidationError.emptyName
        }
        guard let normalizedURL = DNSWireCodec.normalizeDoHURL(template) else {
            throw SecureDnsValidationError.invalidEndpoint
        }

        let profile = SecureDnsProfile(
            id: existingId ?? "custom-doh-\(UUID().uuidString.lowercased())",
            name: trimmedName,
            template: normalizedURL.absoluteString,
            isBuiltIn: false
        )

        settings.update { preferences in
            if let idx = preferences.secureDns.customProfiles.firstIndex(where: { $0.id == profile.id }) {
                preferences.secureDns.customProfiles[idx] = profile
            } else {
                preferences.secureDns.customProfiles.append(profile)
            }
            preferences.secureDns.selectedProfileId = profile.id
            if preferences.secureDns.mode == .off {
                preferences.secureDns.mode = lastActiveMode
            }
        }
        lastTestResult = nil
        applyCurrentSettings()
        return profile
    }

    public func deleteCustomProfile(id: String) {
        settings.update { preferences in
            preferences.secureDns.customProfiles.removeAll { $0.id == id }
            if preferences.secureDns.selectedProfileId == id {
                preferences.secureDns.selectedProfileId = SecureDnsProfile.builtInProfiles[0].id
            }
        }
        lastTestResult = nil
        applyCurrentSettings()
    }

    // MARK: - Diagnostics & cache

    public func refreshStats() async {
        guard let resolver else {
            stats = DoHStatsSnapshot(
                queryCount: 0,
                cacheHits: 0,
                cacheMisses: 0,
                failureCount: 0,
                cachedHostCount: 0,
                lastLatencyMs: nil
            )
            return
        }
        stats = await resolver.statsSnapshot()
    }

    public func clearCache() async {
        await resolver?.clearCache()
        dnsRuntime.reset()
        await refreshStats()
    }

    public func testProfile(_ profile: SecureDnsProfile, hostname: String = "example.com") async -> DoHProbeResult {
        await testTemplate(profile.template, hostname: hostname)
    }

    public func testTemplate(_ template: String, hostname: String = "example.com") async -> DoHProbeResult {
        isTesting = true
        defer { isTesting = false }
        let result = await DoHResolver.probe(template: template, hostname: hostname)
        lastTestResult = result
        return result
    }
}
