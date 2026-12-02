//
//  PrivacyHardeningTests.swift
//  VelaTests
//
//  HTTPS 优先 and 跟踪保护: which navigations are upgraded, which failures
//  fall back, and that every tracking-protection level compiles into rules
//  WebKit accepts and that only ever match third-party loads.
//

import XCTest
import WebKit
@testable import Vela

final class HTTPSUpgradePolicyTests: XCTestCase {
    private func upgrade(_ raw: String, exempt: Set<String> = []) -> String? {
        HTTPSUpgradePolicy.upgradedURL(for: URL(string: raw)!, exemptHosts: exempt)?.absoluteString
    }

    func testAPublicCleartextAddressIsTriedOverTLS() {
        XCTAssertEqual(upgrade("http://example.com/path?q=1#top"), "https://example.com/path?q=1#top")
        XCTAssertEqual(upgrade("http://example.com:80/"), "https://example.com/")
    }

    func testSecureAndNonWebAddressesAreLeftAlone() {
        XCTAssertNil(upgrade("https://example.com/"))
        XCTAssertNil(upgrade("about:blank"))
        XCTAssertNil(upgrade("file:///tmp/a.html"))
    }

    func testLocalHostsAndLiteralsAreNotUpgraded() {
        XCTAssertNil(upgrade("http://localhost:8080/"))
        XCTAssertNil(upgrade("http://localhost/"))
        XCTAssertNil(upgrade("http://127.0.0.1/"))
        XCTAssertNil(upgrade("http://192.168.1.1/"))
        XCTAssertNil(upgrade("http://[::1]/"))
        XCTAssertNil(upgrade("http://printer.local/"))
        XCTAssertNil(upgrade("http://router/"))
        XCTAssertNil(upgrade("http://site.test/"))
    }

    func testAnExplicitPortOrCredentialsKeepTheAddressAsTyped() {
        XCTAssertNil(upgrade("http://example.com:8080/"))
        XCTAssertNil(upgrade("http://user:pass@example.com/"))
    }

    func testAnExemptedHostIsNotRetried() {
        XCTAssertNil(upgrade("http://example.com/", exempt: ["example.com"]))
        XCTAssertNotNil(upgrade("http://www.example.com/", exempt: ["example.com"]))
    }

    func testOnlyTLSFailuresFallBack() {
        let tls = NSError(domain: NSURLErrorDomain, code: NSURLErrorServerCertificateUntrusted)
        let refused = NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotConnectToHost)
        let dns = NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotFindHost)
        let offline = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
        let policy = NSError(domain: WKError.errorDomain, code: 102)
        XCTAssertTrue(HTTPSUpgradePolicy.shouldFallBack(after: tls))
        XCTAssertTrue(HTTPSUpgradePolicy.shouldFallBack(after: refused))
        XCTAssertFalse(HTTPSUpgradePolicy.shouldFallBack(after: dns))
        XCTAssertFalse(HTTPSUpgradePolicy.shouldFallBack(after: offline))
        XCTAssertFalse(HTTPSUpgradePolicy.shouldFallBack(after: policy))
    }
}

final class TrackingProtectionRulesTests: XCTestCase {
    func testOffBlocksNothing() {
        XCTAssertNil(TrackingProtectionRules.filterList(for: .off))
    }

    func testEveryLevelCompilesCleanlyIntoThirdPartyRules() throws {
        for level in [TrackingProtectionLevel.standard, .strict] {
            let text = try XCTUnwrap(TrackingProtectionRules.filterList(for: level))
            let result = AdBlockRuleCompiler.compile(filterList: text, includeCosmetic: false)
            XCTAssertEqual(result.invalidRuleCount, 0, level.rawValue)
            XCTAssertEqual(result.unsupportedRuleCount, 0, level.rawValue)
            XCTAssertFalse(result.rules.isEmpty, level.rawValue)
            for rule in result.rules {
                XCTAssertEqual(rule.trigger.loadType, ["third-party"], rule.trigger.urlFilter)
                XCTAssertEqual(rule.action.type, "block", rule.trigger.urlFilter)
            }
        }
    }

    func testStrictIsASupersetOfStandard() throws {
        let standard = AdBlockRuleCompiler.compile(
            filterList: try XCTUnwrap(TrackingProtectionRules.filterList(for: .standard)),
            includeCosmetic: false
        )
        let strict = AdBlockRuleCompiler.compile(
            filterList: try XCTUnwrap(TrackingProtectionRules.filterList(for: .strict)),
            includeCosmetic: false
        )
        XCTAssertGreaterThan(strict.rules.count, standard.rules.count)
        let strictFilters = Set(strict.rules.map(\.trigger.urlFilter))
        for rule in standard.rules {
            XCTAssertTrue(strictFilters.contains(rule.trigger.urlFilter), rule.trigger.urlFilter)
        }
    }

    func testDuplicateHostsAreWrittenOnce() {
        let text = TrackingProtectionRules.rules(from: ["a.com", "A.com", "b.com"])
        XCTAssertEqual(text.components(separatedBy: "\n").filter { $0.hasPrefix("||") }.count, 2)
    }

    @MainActor
    func testWebKitAcceptsTheStrictList() async throws {
        let text = try XCTUnwrap(TrackingProtectionRules.filterList(for: .strict))
        let result = AdBlockRuleCompiler.compile(filterList: text, includeCosmetic: false)
        let encoded = try AdBlockRuleCompiler.encode(result.rules)
        let id = "vela.tests.tracking-protection." + UUID().uuidString
        let store = try XCTUnwrap(WKContentRuleListStore.default())
        let list = try await store.compileContentRuleList(forIdentifier: id, encodedContentRuleList: encoded)
        XCTAssertNotNil(list)
        try? await store.removeContentRuleList(forIdentifier: id)
    }
}
