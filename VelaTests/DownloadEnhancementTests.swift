//
//  DownloadEnhancementTests.swift
//  VelaTests
//
//  Unit tests for Phase 2 download enhancements: RFC 6265 cookie scoping,
//  Content-Range / response probing, strong ETag / If-Range validators,
//  manifest backward compatibility, and transfer speed/ETA tracking.
//

import XCTest
import Foundation
@testable import Vela

final class DownloadEnhancementTests: XCTestCase {
    private func makeCookie(
        name: String,
        value: String = "v",
        domain: String,
        path: String = "/",
        secure: Bool = false,
        expires: Date? = nil
    ) -> HTTPCookie {
        var props: [HTTPCookiePropertyKey: Any] = [
            .name: name,
            .value: value,
            .domain: domain,
            .path: path
        ]
        if secure { props[.secure] = "TRUE" }
        if let expires { props[.expires] = expires }
        return HTTPCookie(properties: props)!
    }

    func testMatchingCookiesFiltersDomainPathSecureAndExpiryStrictly() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let targetHTTPS = URL(string: "https://dl.example.com/files/archive.zip")!
        let targetHTTP = URL(string: "http://dl.example.com/files/archive.zip")!

        let cookies: [HTTPCookie] = [
            makeCookie(name: "host_ok", domain: "dl.example.com", path: "/files"),
            makeCookie(name: "sub_ok", domain: ".example.com", path: "/"),
            makeCookie(name: "other_domain", domain: "evil.com", path: "/"),
            makeCookie(name: "sibling_sub", domain: "api.example.com", path: "/"),
            makeCookie(name: "bad_path_prefix", domain: "dl.example.com", path: "/file"),
            makeCookie(name: "secure_only", domain: ".example.com", path: "/", secure: true),
            makeCookie(name: "expired", domain: "dl.example.com", path: "/", expires: now.addingTimeInterval(-60)),
            makeCookie(name: "future", domain: "dl.example.com", path: "/", expires: now.addingTimeInterval(3600))
        ]

        let httpsNames = Set(DownloadRequestPolicy.matchingCookies(cookies, for: targetHTTPS, now: now).map(\.name))
        XCTAssertEqual(httpsNames, ["host_ok", "sub_ok", "secure_only", "future"])

        let httpNames = Set(DownloadRequestPolicy.matchingCookies(cookies, for: targetHTTP, now: now).map(\.name))
        XCTAssertEqual(httpNames, ["host_ok", "sub_ok", "future"])
    }

    func testParseContentRangeTotalHandlesValidAndWildcardHeaders() {
        XCTAssertEqual(DownloadRequestPolicy.parseContentRangeTotal("bytes 0-0/10485760"), 10_485_760)
        XCTAssertEqual(DownloadRequestPolicy.parseContentRangeTotal("BYTES 0-1023/2048"), 2048)
        XCTAssertNil(DownloadRequestPolicy.parseContentRangeTotal("bytes 0-0/*"))
        XCTAssertNil(DownloadRequestPolicy.parseContentRangeTotal("items 0-0/100"))
        XCTAssertNil(DownloadRequestPolicy.parseContentRangeTotal(nil))
    }

    func testProbeResultExtractsRangesAndValidatorsFrom200And206Responses() {
        let url = URL(string: "https://cdn.example.com/big.dmg")!

        let head200 = HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: [
                "Accept-Ranges": "bytes",
                "Content-Length": "5242880",
                "ETag": "\"abc123\"",
                "Last-Modified": "Wed, 21 Oct 2025 07:28:00 GMT"
            ]
        )!
        let probe200 = DownloadRequestPolicy.probeResult(from: head200)
        XCTAssertTrue(probe200.supportsRanges)
        XCTAssertEqual(probe200.totalBytes, 5_242_880)
        XCTAssertEqual(probe200.ifRangeValidator, "\"abc123\"")

        let partial206 = HTTPURLResponse(
            url: url,
            statusCode: 206,
            httpVersion: "HTTP/1.1",
            headerFields: [
                "Content-Range": "bytes 0-0/8388608",
                "Content-Length": "1",
                "ETag": "W/\"weak-tag\"",
                "Last-Modified": "Wed, 21 Oct 2025 07:28:00 GMT"
            ]
        )!
        let probe206 = DownloadRequestPolicy.probeResult(from: partial206)
        XCTAssertTrue(probe206.supportsRanges)
        XCTAssertEqual(probe206.totalBytes, 8_388_608)
        // Weak ETags are forbidden in If-Range, so Last-Modified wins.
        XCTAssertEqual(probe206.ifRangeValidator, "Wed, 21 Oct 2025 07:28:00 GMT")

        let small200 = HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Accept-Ranges": "bytes", "Content-Length": "1024"]
        )!
        XCTAssertFalse(DownloadRequestPolicy.probeResult(from: small200).supportsRanges)
    }

    func testManifestDecodingRemainsBackwardCompatibleWithoutValidators() throws {
        let legacyJSON = """
        {
          "guid": "g1",
          "url": "https://cdn.example.com/a.bin",
          "mimeType": "application/octet-stream",
          "suggestedFileName": "a.bin",
          "destinationPath": "/tmp/a.bin",
          "totalBytes": 2097152,
          "segments": [{"start": 0, "end": 2097151, "completed": false}],
          "singleStream": false
        }
        """
        let decoded = try JSONDecoder().decode(SegmentedDownloadManifest.self, from: Data(legacyJSON.utf8))
        XCTAssertNil(decoded.etag)
        XCTAssertNil(decoded.lastModified)
        XCTAssertNil(decoded.ifRangeValidator)

        var updated = decoded
        updated.etag = "\"v2\""
        let roundTrip = try JSONDecoder().decode(SegmentedDownloadManifest.self, from: try JSONEncoder().encode(updated))
        XCTAssertEqual(roundTrip.ifRangeValidator, "\"v2\"")
    }

    func testDownloadSpeedTrackerComputesRateAndETA() {
        var tracker = DownloadSpeedTracker(windowSeconds: 4)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertNil(tracker.record(receivedBytes: 0, totalBytes: 10_000_000, at: t0))

        let metrics = tracker.record(receivedBytes: 2_000_000, totalBytes: 10_000_000, at: t0.addingTimeInterval(2))
        XCTAssertNotNil(metrics)
        XCTAssertEqual(metrics?.bytesPerSecond, 1_000_000)
        XCTAssertEqual(metrics?.estimatedSecondsRemaining ?? 0, 8.0, accuracy: 0.1)
        XCTAssertEqual(metrics?.formattedETA, "约 8 秒")
        XCTAssertFalse(metrics?.formattedSpeed.isEmpty ?? true)
    }

    func testDownloadFileKindDetectionAndBrowserTabEligibility() {
        XCTAssertEqual(DownloadFileKind.detect(fileName: "report.pdf", mimeType: "application/pdf"), .pdf)
        XCTAssertTrue(DownloadFileKind.pdf.canOpenInBrowserTab)

        XCTAssertEqual(DownloadFileKind.detect(fileName: "photo.HEIC", mimeType: ""), .image)
        XCTAssertTrue(DownloadFileKind.image.canOpenInBrowserTab)

        XCTAssertEqual(DownloadFileKind.detect(fileName: "clip.mp4", mimeType: "video/mp4"), .video)
        XCTAssertFalse(DownloadFileKind.video.canOpenInBrowserTab)

        XCTAssertEqual(DownloadFileKind.detect(fileName: "bundle.zip", mimeType: "application/zip"), .archive)
        XCTAssertEqual(DownloadFileKind.detect(fileName: "Vela.ipa", mimeType: "application/octet-stream"), .package)
        XCTAssertEqual(DownloadFileKind.detect(fileName: "index.html", mimeType: "text/html"), .web)
        XCTAssertTrue(DownloadFileKind.web.canOpenInBrowserTab)
        XCTAssertEqual(DownloadFileKind.detect(fileName: "notes.md", mimeType: "text/plain"), .code)
        XCTAssertTrue(DownloadFileKind.code.canOpenInBrowserTab)
    }

    func testDownloadTaskMetadataHelpers() {
        let task = DownloadTask(
            requestUrl: "https://cdn.example.com/releases/Vela-4.3.pdf",
            suggestedFileName: "Vela-4.3.pdf",
            mimeType: "application/pdf",
            status: .running,
            receivedBytes: 250,
            totalBytes: 1000
        )
        XCTAssertEqual(task.fileExtension, "pdf")
        XCTAssertEqual(task.fileKind, .pdf)
        XCTAssertEqual(task.sourceHost, "cdn.example.com")
        XCTAssertEqual(task.progressPercentText, "25%")
    }
}
