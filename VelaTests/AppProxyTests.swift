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

    func testRuleMatcherSupportsWildcardsIPv4IPv6AndCIDRRanges() {
        XCTAssertTrue(ProxyRuleMatcher.matches(host: "example.com", rule: "example.com"))
        XCTAssertTrue(ProxyRuleMatcher.matches(host: "sub.example.com", rule: "*.example.com"))
        XCTAssertTrue(ProxyRuleMatcher.matches(host: "example.com", rule: "*.example.com"))
        XCTAssertFalse(ProxyRuleMatcher.matches(host: "badexample.com", rule: "*.example.com"))

        XCTAssertTrue(ProxyRuleMatcher.matches(host: "192.168.12.34", rule: "192.168.0.0/16"))
        XCTAssertFalse(ProxyRuleMatcher.matches(host: "192.169.0.1", rule: "192.168.0.0/16"))
        XCTAssertTrue(ProxyRuleMatcher.matches(host: "10.20.30.40", rule: "10.0.0.0/8"))

        XCTAssertTrue(ProxyRuleMatcher.matches(host: "fd12:3456::1", rule: "fc00::/7"))
        XCTAssertFalse(ProxyRuleMatcher.matches(host: "2001:db8::1", rule: "fc00::/7"))

        let globalProfile = ProxyProfile(
            protocolType: .socks5,
            host: "proxy.corp.net",
            port: 1080,
            routingMode: .global,
            bypassDomains: ["192.168.0.0/16", "*.local", "direct.org"]
        )
        XCTAssertEqual(ProxyRuleMatcher.decide(host: "192.168.1.5", for: globalProfile), .direct)
        XCTAssertEqual(ProxyRuleMatcher.decide(host: "printer.local", for: globalProfile), .direct)
        XCTAssertEqual(ProxyRuleMatcher.decide(host: "proxy.corp.net", for: globalProfile), .direct)
        XCTAssertEqual(ProxyRuleMatcher.decide(host: "127.0.0.1", for: globalProfile), .direct)
        XCTAssertEqual(ProxyRuleMatcher.decide(host: "github.com", for: globalProfile), .proxy)

        let scopedProfile = ProxyProfile(
            protocolType: .http,
            host: "127.0.0.1",
            port: 7890,
            routingMode: .onlyMatchingDomains,
            matchDomains: ["*.github.com", "10.0.0.0/8"]
        )
        XCTAssertEqual(ProxyRuleMatcher.decide(host: "api.github.com", for: scopedProfile), .proxy)
        XCTAssertEqual(ProxyRuleMatcher.decide(host: "10.1.2.3", for: scopedProfile), .proxy)
        XCTAssertEqual(ProxyRuleMatcher.decide(host: "apple.com", for: scopedProfile), .direct)
    }

    func testDomainListNormalizationPreservesCIDRButStripsURLPaths() {
        let parsed = AppProxyBuilder.parseDomainList("""
        192.168.0.0/16
        fc00::/7
        https://example.com/some/path?q=1
        """)
        XCTAssertEqual(parsed, ["192.168.0.0/16", "fc00::/7", "example.com"])
    }

    func testRuntimeUnifiedRelaySuppressesDuplicateDoHConfigAndTracksProxyFailures() throws {
        let runtime = AppProxyRuntime()
        let relayConfig = ProxyConfiguration(
            socksv5Proxy: .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: 10801)!)
        )
        let dohConfig = ProxyConfiguration(
            socksv5Proxy: .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: 10802)!)
        )

        runtime.updateDoHConfiguration(dohConfig)
        XCTAssertEqual(runtime.webConfigurations.count, 1)

        // With unified relay active, webConfigurations contains only the unified relay.
        runtime.update(
            webConfigurations: [relayConfig],
            appServiceConfigurations: [relayConfig],
            credential: nil,
            usesUnifiedRelay: true
        )
        XCTAssertEqual(runtime.webConfigurations.count, 1)
        XCTAssertEqual(runtime.appServiceConfigurations.count, 1)

        runtime.recordProxyFailure(host: "Example.COM", message: "代理认证失败（HTTP 407）")
        XCTAssertEqual(runtime.recentProxyFailure(forHost: "example.com")?.message, "代理认证失败（HTTP 407）")
        runtime.clearProxyFailure(host: "example.com")
        XCTAssertNil(runtime.recentProxyFailure(forHost: "example.com"))
    }

    func testParseExitIPJSONHandlesIPWhoIsAndIPifyPayloads() {
        let ipwho = Data("""
        {"ip":"203.0.113.42","country":"Japan","city":"Tokyo","connection":{"isp":"Example Telecom"}}
        """.utf8)
        let parsedPrimary = AppProxyService.parseExitIPJSON(ipwho, viaProxy: true)
        XCTAssertEqual(parsedPrimary?.ip, "203.0.113.42")
        XCTAssertEqual(parsedPrimary?.location, "Japan Tokyo")
        XCTAssertEqual(parsedPrimary?.isp, "Example Telecom")
        XCTAssertEqual(parsedPrimary?.viaProxy, true)

        let ipify = Data("{\"ip\":\"198.51.100.7\"}".utf8)
        let parsedFallback = AppProxyService.parseExitIPJSON(ipify, viaProxy: false)
        XCTAssertEqual(parsedFallback?.ip, "198.51.100.7")
        XCTAssertNil(parsedFallback?.location)
        XCTAssertEqual(parsedFallback?.viaProxy, false)
    }

    @MainActor
    func testToggleHostRuleSwitchesSiteBetweenProxyAndDirect() throws {
        let suite = "AppProxyToggleHostTests-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            XCTFail("could not create isolated UserDefaults")
            return
        }
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = SettingsService(defaults: defaults)
        let runtime = AppProxyRuntime()
        let service = AppProxyService(settings: settings, runtime: runtime)

        let profile = ProxyProfile(
            name: "Test",
            protocolType: .http,
            host: "127.0.0.1",
            port: 7890,
            routingMode: .global,
            bypassDomains: ["localhost"]
        )
        try service.saveProfile(profile, password: "")

        XCTAssertEqual(service.routeDecision(forHost: "example.com"), .proxy)
        XCTAssertEqual(service.toggleHostRule("example.com"), .direct)
        XCTAssertEqual(service.routeDecision(forHost: "example.com"), .direct)
        XCTAssertEqual(service.toggleHostRule("example.com"), .proxy)
        XCTAssertEqual(service.routeDecision(forHost: "example.com"), .proxy)
    }

    func testLocalAppProxyServerStartsHotSwapsPolicyAndRelaysViaUpstreamHTTPConnect() async throws {
        let mockUpstream = try await startMockProxyListener(
            reply: Data("HTTP/1.1 200 Connection Established\r\n\r\nPING-OK".utf8)
        )
        defer { mockUpstream.listener.cancel() }

        let profile = ProxyProfile(
            name: "MockHTTP",
            protocolType: .http,
            host: "127.0.0.1",
            port: Int(mockUpstream.port),
            routingMode: .global,
            bypassDomains: ["localhost"]
        )
        let runtime = AppProxyRuntime()
        let relay = LocalAppProxyServer(
            policy: .init(profile: profile, password: ""),
            runtime: runtime
        )
        defer { relay.stop() }

        let port = try await relay.start()
        XCTAssertGreaterThan(port, 0)
        XCTAssertTrue(relay.isRunning)

        let config = relay.makeProxyConfiguration()
        XCTAssertNotNil(config)
        XCTAssertEqual(config?.allowFailover, false)

        // Hot-swap policy keeps the same loopback port.
        let updatedProfile = ProxyProfile(
            id: profile.id,
            name: "MockHTTP-Updated",
            protocolType: .http,
            host: "127.0.0.1",
            port: Int(mockUpstream.port),
            routingMode: .global,
            bypassDomains: ["localhost", "bypass.example"]
        )
        relay.updatePolicy(.init(profile: updatedProfile, password: ""), disconnectActiveSessions: true)
        XCTAssertEqual(relay.port, port)

        // Perform a real SOCKS5 handshake to the loopback relay targeting example.com:443
        // and verify it tunnels through mockUpstream and receives "PING-OK".
        let clientParams = NWParameters.tcp
        clientParams.preferNoProxies = true
        let client = NWConnection(
            to: .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: port)!),
            using: clientParams
        )
        let queue = DispatchQueue(label: "org.vela.tests.relayclient")
        defer { client.cancel() }

        let receivedPayload: Data = try await withCheckedThrowingContinuation { continuation in
            let lock = NSLock()
            var resumed = false
            func finish(_ result: Result<Data, Error>) {
                lock.lock()
                guard !resumed else { lock.unlock(); return }
                resumed = true
                lock.unlock()
                client.stateUpdateHandler = nil
                switch result {
                case let .success(data): continuation.resume(returning: data)
                case let .failure(error): continuation.resume(throwing: error)
                }
            }

            client.stateUpdateHandler = { state in
                if case .ready = state {
                    // SOCKS5 greeting: VER=5, NMETHODS=1, NOAUTH=0
                    client.send(content: Data([0x05, 0x01, 0x00]), completion: .contentProcessed { err in
                        if let err { finish(.failure(err)); return }
                        client.receive(minimumIncompleteLength: 2, maximumLength: 2) { greetingResp, _, _, err in
                            if let err { finish(.failure(err)); return }
                            guard greetingResp == Data([0x05, 0x00]) else {
                                finish(.failure(NSError(domain: "Test", code: 1)))
                                return
                            }
                            // SOCKS5 CONNECT example.com:443 (ATYP=0x03)
                            let domain = Array("example.com".utf8)
                            var req = Data([0x05, 0x01, 0x00, 0x03, UInt8(domain.count)])
                            req.append(contentsOf: domain)
                            req.append(contentsOf: [0x01, 0xBB])
                            client.send(content: req, completion: .contentProcessed { err in
                                if let err { finish(.failure(err)); return }
                                client.receive(minimumIncompleteLength: 10, maximumLength: 10) { connectResp, _, _, err in
                                    if let err { finish(.failure(err)); return }
                                    guard let connectResp, connectResp.count == 10, connectResp[1] == 0x00 else {
                                        finish(.failure(NSError(domain: "Test", code: 2)))
                                        return
                                    }
                                    client.receive(minimumIncompleteLength: 7, maximumLength: 64) { payload, _, _, err in
                                        if let err { finish(.failure(err)); return }
                                        finish(.success(payload ?? Data()))
                                    }
                                }
                            })
                        }
                    })
                } else if case let .failed(err) = state {
                    finish(.failure(err))
                }
            }
            client.start(queue: queue)
        }

        XCTAssertEqual(String(data: receivedPayload, encoding: .utf8), "PING-OK")
        let stats = relay.statsSnapshot()
        XCTAssertEqual(stats.totalProxiedConnections, 1)
        XCTAssertGreaterThanOrEqual(stats.bytesReceived, 7)
    }

    func testLocalAppProxyServerAcceptsHTTPConnectAndRecordsDomainEvent() async throws {
        let mockUpstream = try await startMockProxyListener(
            reply: Data("HTTP/1.1 200 Connection Established\r\n\r\nYT-TUNNEL-OK".utf8)
        )
        defer { mockUpstream.listener.cancel() }

        let profile = ProxyProfile(
            name: "LANClash",
            protocolType: .http,
            host: "127.0.0.1",
            port: Int(mockUpstream.port),
            routingMode: .global,
            bypassDomains: ["localhost"]
        )
        let relay = LocalAppProxyServer(
            policy: .init(profile: profile, password: ""),
            runtime: AppProxyRuntime()
        )
        defer { relay.stop() }

        let port = try await relay.start()
        let clientParams = NWParameters.tcp
        clientParams.preferNoProxies = true
        let client = NWConnection(
            to: .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: port)!),
            using: clientParams
        )
        let queue = DispatchQueue(label: "org.vela.tests.httpconnectclient")
        defer { client.cancel() }

        let responseText: String = try await withCheckedThrowingContinuation { continuation in
            let lock = NSLock()
            var resumed = false
            var accumulated = Data()
            func finish(_ result: Result<String, Error>) {
                lock.lock()
                guard !resumed else { lock.unlock(); return }
                resumed = true
                lock.unlock()
                client.stateUpdateHandler = nil
                switch result {
                case let .success(text): continuation.resume(returning: text)
                case let .failure(error): continuation.resume(throwing: error)
                }
            }

            func readLoop() {
                client.receive(minimumIncompleteLength: 1, maximumLength: 1024) { data, _, isComplete, err in
                    if let data, !data.isEmpty {
                        accumulated.append(data)
                        if let text = String(data: accumulated, encoding: .utf8),
                           text.contains("YT-TUNNEL-OK") {
                            finish(.success(text))
                            return
                        }
                    }
                    if let err {
                        finish(.failure(err))
                    } else if isComplete {
                        finish(.success(String(data: accumulated, encoding: .utf8) ?? ""))
                    } else {
                        readLoop()
                    }
                }
            }

            client.stateUpdateHandler = { state in
                if case .ready = state {
                    let req = "CONNECT www.youtube.com:443 HTTP/1.1\r\nHost: www.youtube.com:443\r\n\r\n"
                    client.send(content: Data(req.utf8), completion: .contentProcessed { err in
                        if let err { finish(.failure(err)); return }
                        readLoop()
                    })
                } else if case let .failed(err) = state {
                    finish(.failure(err))
                }
            }
            client.start(queue: queue)
        }

        XCTAssertTrue(responseText.contains("200 Connection Established"))
        XCTAssertTrue(responseText.contains("YT-TUNNEL-OK"))

        let stats = relay.statsSnapshot()
        XCTAssertEqual(stats.totalProxiedConnections, 1)
        XCTAssertEqual(stats.recentEvents.first?.target, "www.youtube.com:443")
        XCTAssertEqual(stats.recentEvents.first?.isDomain, true)
        XCTAssertEqual(stats.recentEvents.first?.route, .proxy)
        XCTAssertEqual(stats.recentEvents.first?.succeeded, true)
    }

    func testParseCloudflareTraceExtractsIPAndLocation() {
        let trace = Data("""
        fl=29f123
        h=www.cloudflare.com
        ip=198.51.100.88
        ts=1700000000.123
        loc=JP
        """.utf8)
        let info = AppProxyService.parseCloudflareTrace(trace, viaProxy: true)
        XCTAssertEqual(info?.ip, "198.51.100.88")
        XCTAssertEqual(info?.location, "JP")
        XCTAssertEqual(info?.viaProxy, true)
    }
}
