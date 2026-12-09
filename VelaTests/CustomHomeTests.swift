//
//  CustomHomeTests.swift
//  VelaTests
//
//  Unit tests for Phase 3 custom HTML homepage settings, URL validation,
//  sandboxed asset resolution, path traversal prevention, and storage limits.
//

import XCTest
import Foundation
@testable import Vela

final class CustomHomeTests: XCTestCase {
    private var tempDir: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CustomHomeTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        super.tearDown()
    }

    func testCustomHomeActiveStateRespectsModeAndPrivateSetting() {
        let native = CustomHomeSettings(mode: .native)
        XCTAssertFalse(native.isCustomActive(isPrivate: false))
        XCTAssertFalse(native.isCustomActive(isPrivate: true))

        let htmlRegularOnly = CustomHomeSettings(mode: .customHTML, applyToPrivateTabs: false)
        XCTAssertTrue(htmlRegularOnly.isCustomActive(isPrivate: false))
        XCTAssertFalse(htmlRegularOnly.isCustomActive(isPrivate: true))

        let htmlWithPrivate = CustomHomeSettings(mode: .customHTML, applyToPrivateTabs: true)
        XCTAssertTrue(htmlWithPrivate.isCustomActive(isPrivate: false))
        XCTAssertTrue(htmlWithPrivate.isCustomActive(isPrivate: true))

        let invalidURLMode = CustomHomeSettings(mode: .customURL, customURL: "javascript:alert(1)")
        XCTAssertFalse(invalidURLMode.isCustomActive(isPrivate: false))

        let validURLMode = CustomHomeSettings(mode: .customURL, customURL: "start.example.com")
        XCTAssertEqual(validURLMode.normalizedCustomURL?.absoluteString, "https://start.example.com")
        XCTAssertTrue(validURLMode.isCustomActive(isPrivate: false))
    }

    func testCustomHomeStoreSavesLoadsResetsAndRejectsOversizedOrEmptyHTML() throws {
        let store = CustomHomeStore(directory: tempDir)
        XCTAssertFalse(store.hasSavedHTML)
        XCTAssertEqual(store.effectiveHTML(), CustomHomeStore.defaultTemplateHTML)

        XCTAssertThrowsError(try store.saveHTML("   \n  ")) { error in
            XCTAssertEqual(error as? CustomHomeStoreError, .emptyDocument)
        }

        let tooBig = String(repeating: "a", count: CustomHomeStore.maxHTMLBytes + 1)
        XCTAssertThrowsError(try store.saveHTML(tooBig)) { error in
            XCTAssertEqual(error as? CustomHomeStoreError, .tooLarge(limitBytes: CustomHomeStore.maxHTMLBytes))
        }

        let custom = "<!doctype html><html><body><h1>My Home</h1></body></html>"
        try store.saveHTML(custom)
        XCTAssertTrue(store.hasSavedHTML)
        XCTAssertEqual(store.loadHTML(), custom)
        XCTAssertEqual(store.effectiveHTML(), custom)

        try store.resetToTemplate()
        XCTAssertEqual(store.loadHTML(), CustomHomeStore.defaultTemplateHTML)

        store.clearSavedHTML()
        XCTAssertFalse(store.hasSavedHTML)
    }

    func testResolveAssetURLBlocksTraversalAndForeignSchemes() {
        let store = CustomHomeStore(directory: tempDir)

        XCTAssertEqual(
            store.resolveAssetURL(for: URL(string: "vela-home://local/")!),
            store.indexFileURL
        )
        XCTAssertEqual(
            store.resolveAssetURL(for: URL(string: "vela-home://local/index.html")!),
            store.indexFileURL
        )
        XCTAssertEqual(
            store.resolveAssetURL(for: URL(string: "vela-home://local/assets/app.js")!),
            tempDir.appendingPathComponent("assets/app.js").standardizedFileURL
        )

        XCTAssertNil(store.resolveAssetURL(for: URL(string: "vela-home://local/../secret.txt")!))
        XCTAssertNil(store.resolveAssetURL(for: URL(string: "vela-home://local/a/../../etc/passwd")!))
        XCTAssertNil(store.resolveAssetURL(for: URL(string: "vela-home://other/index.html")!))
        XCTAssertNil(store.resolveAssetURL(for: URL(string: "https://local/index.html")!))
    }

    func testMimeTypesCoverCommonWebAssets() {
        XCTAssertEqual(CustomHomeStore.mimeType(for: "html"), "text/html; charset=utf-8")
        XCTAssertEqual(CustomHomeStore.mimeType(for: "CSS"), "text/css; charset=utf-8")
        XCTAssertEqual(CustomHomeStore.mimeType(for: "js"), "application/javascript; charset=utf-8")
        XCTAssertEqual(CustomHomeStore.mimeType(for: "svg"), "image/svg+xml")
        XCTAssertEqual(CustomHomeStore.mimeType(for: "unknown"), "application/octet-stream")
    }

    @MainActor
    func testCustomHomeSettingsPersistAcrossSettingsServiceReload() {
        let suite = "CustomHomeTests-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            XCTFail("could not create isolated UserDefaults")
            return
        }
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = SettingsService(defaults: defaults)
        settings.updateCustomHome { home in
            home.mode = .customHTML
            home.transparentBackground = false
            home.applyToPrivateTabs = true
            home.contentStamp = 1234.5
        }

        let reloaded = SettingsService(defaults: defaults)
        XCTAssertEqual(reloaded.customHome.mode, .customHTML)
        XCTAssertFalse(reloaded.customHome.transparentBackground)
        XCTAssertTrue(reloaded.customHome.applyToPrivateTabs)
        XCTAssertEqual(reloaded.customHome.contentStamp, 1234.5)
    }
}
