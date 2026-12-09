//
//  SitePermissionTests.swift
//  VelaTests
//
//  The pure rules behind the site-permission screen: how a stored per-site
//  answer is matched, and that an older preferences document still decodes
//  after the notification kind was added.
//

import XCTest
@testable import Vela

final class SitePermissionTests: XCTestCase {
    func testSiteRuleMatchesTheExactHostAndItsSubdomains() {
        let preferences = BrowserPreferences(
            sitePermissionRules: [
                SitePermissionSiteRule(host: "example.com", kind: .camera, rule: .allow)
            ]
        )

        XCTAssertEqual(
            preferences.sitePermissionRule(host: "example.com", kind: .camera),
            .allow
        )
        XCTAssertEqual(
            preferences.sitePermissionRule(host: "news.example.com", kind: .camera),
            .allow
        )
        XCTAssertNil(
            preferences.sitePermissionRule(host: "example.com", kind: .microphone)
        )
        XCTAssertNil(
            preferences.sitePermissionRule(host: "badexample.com", kind: .camera)
        )
    }

    func testTheLongestMatchingHostWins() {
        let preferences = BrowserPreferences(
            sitePermissionRules: [
                SitePermissionSiteRule(host: "example.com", kind: .location, rule: .allow),
                SitePermissionSiteRule(host: "news.example.com", kind: .location, rule: .block)
            ]
        )

        XCTAssertEqual(
            preferences.sitePermissionRule(host: "news.example.com", kind: .location),
            .block
        )
        XCTAssertEqual(
            preferences.sitePermissionRule(host: "blog.example.com", kind: .location),
            .allow
        )
    }

    func testAnOlderPermissionsDocumentReadsNotificationAsAsk() throws {
        let legacy = #"""
        {"camera":"allow","microphone":"ask","location":"block","sensor":"ask","clipboard":"ask"}
        """#.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(SitePermissionDefaultSettings.self, from: legacy)
        XCTAssertEqual(decoded[.camera], .allow)
        XCTAssertEqual(decoded[.location], .block)
        XCTAssertEqual(decoded[.notification], .ask)
    }

    func testLegacyPermissionAuditRecordDecodesWithoutLocationFields() throws {
        let legacyJSON = #"""
        {
          "id": "11111111-1111-1111-1111-111111111111",
          "host": "example.com",
          "kind": "camera",
          "decision": "allowed",
          "scope": "site",
          "createdAt": 0
        }
        """#.data(using: .utf8)!

        let record = try JSONDecoder().decode(SitePermissionRecord.self, from: legacyJSON)
        XCTAssertEqual(record.host, "example.com")
        XCTAssertEqual(record.kind, .camera)
        XCTAssertNil(record.pageURL)
        XCTAssertNil(record.pageTitle)
        XCTAssertEqual(record.resolvedEventType, .request)
        XCTAssertEqual(record.locationDisplay, "example.com")
    }

    @MainActor
    func testPermissionAuditServiceAggregatesCountsByKindHostAndDay() {
        let suite = "SitePermissionTests-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            return XCTFail("could not create isolated UserDefaults")
        }
        defer { defaults.removePersistentDomain(forName: suite) }

        let now = Date()
        let audit = PermissionAuditService(defaults: defaults)
        audit.record(
            host: "meet.example.com",
            kind: .camera,
            decision: .allowed,
            scope: .site,
            pageURL: "https://meet.example.com/room/123",
            pageTitle: "视频会议",
            eventType: .usage,
            createdAt: now
        )
        audit.record(
            host: "meet.example.com",
            kind: .microphone,
            decision: .allowed,
            scope: .site,
            pageURL: "https://meet.example.com/room/123",
            pageTitle: "视频会议",
            eventType: .usage,
            createdAt: now
        )
        audit.record(
            host: "ads.example.org",
            kind: .location,
            decision: .denied,
            scope: .default,
            pageURL: "https://ads.example.org/promo",
            pageTitle: "活动页",
            eventType: .request,
            createdAt: now
        )

        let kindStats = audit.kindStats(in: .today, referenceDate: now)
        XCTAssertEqual(kindStats.first(where: { $0.kind == .camera })?.allowed, 1)
        XCTAssertEqual(kindStats.first(where: { $0.kind == .location })?.denied, 1)

        let hostStats = audit.hostStats(in: .today, limit: 5, referenceDate: now)
        XCTAssertEqual(hostStats.first?.host, "meet.example.com")
        XCTAssertEqual(hostStats.first?.total, 2)

        let dailyStats = audit.dailyStats(days: 7, referenceDate: now)
        XCTAssertEqual(dailyStats.count, 7)
        XCTAssertEqual(dailyStats.last?.total, 3)

        let hostSummary = audit.summary(forHost: "meet.example.com")
        XCTAssertEqual(hostSummary.totalCount, 2)
        XCTAssertEqual(hostSummary.allowedCount, 2)
        XCTAssertEqual(hostSummary.lastRecord?.locationDisplay, "视频会议 · meet.example.com/room/123")
    }
}
