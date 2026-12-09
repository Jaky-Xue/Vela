//
//  AppProxyService.swift
//  Vela
//
//  Manages in-app proxy profiles, Keychain credentials, live WebKit data store
//  binding, and connectivity tests.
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

    public static let defaultProbeURL = URL(string: "https://captive.apple.com/hotspot-detect.html")!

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
        runtime.update(webConfigurations: webConfigs, appServiceConfigurations: appServiceConfigs)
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
            if let index = proxy.profiles.firstIndex(where: { $0.id == normalized.id }) {
                proxy.profiles[index] = normalized
            } else {
                proxy.profiles.append(normalized)
            }
            if proxy.activeProfileId == nil {
                proxy.activeProfileId = normalized.id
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
        probeURL: URL = AppProxyService.defaultProbeURL
    ) async -> ProxyProbeResult {
        isTesting = true
        defer { isTesting = false }

        let config: ProxyConfiguration
        do {
            config = try AppProxyBuilder.makeConfiguration(for: profile, password: password)
        } catch {
            let result = ProxyProbeResult.failure(message: error.localizedDescription)
            lastTestResult = result
            return result
        }

        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.httpCookieStorage = nil
        sessionConfiguration.urlCredentialStorage = nil
        sessionConfiguration.urlCache = nil
        sessionConfiguration.requestCachePolicy = .reloadIgnoringLocalCacheData
        sessionConfiguration.timeoutIntervalForRequest = 10
        sessionConfiguration.timeoutIntervalForResource = 12
        sessionConfiguration.proxyConfigurations = [config]

        let session = URLSession(configuration: sessionConfiguration)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: probeURL)
        request.httpMethod = "HEAD"
        request.cachePolicy = .reloadIgnoringLocalCacheData

        let start = Date()
        do {
            let (_, response) = try await session.data(for: request)
            let latencyMs = max(1, Int(Date().timeIntervalSince(start) * 1000))
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 200
            let result: ProxyProbeResult
            if statusCode == 407 {
                result = .failure(message: "代理服务器拒绝认证（HTTP 407），请检查用户名和密码。")
            } else {
                result = .success(statusCode: statusCode, latencyMs: latencyMs)
            }
            lastTestResult = result
            return result
        } catch {
            let result = ProxyProbeResult.failure(message: Self.describeProbeError(error))
            lastTestResult = result
            return result
        }
    }

    private static func describeProbeError(_ error: Error) -> String {
        let nsError = error as NSError
        switch nsError.code {
        case NSURLErrorTimedOut:
            return "代理连接超时，请检查地址、端口及网络可达性。"
        case NSURLErrorCannotConnectToHost, NSURLErrorNetworkConnectionLost:
            return "无法连接到代理服务器，请确认代理服务已启动且端口正确。"
        case NSURLErrorCannotFindHost:
            return "找不到代理服务器域名。"
        case NSURLErrorUserAuthenticationRequired:
            return "代理服务器要求身份认证，请核对用户名和密码。"
        default:
            return "代理测试失败：\(error.localizedDescription)"
        }
    }
}
