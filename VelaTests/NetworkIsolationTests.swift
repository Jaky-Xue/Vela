//
//  NetworkIsolationTests.swift
//  VelaTests
//
//  Verifies external proxy/VPN detection and strict 3-layer isolation between
//  external proxies (Clash/VPN), in-app proxy, and Secure DNS (DoH).
//

import XCTest
@testable import Vela

final class NetworkIsolationTests: XCTestCase {
    func testExternalProxyDetectorRecognizesSystemProxyAndTunnelInterfaces() {
        // Plain Wi-Fi / cellular with no proxy is inactive.
        XCTAssertFalse(
            ExternalProxyDetector.isExternalProxyOrVPNActive(
                systemProxySettings: ["HTTPEnable": 0, "__SCOPED__": ["en0": [:]]],
                activeIPv4Interfaces: ["en0", "pdp_ip0"]
            )
        )

        // System HTTP proxy (e.g. Clash / Surge HTTP proxy mode).
        XCTAssertTrue(
            ExternalProxyDetector.isExternalProxyOrVPNActive(
                systemProxySettings: ["HTTPEnable": 1, "HTTPProxy": "127.0.0.1"],
                activeIPv4Interfaces: ["en0"]
            )
        )

        // Scoped VPN interface in CFNetwork proxy settings.
        XCTAssertTrue(
            ExternalProxyDetector.isExternalProxyOrVPNActive(
                systemProxySettings: ["__SCOPED__": ["en0": [:], "utun4": [:]]],
                activeIPv4Interfaces: ["en0"]
            )
        )

        // Pure PacketTunnel IPv4 interface (e.g. Clash Fake-IP / Mihomo / WireGuard).
        XCTAssertTrue(
            ExternalProxyDetector.isExternalProxyOrVPNActive(
                systemProxySettings: [:],
                activeIPv4Interfaces: ["en0", "utun3"]
            )
        )
    }

    @MainActor
    func testSecureDnsYieldsToExternalProxyInBothAutomaticAndSecureModes() {
        let suite = "NetworkIsolation-DoH-VPN-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            return XCTFail("could not create UserDefaults suite")
        }
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = SettingsService(defaults: defaults)
        let runtime = AppProxyRuntime()
        let dns = SecureDnsService(
            settings: settings,
            runtime: runtime,
            dnsRuntime: SecureDnsRuntime(),
            isSystemVPNActive: { true }
        )

        dns.setMode(.automatic)
        XCTAssertTrue(dns.isPausedForSystemVPN)
        XCTAssertFalse(dns.isProxyRunning)
        XCTAssertTrue(runtime.webConfigurations.isEmpty)

        // Strict DoH mode must ALSO yield to external proxy/VPN so it never
        // breaks Clash Fake-IP or slows overseas websites.
        dns.setMode(.secure)
        XCTAssertTrue(dns.isPausedForSystemVPN)
        XCTAssertFalse(dns.isProxyRunning)
        XCTAssertTrue(runtime.webConfigurations.isEmpty)
        XCTAssertNil(runtime.dohPolicy)
    }

    @MainActor
    func testSecureDnsYieldsWhenInAppProxyIsEnabled() {
        let suite = "NetworkIsolation-DoH-AppProxy-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            return XCTFail("could not create UserDefaults suite")
        }
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = SettingsService(defaults: defaults)
        let profile = ProxyProfile(name: "Test", protocolType: .socks5, host: "192.168.1.2", port: 7890)
        settings.updateProxySettings { proxy in
            proxy.profiles = [profile]
            proxy.activeProfileId = profile.id
            proxy.enabled = true
        }

        let runtime = AppProxyRuntime()
        let dns = SecureDnsService(
            settings: settings,
            runtime: runtime,
            dnsRuntime: SecureDnsRuntime(),
            isSystemVPNActive: { false }
        )

        dns.setMode(.secure)
        XCTAssertTrue(dns.isPausedForAppProxy)
        XCTAssertFalse(dns.isPausedForSystemVPN)
        XCTAssertFalse(dns.isProxyRunning)
        XCTAssertNil(runtime.dohPolicy)
    }

    @MainActor
    func testAppProxyYieldsToExternalProxyByDefaultAndRespectsOverride() {
        let suite = "NetworkIsolation-AppProxy-VPN-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            return XCTFail("could not create UserDefaults suite")
        }
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = SettingsService(defaults: defaults)
        let profile = ProxyProfile(name: "Test", protocolType: .socks5, host: "192.168.1.2", port: 7890)
        settings.updateProxySettings { proxy in
            proxy.profiles = [profile]
            proxy.activeProfileId = profile.id
            proxy.enabled = true
            proxy.overrideExternalProxy = false
        }

        let runtime = AppProxyRuntime()
        let proxyService = AppProxyService(
            settings: settings,
            keychainService: "org.vela.tests.proxy.\(UUID().uuidString)",
            runtime: runtime,
            isExternalProxyActive: { true }
        )

        proxyService.applyCurrentProxy()
        XCTAssertTrue(proxyService.isPausedForExternalProxy)
        XCTAssertTrue(runtime.webConfigurations.isEmpty)

        // Enabling manual override restores the in-app proxy cleanly.
        proxyService.setOverrideExternalProxy(true)
        XCTAssertFalse(proxyService.isPausedForExternalProxy)
        XCTAssertFalse(runtime.webConfigurations.isEmpty)
        XCTAssertTrue(proxyService.isUsingDirectNativeProxy)
    }
}
