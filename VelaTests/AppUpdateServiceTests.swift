//
//  AppUpdateServiceTests.swift
//  VelaTests
//
//  Verifies semantic/build version comparison, GitHub release payload parsing,
//  IPA asset resolution, and update-check state transitions without network.
//

import XCTest
@testable import Vela

@MainActor
final class AppUpdateServiceTests: XCTestCase {

    func testInstalledVersionCombinesShortMarketingAndBuildNumber() {
        XCTAssertEqual(AppVersionComparator.installedVersion(marketing: "4.2", build: "111"), "4.2.111")
        XCTAssertEqual(AppVersionComparator.installedVersion(marketing: "4.2.111", build: "111"), "4.2.111")
        XCTAssertEqual(AppVersionComparator.installedVersion(marketing: "v4.3", build: "120"), "4.3.120")
    }

    func testVersionComparisonHandlesTagsAndSegmentLengths() {
        XCTAssertTrue(AppVersionComparator.isNewer("v4.2.112", than: "4.2.111"))
        XCTAssertTrue(AppVersionComparator.isNewer("4.3.0", than: "4.2.111"))
        XCTAssertTrue(AppVersionComparator.isNewer("4.2.10", than: "4.2.9"))
        XCTAssertFalse(AppVersionComparator.isNewer("v4.2.111", than: "4.2.111"))
        XCTAssertFalse(AppVersionComparator.isNewer("v4.0.108", than: "4.2.111"))
    }

    func testParseGitHubReleaseExtractsIPAAssetAndMetadata() throws {
        let json = """
        {
          "tag_name": "v4.3.120",
          "name": "Vela 4.3.120",
          "body": "新增视觉卡片设置与版本检测更新功能。",
          "html_url": "https://github.com/Jaky-Xue/Vela/releases/tag/v4.3.120",
          "published_at": "2026-12-08T10:00:00Z",
          "assets": [
            {
              "name": "Vela-unsigned.ipa",
              "browser_download_url": "https://github.com/Jaky-Xue/Vela/releases/download/v4.3.120/Vela-unsigned.ipa",
              "size": 12582912
            }
          ]
        }
        """
        let release = try XCTUnwrap(AppUpdateService.parseGitHubRelease(data: Data(json.utf8)))
        XCTAssertEqual(release.version, "4.3.120")
        XCTAssertEqual(release.tagName, "v4.3.120")
        XCTAssertEqual(release.ipaAssetName, "Vela-unsigned.ipa")
        XCTAssertEqual(
            release.primaryDownloadURL.absoluteString,
            "https://github.com/Jaky-Xue/Vela/releases/download/v4.3.120/Vela-unsigned.ipa"
        )
        XCTAssertNotNil(release.publishedAt)
        XCTAssertNotNil(release.formattedAssetSize)
    }

    func testUpdateServiceReportsUpdateAvailableAndUpToDate() async {
        let newerJSON = Data("""
        {
          "tag_name": "v4.3.0",
          "name": "Vela 4.3.0",
          "body": "新版发布",
          "html_url": "https://github.com/Jaky-Xue/Vela/releases/tag/v4.3.0",
          "assets": []
        }
        """.utf8)
        let okResponse = HTTPURLResponse(
            url: AppUpdateService.latestReleaseAPIURL,
            statusCode: 200,
            httpVersion: nil,
            headerFields: nil
        )!

        let serviceWithUpdate = AppUpdateService(currentVersion: "4.2.111") { _ in
            (newerJSON, okResponse)
        }
        await serviceWithUpdate.checkForUpdates()
        if case let .updateAvailable(info) = serviceWithUpdate.state {
            XCTAssertEqual(info.version, "4.3.0")
        } else {
            XCTFail("Expected .updateAvailable, got \(serviceWithUpdate.state)")
        }

        let serviceUpToDate = AppUpdateService(currentVersion: "4.3.0") { _ in
            (newerJSON, okResponse)
        }
        await serviceUpToDate.checkForUpdates()
        if case .upToDate = serviceUpToDate.state {
            // Expected
        } else {
            XCTFail("Expected .upToDate, got \(serviceUpToDate.state)")
        }

        let rateLimitResponse = HTTPURLResponse(
            url: AppUpdateService.latestReleaseAPIURL,
            statusCode: 403,
            httpVersion: nil,
            headerFields: nil
        )!
        let serviceRateLimited = AppUpdateService(currentVersion: "4.2.111") { _ in
            (Data(), rateLimitResponse)
        }
        await serviceRateLimited.checkForUpdates()
        if case let .failed(msg) = serviceRateLimited.state {
            XCTAssertFalse(msg.isEmpty)
        } else {
            XCTFail("Expected .failed on 403, got \(serviceRateLimited.state)")
        }
    }
}
