//
//  SecureDnsTests.swift
//  VelaTests
//
//  Verifies RFC 1035/8484 DNS wire encoding/decoding, DoHResolver caching &
//  error handling, end-to-end loopback SOCKS5 DoH proxying, AppProxyRuntime
//  composition, SecureDnsService persistence, and expanded menu routing.
//

import XCTest
import Network
import WebKit
@testable import Vela

final class SecureDnsTests: XCTestCase {
    // MARK: - Wire codec

    func testEncodeQueryProducesValidRFC8484Packet() throws {
        let queryA = try DNSWireCodec.encodeQuery(hostname: "Example.COM.", type: .a)
        XCTAssertGreaterThanOrEqual(queryA.count, 12 + 13 + 4)
        // ID = 0x0000, Flags = 0x0100 (RD=1), QDCOUNT = 1
        XCTAssertEqual(Array(queryA.prefix(6)), [0x00, 0x00, 0x01, 0x00, 0x00, 0x01])
        // QTYPE = A (1), QCLASS = IN (1)
        XCTAssertEqual(Array(queryA.suffix(4)), [0x00, 0x01, 0x00, 0x01])

        let queryAAAA = try DNSWireCodec.encodeQuery(hostname: "example.com", type: .aaaa)
        XCTAssertEqual(Array(queryAAAA.suffix(4)), [0x00, 0x1C, 0x00, 0x01])
    }

    func testEncodeQueryRejectsInvalidHostnames() {
        XCTAssertThrowsError(try DNSWireCodec.encodeQuery(hostname: "", type: .a))
        XCTAssertThrowsError(try DNSWireCodec.encodeQuery(hostname: "a..b.com", type: .a))
        let longLabel = String(repeating: "a", count: 64) + ".com"
        XCTAssertThrowsError(try DNSWireCodec.encodeQuery(hostname: longLabel, type: .a))
    }

    func testDecodeResponseParsesCompressedAAndAAAARecords() throws {
        let packetA = Self.makeDNSResponse(
            hostname: "example.com",
            qtype: .a,
            rcode: 0,
            ipv4: [93, 184, 216, 34],
            ttl: 300
        )
        let decodedA = try DNSWireCodec.decodeResponse(packetA)
        XCTAssertTrue(decodedA.isNoError)
        XCTAssertFalse(decodedA.isNxDomain)
        XCTAssertEqual(decodedA.addresses, ["93.184.216.34"])
        XCTAssertEqual(decodedA.minTTL, 300)

        let packetAAAA = Self.makeDNSResponse(
            hostname: "example.com",
            qtype: .aaaa,
            rcode: 0,
            ipv6: [0x26, 0x06, 0x28, 0x00, 0x02, 0x20, 0x00, 0x01, 0x02, 0x48, 0x18, 0x93, 0x25, 0xc8, 0x19, 0x46],
            ttl: 120
        )
        let decodedAAAA = try DNSWireCodec.decodeResponse(packetAAAA)
        XCTAssertTrue(decodedAAAA.isNoError)
        XCTAssertEqual(decodedAAAA.addresses.count, 1)
        XCTAssertTrue(decodedAAAA.addresses[0].contains(":"))
        XCTAssertEqual(decodedAAAA.minTTL, 120)
    }

    func testDecodeResponseRecognizesNxDomainAndRejectsTruncatedPackets() throws {
        let nx = Self.makeDNSResponse(hostname: "missing.invalid", qtype: .a, rcode: 3)
        let decoded = try DNSWireCodec.decodeResponse(nx)
        XCTAssertTrue(decoded.isNxDomain)
        XCTAssertTrue(decoded.addresses.isEmpty)

        XCTAssertThrowsError(try DNSWireCodec.decodeResponse(Data([0x00, 0x01, 0x02])))
    }

    func testNormalizeDoHURLValidatesHTTPSAndStripsTemplateSuffix() {
        XCTAssertEqual(
            DNSWireCodec.normalizeDoHURL("https://dns.alidns.com/dns-query{?dns}")?.absoluteString,
            "https://dns.alidns.com/dns-query"
        )
        XCTAssertEqual(
            DNSWireCodec.normalizeDoHURL("  https://doh.pub/dns-query  ")?.absoluteString,
            "https://doh.pub/dns-query"
        )
        XCTAssertNil(DNSWireCodec.normalizeDoHURL("http://dns.alidns.com/dns-query"))
        XCTAssertNil(DNSWireCodec.normalizeDoHURL("not-a-url"))
        XCTAssertNil(DNSWireCodec.normalizeDoHURL(""))
    }

    func testIPLiteralDetection() {
        XCTAssertTrue(DNSWireCodec.isIPLiteral("127.0.0.1"))
        XCTAssertTrue(DNSWireCodec.isIPLiteral("::1"))
        XCTAssertTrue(DNSWireCodec.isIPLiteral("[2001:db8::1]"))
        XCTAssertFalse(DNSWireCodec.isIPLiteral("example.com"))
    }

    // MARK: - DoH resolver

    func testDoHResolverCachesAndOrdersIPv4BeforeIPv6() async throws {
        let counter = QueryCounter()
        let endpoint = URL(string: "https://mock.doh.test/dns-query")!
        let resolver = DoHResolver(endpointURL: endpoint) { request in
            counter.increment()
            let body = try XCTUnwrap(request.httpBody)
            let qtype = (UInt16(body[body.count - 4]) << 8) | UInt16(body[body.count - 3])
            let response = HTTPURLResponse(
                url: endpoint,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/dns-message"]
            )!
            if qtype == DNSRecordType.a.rawValue {
                return (Self.makeDNSResponse(hostname: "example.com", qtype: .a, rcode: 0, ipv4: [1, 2, 3, 4], ttl: 180), response)
            } else {
                return (Self.makeDNSResponse(hostname: "example.com", qtype: .aaaa, rcode: 0, ipv6: [0x20, 0x01, 0x0d, 0xb8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1], ttl: 180), response)
            }
        }

        let first = try await resolver.resolve(host: "example.com")
        XCTAssertFalse(first.fromCache)
        XCTAssertEqual(first.addresses.first, "1.2.3.4")
        XCTAssertEqual(first.addresses.count, 2)
        XCTAssertEqual(counter.value, 2) // One A + one AAAA query

        let second = try await resolver.resolve(host: "EXAMPLE.COM")
        XCTAssertTrue(second.fromCache)
        XCTAssertEqual(second.addresses, first.addresses)
        XCTAssertEqual(counter.value, 2) // Served from TTL cache

        let stats = await resolver.statsSnapshot()
        XCTAssertEqual(stats.queryCount, 2)
        XCTAssertEqual(stats.cacheHits, 1)
        XCTAssertEqual(stats.cacheMisses, 1)
        XCTAssertEqual(stats.cachedHostCount, 1)

        await resolver.clearCache()
        let afterClear = await resolver.statsSnapshot()
        XCTAssertEqual(afterClear.cachedHostCount, 0)
    }

    func testDoHResolverReportsNxDomain() async {
        let endpoint = URL(string: "https://mock.doh.test/dns-query")!
        let resolver = DoHResolver(endpointURL: endpoint) { request in
            let body = try XCTUnwrap(request.httpBody)
            let qtypeRaw = (UInt16(body[body.count - 4]) << 8) | UInt16(body[body.count - 3])
            let qtype: DNSRecordType = qtypeRaw == DNSRecordType.aaaa.rawValue ? .aaaa : .a
            let response = HTTPURLResponse(url: endpoint, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Self.makeDNSResponse(hostname: "nx.invalid", qtype: qtype, rcode: 3), response)
        }

        do {
            _ = try await resolver.resolve(host: "nx.invalid")
            XCTFail("Expected nxDomain error")
        } catch let error as DoHResolutionError {
            XCTAssertEqual(error, .nxDomain(host: "nx.invalid"))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    // MARK: - End-to-end loopback SOCKS5 DoH proxy

    @MainActor
    func testLocalDoHProxyServerResolvesAndRelaysHTTPViaDoH() async throws {
        let httpServer = try LocalHTTPServer(routes: [
            "/doh-check": .html("<html><head><title>DoH OK</title></head><body>Hello via DoH!</body></html>")
        ])
        let baseURL = try await httpServer.start()
        defer { httpServer.stop() }
        let httpPort = try XCTUnwrap(baseURL.port)

        let endpoint = URL(string: "https://mock.doh.test/dns-query")!
        let resolver = DoHResolver(endpointURL: endpoint) { request in
            let body = try XCTUnwrap(request.httpBody)
            let qtypeRaw = (UInt16(body[body.count - 4]) << 8) | UInt16(body[body.count - 3])
            let response = HTTPURLResponse(url: endpoint, statusCode: 200, httpVersion: nil, headerFields: nil)!
            if qtypeRaw == DNSRecordType.a.rawValue {
                return (Self.makeDNSResponse(hostname: "vela-doh-loopback.test", qtype: .a, rcode: 0, ipv4: [127, 0, 0, 1], ttl: 60), response)
            } else {
                return (Self.makeDNSResponse(hostname: "vela-doh-loopback.test", qtype: .aaaa, rcode: 0), response)
            }
        }

        let dnsRuntime = SecureDnsRuntime()
        let proxyServer = LocalDoHProxyServer(resolver: resolver, allowSystemFallback: false, runtime: dnsRuntime)
        let proxyPort = try await proxyServer.start()
        XCTAssertGreaterThan(proxyPort, 0)
        defer { proxyServer.stop() }

        let proxyConfig = try XCTUnwrap(
            proxyServer.makeProxyConfiguration(dohEndpointHost: "mock.doh.test", allowFailover: false)
        )
        let dataStore = WKWebsiteDataStore.nonPersistent()
        dataStore.proxyConfigurations = [proxyConfig]

        let webConfig = WKWebViewConfiguration()
        webConfig.websiteDataStore = dataStore
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 480), configuration: webConfig)
        let waiter = DoHWebLoadWaiter()
        webView.navigationDelegate = waiter

        let targetURL = URL(string: "http://vela-doh-loopback.test:\(httpPort)/doh-check")!
        webView.load(URLRequest(url: targetURL))
        try await waiter.wait()

        let bodyText = try await webView.evaluateJavaScript("document.body.innerText") as? String
        XCTAssertEqual(bodyText?.trimmingCharacters(in: .whitespacesAndNewlines), "Hello via DoH!")

        let stats = await resolver.statsSnapshot()
        XCTAssertGreaterThanOrEqual(stats.queryCount, 1)
    }

    // MARK: - Runtime & service composition

    func testAppProxyRuntimeComposesUserProxyAndDoHWithoutDisablingBackgroundDownloads() throws {
        let runtime = AppProxyRuntime()
        let dohEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: 19999)
        let dohConfig = ProxyConfiguration(socksv5Proxy: dohEndpoint)

        runtime.updateDoHConfiguration(dohConfig)
        XCTAssertEqual(runtime.webConfigurations.count, 1)
        XCTAssertEqual(runtime.appServiceConfigurations.count, 1)
        XCTAssertTrue(runtime.userAppServiceConfigurations.isEmpty)
        XCTAssertFalse(runtime.hasActiveAppServiceProxy)

        let userProfile = ProxyProfile(protocolType: .socks5, host: "127.0.0.1", port: 1080)
        let userConfig = try AppProxyBuilder.makeConfiguration(for: userProfile, password: "")
        runtime.update(webConfigurations: [userConfig], appServiceConfigurations: [userConfig])

        XCTAssertEqual(runtime.webConfigurations.count, 2)
        XCTAssertEqual(runtime.appServiceConfigurations.count, 2)
        XCTAssertEqual(runtime.userAppServiceConfigurations.count, 1)
        XCTAssertTrue(runtime.hasActiveAppServiceProxy)
    }

    func testSecureDnsRuntimeTracksAndClearsRecentFailures() {
        let runtime = SecureDnsRuntime()
        XCTAssertFalse(runtime.wasRecentlyDNSFailure(forHost: "broken.test"))
        runtime.recordDNSFailure(host: "BROKEN.TEST")
        XCTAssertTrue(runtime.wasRecentlyDNSFailure(forHost: "broken.test"))
        runtime.clearDNSFailure(host: "broken.test")
        XCTAssertFalse(runtime.wasRecentlyDNSFailure(forHost: "broken.test"))
    }

    @MainActor
    func testSecureDnsServiceSavesCustomProfileAndTogglesMode() throws {
        let suite = "SecureDnsServiceTests-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            return XCTFail("could not create UserDefaults suite")
        }
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = SettingsService(defaults: defaults)
        let service = SecureDnsService(settings: settings, runtime: AppProxyRuntime(), dnsRuntime: SecureDnsRuntime())

        let saved = try service.saveCustomProfile(name: "NextDNS", template: "https://dns.nextdns.io/abc123{?dns}")
        XCTAssertEqual(saved.template, "https://dns.nextdns.io/abc123")
        XCTAssertEqual(service.selectedProfile.id, saved.id)

        XCTAssertEqual(service.toggleQuickMode(), .off)
        XCTAssertEqual(service.mode, .off)
        XCTAssertEqual(service.toggleQuickMode(), .automatic)

        service.deleteCustomProfile(id: saved.id)
        XCTAssertEqual(service.selectedProfile.id, SecureDnsProfile.builtInProfiles[0].id)
        service.setMode(.off)
    }

    @MainActor
    func testSecureDnsDefaultsOffAndYieldsToSystemVPNInAutomaticMode() {
        XCTAssertEqual(SecureDnsSettings.default.mode, .off)

        let suite = "SecureDnsVPNTests-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            return XCTFail("could not create UserDefaults suite")
        }
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = SettingsService(defaults: defaults)
        let runtime = AppProxyRuntime()
        let service = SecureDnsService(
            settings: settings,
            runtime: runtime,
            dnsRuntime: SecureDnsRuntime(),
            isSystemVPNActive: { true }
        )

        service.setMode(.automatic)
        XCTAssertTrue(service.isPausedForSystemVPN)
        XCTAssertFalse(service.isProxyRunning)
        XCTAssertTrue(runtime.webConfigurations.isEmpty)
        XCTAssertNil(runtime.dohPolicy)
    }

    // MARK: - Expanded menu & deep-link presentation

    @MainActor
    func testExpandedMenuActionsFitFourCharsAndRouteSettingsDestinations() {
        let newActions: [VelaMenuAction] = [
            .darkMode, .adBlock, .secureDns, .appProxy, .userScripts,
            .pinchZoom, .webrtcGuard, .httpsFirst, .searchEngine,
            .userAgent, .appearance, .clearData, .sitePermissions, .cloudSync
        ]
        for action in newActions {
            XCTAssertLessThanOrEqual(action.title.count, 4, "title too long: \(action.title)")
            XCTAssertTrue(MenuLayout.defaultOrder.contains(action.rawValue))
        }

        let shell = ShellState()
        shell.present(.menu)
        shell.queueMenu(.settingsDestination(.secureDns))
        XCTAssertFalse(shell.isPresented(kind: .settings))

        shell.dismiss(.menu)
        shell.performPendingMenuPresentation()
        XCTAssertTrue(shell.isPresented(kind: .settings))
        XCTAssertEqual(shell.settingsDestination, .secureDns)
    }

    // MARK: - Helpers

    private final class QueryCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var value: Int { lock.lock(); defer { lock.unlock() }; return count }
        func increment() { lock.lock(); count += 1; lock.unlock() }
    }

    private static func makeDNSResponse(
        hostname: String,
        qtype: DNSRecordType,
        rcode: UInt8,
        ipv4: [UInt8]? = nil,
        ipv6: [UInt8]? = nil,
        ttl: UInt32 = 60
    ) -> Data {
        var data = Data()
        let hasAnswer = (ipv4 != nil || ipv6 != nil) && rcode == 0
        let flags: UInt16 = 0x8180 | UInt16(rcode & 0x0F) // QR=1, RD=1, RA=1
        data.append(contentsOf: [
            0x00, 0x00,
            UInt8((flags >> 8) & 0xFF), UInt8(flags & 0xFF),
            0x00, 0x01, // QDCOUNT = 1
            0x00, hasAnswer ? 0x01 : 0x00, // ANCOUNT
            0x00, 0x00,
            0x00, 0x00
        ])

        for label in hostname.split(separator: ".") {
            let bytes = Array(label.utf8)
            data.append(UInt8(bytes.count))
            data.append(contentsOf: bytes)
        }
        data.append(0x00)
        data.append(contentsOf: [UInt8((qtype.rawValue >> 8) & 0xFF), UInt8(qtype.rawValue & 0xFF), 0x00, 0x01])

        if hasAnswer {
            // Compressed name pointer to offset 12 (0xC00C)
            data.append(contentsOf: [0xC0, 0x0C])
            if let ipv4 {
                data.append(contentsOf: [0x00, 0x01, 0x00, 0x01])
                data.append(contentsOf: [
                    UInt8((ttl >> 24) & 0xFF), UInt8((ttl >> 16) & 0xFF),
                    UInt8((ttl >> 8) & 0xFF), UInt8(ttl & 0xFF)
                ])
                data.append(contentsOf: [0x00, 0x04])
                data.append(contentsOf: ipv4)
            } else if let ipv6 {
                data.append(contentsOf: [0x00, 0x1C, 0x00, 0x01])
                data.append(contentsOf: [
                    UInt8((ttl >> 24) & 0xFF), UInt8((ttl >> 16) & 0xFF),
                    UInt8((ttl >> 8) & 0xFF), UInt8(ttl & 0xFF)
                ])
                data.append(contentsOf: [0x00, 0x10])
                data.append(contentsOf: ipv6)
            }
        }
        return data
    }
}

@MainActor
private final class DoHWebLoadWaiter: NSObject, WKNavigationDelegate {
    private var continuation: CheckedContinuation<Void, Error>?
    private var completed = false

    func wait() async throws {
        if completed { return }
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            self.completed = true
            self.continuation?.resume()
            self.continuation = nil
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in
            self.completed = true
            self.continuation?.resume(throwing: error)
            self.continuation = nil
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in
            self.completed = true
            self.continuation?.resume(throwing: error)
            self.continuation = nil
        }
    }
}
