//
//  ExternalNavigationTests.swift
//  VelaTests
//
//  Verifies three-mode external navigation policy (block / ask / allow) across
//  custom schemes and Universal Links, per-site rule overrides, app name
//  resolution, and audit log persistence.
//

import XCTest
@testable import Vela

@MainActor
final class ExternalNavigationTests: XCTestCase {
    func testCustomSchemeAndUniversalLinkRespectAllThreeDefaultPolicies() throws {
        let suite = "ExternalNavTests-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            return XCTFail("could not create isolated UserDefaults")
        }
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = SettingsService(defaults: defaults)
        let db = try SQLiteDatabase(path: ":memory:")
        for stmt in BrowserSchema.creationStatements { try db.execute(stmt) }
        let coordinator = BrowserWebCoordinator(
            overlays: WebPageOverlays(),
            settings: settings,
            contentBlocker: ContentBlocker(settings: settings),
            history: HistoryService(repository: HistoryRepository(database: db), settings: settings),
            downloads: DownloadService(repository: DownloadRepository(database: db), settings: settings),
            userScripts: UserScriptRepository(database: db),
            permissionAudit: PermissionAuditService(defaults: defaults),
            systemPermissions: SystemPermissionService(),
            externalNavigationAudit: ExternalNavigationAuditService(defaults: defaults),
            navigationLog: NavigationLog()
        )

        for policy in ExternalNavigationAppOpenPolicy.allCases {
            settings.setExternalNavigationDefault(policy)
            XCTAssertEqual(coordinator.resolvedExternalPolicy(scheme: "bilibili", host: "m.bilibili.com"), policy)
            XCTAssertEqual(coordinator.resolvedExternalPolicy(scheme: "weixin", host: "example.com"), policy)
            XCTAssertEqual(
                coordinator.resolvedUniversalLinkPolicy(destinationHost: "www.bilibili.com", sourceHost: "google.com"),
                policy
            )
        }
    }

    func testPerSiteExceptionOverridesGlobalPolicy() throws {
        let suite = "ExternalNavRuleTests-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            return XCTFail("could not create isolated UserDefaults")
        }
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = SettingsService(defaults: defaults)
        settings.setExternalNavigationDefault(.block)
        settings.setExternalNavigationRule(host: "bilibili.com", policy: .allow)
        settings.setExternalNavigationRule(host: "zhihu.com", policy: .ask)

        let db = try SQLiteDatabase(path: ":memory:")
        for stmt in BrowserSchema.creationStatements { try db.execute(stmt) }
        let coordinator = BrowserWebCoordinator(
            overlays: WebPageOverlays(),
            settings: settings,
            contentBlocker: ContentBlocker(settings: settings),
            history: HistoryService(repository: HistoryRepository(database: db), settings: settings),
            downloads: DownloadService(repository: DownloadRepository(database: db), settings: settings),
            userScripts: UserScriptRepository(database: db),
            permissionAudit: PermissionAuditService(defaults: defaults),
            systemPermissions: SystemPermissionService(),
            externalNavigationAudit: ExternalNavigationAuditService(defaults: defaults),
            navigationLog: NavigationLog()
        )

        XCTAssertEqual(coordinator.resolvedExternalPolicy(scheme: "bilibili", host: "m.bilibili.com"), .allow)
        XCTAssertEqual(
            coordinator.resolvedUniversalLinkPolicy(destinationHost: "www.bilibili.com", sourceHost: "m.baidu.com"),
            .allow
        )
        XCTAssertEqual(
            coordinator.resolvedUniversalLinkPolicy(destinationHost: "www.zhihu.com", sourceHost: "m.baidu.com"),
            .ask
        )
        XCTAssertEqual(
            coordinator.resolvedUniversalLinkPolicy(destinationHost: "www.douyin.com", sourceHost: "m.baidu.com"),
            .block
        )
    }

    func testExternalAppDirectoryAndAuditPersistence() {
        XCTAssertEqual(ExternalAppDirectory.appName(for: URL(string: "weixin://dl/chat")!), "微信")
        XCTAssertEqual(ExternalAppDirectory.appName(for: URL(string: "https://www.bilibili.com/video/BV1")!), "哔哩哔哩")
        XCTAssertEqual(ExternalAppDirectory.appName(for: URL(string: "tel:10086")!), "电话")

        let suite = "ExternalNavAuditTests-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            return XCTFail("could not create isolated UserDefaults")
        }
        defer { defaults.removePersistentDomain(forName: suite) }

        let audit = ExternalNavigationAuditService(defaults: defaults)
        audit.record(
            sourceHost: "m.bilibili.com",
            sourceURL: "https://m.bilibili.com/video/1",
            targetURL: URL(string: "bilibili://video/1")!,
            isUniversalLink: false,
            outcome: .blocked
        )
        XCTAssertEqual(audit.records.count, 1)
        XCTAssertEqual(audit.records.first?.targetAppName, "哔哩哔哩")
        XCTAssertEqual(audit.records.first?.outcome, .blocked)

        let reloaded = ExternalNavigationAuditService(defaults: defaults)
        XCTAssertEqual(reloaded.records.count, 1)
        reloaded.clear()
        XCTAssertTrue(reloaded.records.isEmpty)
    }
}
