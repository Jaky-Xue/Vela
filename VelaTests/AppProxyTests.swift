//
//  AppProxyTests.swift
//  VelaTests
//
//  Unit tests for iOS 17+ native in-app proxy models, domain normalization,
//  validation, ProxyConfiguration building, runtime snapshot, and persistence.
//

import XCTest
import Foundation
import Network
@testable import Vela

final class AppProxyTests: XCTestCase {
    func testDomainParsingAndNormalizationStripsSchemesPathsAndDuplicates() {
        let parsed = AppProxyBuilder.parseDomainList("""
        https://Example.COM/path?a=1
        .internal.corp, *.local;  localhost
        example.com
        """)
        XCTAssertEqual(parsed, ["example.com", "*.internal.corp", "*.local", "localhost"])
    }

    func testCleanedHostStripsSchemePathAndIPv6Brackets() {
        let httpProfile = ProxyProfile(host: "  https://proxy.example.com/foo  ", port: 8443)
        XCTAssertEqual(httpProfile.cleanedHost, "proxy.example.com")

        let ipv6Profile = ProxyProfile(host: "[::1]", port: 1080)
        XCTAssertEqual(ipv6Profile.cleanedHost, "::1")
    }

    func testValidationRejectsInvalidProfiles() {
        XCTAssertThrowsError(try AppProxyBuilder.validate(ProxyProfile(host: "   ", port: 1080), password: "")) { error in
            XCTAssertEqual(error as? AppProxyValidationError, .emptyHost)
        }

        XCTAssertThrowsError(try AppProxyBuilder.validate(ProxyProfile(host: "127.0.0.1", port: 0), password: "")) { error in
            XCTAssertEqual(error as? AppProxyValidationError, .invalidPort)
        }

        XCTAssertThrowsError(try AppProxyBuilder.validate(ProxyProfile(host: "127.0.0.1", port: 70_000), password: "")) { error in
            XCTAssertEqual(error as? AppProxyValidationError, .invalidPort)
        }

        let authMissing = ProxyProfile(host: "127.0.0.1", port: 1080, requiresAuth: true, username: "alice")
        XCTAssertThrowsError(try AppProxyBuilder.validate(authMissing, password: "")) { error in
            XCTAssertEqual(error as? AppProxyValidationError, .missingCredentials)
        }

        let emptyMatch = ProxyProfile(
            host: "127.0.0.1",
            port: 1080,
            routingMode: .onlyMatchingDomains,
            matchDomains: []
        )
        XCTAssertThrowsError(try AppProxyBuilder.validate(emptyMatch, password: "")) { error in
            XCTAssertEqual(error as? AppProxyValidationError, .emptyMatchDomains)
        }
    }

    func testMakeConfigurationBuildsHTTPHTTPSAndSOCKS5WithRoutingRules() throws {
        let globalHTTP = ProxyProfile(
            protocolType: .http,
            host: "127.0.0.1",
            port: 7890,
            requiresAuth: true,
            username: "user",
            routingMode: .global,
            bypassDomains: ["localhost", "127.0.0.1"]
        )
        let httpRules = AppProxyBuilder.routingRules(for: globalHTTP)
        XCTAssertEqual(httpRules.excludedDomains, ["localhost", "127.0.0.1"])
        XCTAssertTrue(httpRules.matchDomains.isEmpty)
        let httpConfig = try AppProxyBuilder.makeConfiguration(for: globalHTTP, password: "secret")
        XCTAssertTrue(httpConfig.matchDomains.isEmpty)

        let httpsProfile = ProxyProfile(
            protocolType: .https,
            host: "proxy.example.com",
            port: 8443,
            routingMode: .onlyMatchingDomains,
            matchDomains: ["github.com", "*.githubusercontent.com"]
        )
        let httpsRules = AppProxyBuilder.routingRules(for: httpsProfile)
        XCTAssertEqual(httpsRules.matchDomains, ["github.com", "*.githubusercontent.com"])
        XCTAssertTrue(httpsRules.excludedDomains.isEmpty)
        let httpsConfig = try AppProxyBuilder.makeConfiguration(for: httpsProfile, password: "")
        XCTAssertEqual(httpsConfig.matchDomains, ["github.com", "*.githubusercontent.com"])

        let socksProfile = ProxyProfile(
            protocolType: .socks5,
            host: "127.0.0.1",
            port: 1080,
            routingMode: .global,
            bypassDomains: ["localhost", "*.local"]
        )
        let socksRules = AppProxyBuilder.routingRules(for: socksProfile)
        XCTAssertEqual(socksRules.excludedDomains, ["localhost", "*.local"])
        let socksConfig = try AppProxyBuilder.makeConfiguration(for: socksProfile, password: "")
        XCTAssertTrue(socksConfig.matchDomains.isEmpty)
    }

    func testMakeConfigurationsRespectsEnabledFlag() {
        let profile = ProxyProfile(protocolType: .socks5, host: "127.0.0.1", port: 1080)
        var settings = AppProxySettings(enabled: false, activeProfileId: profile.id, profiles: [profile])
        XCTAssertTrue(AppProxyBuilder.makeConfigurations(settings: settings, passwordProvider: { _ in nil }).isEmpty)

        settings.enabled = true
        XCTAssertEqual(AppProxyBuilder.makeConfigurations(settings: settings, passwordProvider: { _ in nil }).count, 1)
    }

    func testAppProxyRuntimeAppliesConfigurationsToSessionConfiguration() throws {
        let runtime = AppProxyRuntime()
        let profile = ProxyProfile(protocolType: .socks5, host: "127.0.0.1", port: 1080)
        let proxyConfig = try AppProxyBuilder.makeConfiguration(for: profile, password: "")

        runtime.update(webConfigurations: [proxyConfig], appServiceConfigurations: [proxyConfig])
        XCTAssertTrue(runtime.hasActiveAppServiceProxy)

        let sessionConfig = URLSessionConfiguration.ephemeral
        runtime.applyToAppServiceSession(sessionConfig)
        XCTAssertEqual(sessionConfig.proxyConfigurations.count, 1)

        runtime.update(webConfigurations: [proxyConfig], appServiceConfigurations: [])
        XCTAssertFalse(runtime.hasActiveAppServiceProxy)
        let directConfig = URLSessionConfiguration.ephemeral
        runtime.applyToAppServiceSession(directConfig)
        XCTAssertTrue(directConfig.proxyConfigurations.isEmpty)
    }

    @MainActor
    func testProxySettingsPersistAcrossSettingsServiceReload() {
        let suite = "AppProxyTests-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            XCTFail("could not create isolated UserDefaults")
            return
        }
        defer { defaults.removePersistentDomain(forName: suite) }

        let service = SettingsService(defaults: defaults)
        let profile = ProxyProfile(name: "Local Clash", protocolType: .http, host: "127.0.0.1", port: 7890)
        service.updateProxySettings { proxy in
            proxy.profiles = [profile]
            proxy.activeProfileId = profile.id
            proxy.enabled = true
            proxy.applyToAppServices = false
        }

        let reloaded = SettingsService(defaults: defaults)
        XCTAssertTrue(reloaded.proxySettings.enabled)
        XCTAssertEqual(reloaded.proxySettings.activeProfile?.name, "Local Clash")
        XCTAssertEqual(reloaded.proxySettings.activeProfile?.port, 7890)
        XCTAssertFalse(reloaded.proxySettings.applyToAppServices)
    }

    func testSanitizePortInputHandlesFullWidthNonDigitsAndLengthCap() {
        XCTAssertEqual(AppProxyBuilder.sanitizePortInput("７８９０"), "7890")
        XCTAssertEqual(AppProxyBuilder.sanitizePortInput("abc1080xyz"), "1080")
        XCTAssertEqual(AppProxyBuilder.sanitizePortInput("12345678"), "12345")
        XCTAssertEqual(AppProxyBuilder.sanitizePortInput(":8080/"), "8080")
    }

    func testParseProxyURISupportsHTTPHTTPSAndSOCKS5WithCredentialsAndIPv6() {
        let socks = AppProxyBuilder.parseProxyURI("socks5://alice:p%40ss@127.0.0.1:1080#HomeProxy")
        XCTAssertEqual(socks?.profile.protocolType, .socks5)
        XCTAssertEqual(socks?.profile.host, "127.0.0.1")
        XCTAssertEqual(socks?.profile.port, 1080)
        XCTAssertEqual(socks?.profile.username, "alice")
        XCTAssertEqual(socks?.password, "p@ss")
        XCTAssertEqual(socks?.profile.name, "HomeProxy")
        XCTAssertTrue(socks?.profile.requiresAuth ?? false)

        let httpsDefault = AppProxyBuilder.parseProxyURI("https://proxy.example.com")
        XCTAssertEqual(httpsDefault?.profile.protocolType, .https)
        XCTAssertEqual(httpsDefault?.profile.port, 8443)
        XCTAssertFalse(httpsDefault?.profile.requiresAuth ?? true)

        let ipv6 = AppProxyBuilder.parseProxyURI("http://[::1]:7890")
        XCTAssertEqual(ipv6?.profile.protocolType, .http)
        XCTAssertEqual(ipv6?.profile.cleanedHost, "::1")
        XCTAssertEqual(ipv6?.profile.port, 7890)

        XCTAssertNil(AppProxyBuilder.parseProxyURI("not a proxy uri"))
        XCTAssertNil(AppProxyBuilder.parseProxyURI("ftp://127.0.0.1:21"))
    }

    func testCleanedHostExtractsEmbeddedPortWithoutBreakingIPv6() {
        let lanHostPort = ProxyProfile.extractHostAndPort(from: "http://192.168.1.25:7890/test")
        XCTAssertEqual(lanHostPort.host, "192.168.1.25")
        XCTAssertEqual(lanHostPort.port, 7890)

        let bracketedIPv6 = ProxyProfile.extractHostAndPort(from: "[::1]:1080")
        XCTAssertEqual(bracketedIPv6.host, "::1")
        XCTAssertEqual(bracketedIPv6.port, 1080)

        let rawIPv6 = ProxyProfile.extractHostAndPort(from: "fe80::1")
        XCTAssertEqual(rawIPv6.host, "fe80::1")
        XCTAssertNil(rawIPv6.port)
    }

    func testProbeConfigurationStripsDomainRoutingRulesAndDisablesFailover() throws {
        let scopedProfile = ProxyProfile(
            protocolType: .http,
            host: "192.168.1.10",
            port: 7890,
            routingMode: .onlyMatchingDomains,
            matchDomains: ["github.com"]
        )
        let normalConfig = try AppProxyBuilder.makeConfiguration(for: scopedProfile, password: "", forProbe: false)
        XCTAssertEqual(normalConfig.matchDomains, ["github.com"])
        XCTAssertFalse(normalConfig.allowFailover)

        let probeConfig = try AppProxyBuilder.makeConfiguration(for: scopedProfile, password: "", forProbe: true)
        XCTAssertTrue(probeConfig.matchDomains.isEmpty)
        XCTAssertTrue(probeConfig.excludedDomains.isEmpty)
        XCTAssertFalse(probeConfig.allowFailover)
    }

    func testLocalNetworkHostDetectionIdentifiesPrivateRanges() {
        XCTAssertTrue(AppProxyService.isLocalNetworkHost("192.168.1.100"))
        XCTAssertTrue(AppProxyService.isLocalNetworkHost("10.0.0.2"))
        XCTAssertTrue(AppProxyService.isLocalNetworkHost("172.16.0.5"))
        XCTAssertTrue(AppProxyService.isLocalNetworkHost("macbook.local"))
        XCTAssertFalse(AppProxyService.isLocalNetworkHost("127.0.0.1"))
        XCTAssertFalse(AppProxyService.isLocalNetworkHost("172.32.0.1"))
        XCTAssertFalse(AppProxyService.isLocalNetworkHost("proxy.example.com"))
    }

    func testAppProxyRuntimeTracksActiveCredential() throws {
        let runtime = AppProxyRuntime()
        let profile = ProxyProfile(protocolType: .http, host: "127.0.0.1", port: 7890, requiresAuth: true, username: "alice")
        let config = try AppProxyBuilder.makeConfiguration(for: profile, password: "secret")

        runtime.update(
            webConfigurations: [config],
            appServiceConfigurations: [config],
            credential: ("alice", "secret")
        )
        XCTAssertEqual(runtime.activeCredential?.username, "alice")
        XCTAssertEqual(runtime.activeCredential?.password, "secret")

        runtime.update(webConfigurations: [], appServiceConfigurations: [], credential: nil)
        XCTAssertNil(runtime.activeCredential)
    }

    func testUnsupportedProxySchemeDetectsTunnelProtocols() {
        XCTAssertEqual(AppProxyBuilder.unsupportedProxyScheme(in: "ss://abc@1.2.3.4:8388"), "SS")
        XCTAssertEqual(AppProxyBuilder.unsupportedProxyScheme(in: "vmess://eyJ2IjoiMiJ9"), "VMESS")
        XCTAssertEqual(AppProxyBuilder.unsupportedProxyScheme(in: "vless://uuid@example.com:443"), "VLESS")
        XCTAssertEqual(AppProxyBuilder.unsupportedProxyScheme(in: "trojan://pass@example.com:443"), "TROJAN")
        XCTAssertNil(AppProxyBuilder.unsupportedProxyScheme(in: "socks5://127.0.0.1:1080"))
        XCTAssertNil(AppProxyBuilder.unsupportedProxyScheme(in: "http://127.0.0.1:7890"))
    }

    func testParseHTTPStatusCodeParsesStandardConnectResponses() {
        XCTAssertEqual(ProxyProbeEngine.parseHTTPStatusCode(from: "HTTP/1.1 200 Connection Established"), 200)
        XCTAssertEqual(ProxyProbeEngine.parseHTTPStatusCode(from: "HTTP/1.0 407 Proxy Authentication Required"), 407)
        XCTAssertNil(ProxyProbeEngine.parseHTTPStatusCode(from: "NOT-HTTP"))
    }

    func testGlobalProxyConfigurationExcludesOwnHostToPreventLoop() throws {
        let profile = ProxyProfile(
            protocolType: .socks5,
            host: "proxy.example.com",
            port: 1080,
            routingMode: .global,
            bypassDomains: ["localhost"]
        )
        let excluded = AppProxyBuilder.effectiveExcludedDomains(for: profile)
        XCTAssertTrue(excluded.contains("proxy.example.com"))
        XCTAssertTrue(excluded.contains("localhost"))
        _ = try AppProxyBuilder.makeConfiguration(for: profile, password: "", forProbe: false)
    }

    func testProbeHandshakeDetectsHTTPConnectSuccessAuthFailureAndProtocolMismatch() async throws {
        let httpOkPort = try await startMockProxyListener(reply: Data("HTTP/1.1 200 Connection Established\r\n\r\n".utf8))
        defer { httpOkPort.listener.cancel() }

        let okProfile = ProxyProfile(protocolType: .http, host: "127.0.0.1", port: Int(httpOkPort.port))
        let okOutcome = await ProxyProbeEngine.probeHandshake(profile: okProfile, password: "", timeoutSeconds: 4)
        if case .established = okOutcome {
            // Expected
        } else {
            XCTFail("Expected established handshake, got \(okOutcome)")
        }

        // Configuring SOCKS5 against the same HTTP responder should detect protocol mismatch.
        let wrongProtoProfile = ProxyProfile(protocolType: .socks5, host: "127.0.0.1", port: Int(httpOkPort.port))
        let mismatchOutcome = await ProxyProbeEngine.probeHandshake(profile: wrongProtoProfile, password: "", timeoutSeconds: 4)
        if case let .protocolMismatch(suggested, _) = mismatchOutcome {
            XCTAssertEqual(suggested, .http)
        } else {
            XCTFail("Expected protocolMismatch(.http), got \(mismatchOutcome)")
        }

        let http407Port = try await startMockProxyListener(reply: Data("HTTP/1.1 407 Proxy Authentication Required\r\n\r\n".utf8))
        defer { http407Port.listener.cancel() }
        let authFailProfile = ProxyProfile(protocolType: .http, host: "127.0.0.1", port: Int(http407Port.port))
        let authOutcome = await ProxyProbeEngine.probeHandshake(profile: authFailProfile, password: "", timeoutSeconds: 4)
        if case let .failure(stage, _) = authOutcome {
            XCTAssertEqual(stage, .auth)
        } else {
            XCTFail("Expected auth failure, got \(authOutcome)")
        }
    }

    private func startMockProxyListener(reply: Data) async throws -> (listener: NWListener, port: UInt16) {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: params)
        let queue = DispatchQueue(label: "org.vela.tests.mockproxy.\(UUID().uuidString)")

        listener.newConnectionHandler = { conn in
            conn.start(queue: queue)
            conn.receive(minimumIncompleteLength: 1, maximumLength: 1024) { _, _, _, _ in
                conn.send(content: reply, completion: .contentProcessed { _ in
                    conn.cancel()
                })
            }
        }

        let boundPort: UInt16 = try await withCheckedThrowingContinuation { continuation in
            var resumed = false
            listener.stateUpdateHandler = { state in
                guard !resumed else { return }
                switch state {
                case .ready:
                    if let port = listener.port?.rawValue {
                        resumed = true
                        continuation.resume(returning: port)
                    }
                case let .failed(error):
                    resumed = true
                    continuation.resume(throwing: error)
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
        return (listener, boundPort)
    }
}
