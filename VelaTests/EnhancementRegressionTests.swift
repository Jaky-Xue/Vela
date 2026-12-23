//
//  EnhancementRegressionTests.swift
//  VelaTests
//
//  Regression tests for:
//  - Persistent home favorite icon caching & invalidation
//  - Optional userscripts in private mode with read-through / write-isolated GM storage
//  - Deferred-cleanup tab closing for smooth overview animations
//

import UIKit
import XCTest
@testable import Vela

@MainActor
final class EnhancementRegressionTests: XCTestCase {
    // MARK: - Home Favorite Icon Persistence

    func testHomeFavoriteIconStorePersistsAcrossInstancesAndInvalidates() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("vela-icon-store-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = HomeFavoriteIconStore(directory: dir)
        let image = try XCTUnwrap(solidIcon(side: 64))

        XCTAssertNil(store.cachedIcon(forKey: "fav-1"))

        store.save(image, hasOpaqueCanvas: true, forKey: "fav-1")
        store.flush()

        // Same instance hits memory immediately.
        let fromMemory = store.cachedIcon(forKey: "fav-1")
        XCTAssertNotNil(fromMemory)
        XCTAssertEqual(fromMemory?.hasOpaqueCanvas, true)

        // Fresh instance simulates a cold app launch reading from Application Support.
        let coldStore = HomeFavoriteIconStore(directory: dir)
        let fromDisk = coldStore.cachedIcon(forKey: "fav-1")
        XCTAssertNotNil(fromDisk)
        XCTAssertEqual(fromDisk?.hasOpaqueCanvas, true)

        // Removing invalidates immediately in memory and deletes on disk.
        coldStore.remove(forKey: "fav-1")
        XCTAssertNil(coldStore.cachedIcon(forKey: "fav-1"))
        coldStore.flush()

        let afterDeleteStore = HomeFavoriteIconStore(directory: dir)
        XCTAssertNil(afterDeleteStore.cachedIcon(forKey: "fav-1"))
    }

    // MARK: - Incognito Userscripts & GM Write Isolation

    func testPrivateUserscriptsDefaultOffAndAllowOptIn() {
        let prefs = BrowserPreferences.default
        XCTAssertFalse(prefs.allowsUserScriptsInPrivateMode)
        XCTAssertTrue(prefs.allowsUserScripts(for: .regular))
        XCTAssertFalse(prefs.allowsUserScripts(for: .private))

        var optedIn = prefs
        optedIn.allowUserScriptsInPrivateMode = true
        XCTAssertTrue(optedIn.allowsUserScripts(for: .private))

        optedIn.userScriptsEnabled = false
        XCTAssertFalse(optedIn.allowsUserScripts(for: .regular))
        XCTAssertFalse(optedIn.allowsUserScripts(for: .private))
    }

    func testUserScriptMatcherRespectsPrivateModeOptIn() {
        let script = InstalledUserScriptState(
            name: "Private Script",
            source: "console.log('hi');",
            matches: ["https://example.com/*"],
            grants: [.none],
            runAt: .documentEnd
        )
        let url = URL(string: "https://example.com/page")!

        let blocked = UserScriptMatcher.eligibility(
            scripts: [script],
            url: url,
            privacyMode: .private,
            userScriptsEnabled: true
        )
        XCTAssertFalse(blocked.executionAllowed)
        XCTAssertEqual(blocked.blockReason, .privateMode)

        let allowed = UserScriptMatcher.eligibility(
            scripts: [script],
            url: url,
            privacyMode: .private,
            userScriptsEnabled: true,
            allowInPrivateMode: true
        )
        XCTAssertTrue(allowed.executionAllowed)
        XCTAssertEqual(allowed.blockReason, .none)
        XCTAssertEqual(allowed.matchingScripts.map(\.id), [script.id])
    }

    func testPrivateGMStorageReadsThroughRegularAndIsolatesWrites() throws {
        let harness = try BrowserHarness()
        let script = InstalledUserScriptState(
            name: "Config Script",
            source: "console.log('cfg');",
            matches: ["*://*/*"],
            grants: [.gmGetValue, .gmSetValue, .gmDeleteValue],
            runAt: .documentEnd
        )
        try harness.coordinator.userScripts.upsert(script)
        _ = try harness.coordinator.userScripts.setValue("\"dark\"", key: "theme", scriptId: script.id)
        _ = try harness.coordinator.userScripts.setValue("\"keep\"", key: "regularOnly", scriptId: script.id)

        // Private mode reads existing regular values.
        let initialPrivate = try harness.coordinator.effectiveUserScriptStorageSnapshot(
            scriptId: script.id,
            privacyMode: .private
        )
        XCTAssertEqual(initialPrivate.values["theme"], "\"dark\"")
        XCTAssertEqual(initialPrivate.values["regularOnly"], "\"keep\"")

        // Writes and deletes in private mode stay isolated in memory.
        harness.coordinator.setPrivateUserScriptValue("\"light\"", key: "theme", scriptId: script.id)
        harness.coordinator.setPrivateUserScriptValue("\"secret\"", key: "privateKey", scriptId: script.id)
        harness.coordinator.removePrivateUserScriptValue(key: "regularOnly", scriptId: script.id)

        let updatedPrivate = try harness.coordinator.effectiveUserScriptStorageSnapshot(
            scriptId: script.id,
            privacyMode: .private
        )
        XCTAssertEqual(updatedPrivate.values["theme"], "\"light\"")
        XCTAssertEqual(updatedPrivate.values["privateKey"], "\"secret\"")
        XCTAssertNil(updatedPrivate.values["regularOnly"])

        // Regular persistent store is completely untouched.
        let regularSnapshot = try harness.coordinator.effectiveUserScriptStorageSnapshot(
            scriptId: script.id,
            privacyMode: .regular
        )
        XCTAssertEqual(regularSnapshot.values["theme"], "\"dark\"")
        XCTAssertEqual(regularSnapshot.values["regularOnly"], "\"keep\"")
        XCTAssertNil(regularSnapshot.values["privateKey"])

        // Ending the private session discards all private overrides.
        harness.coordinator.clearPrivateUserScriptStorage()
        let afterEndPrivate = try harness.coordinator.effectiveUserScriptStorageSnapshot(
            scriptId: script.id,
            privacyMode: .private
        )
        XCTAssertEqual(afterEndPrivate.values["theme"], "\"dark\"")
        XCTAssertEqual(afterEndPrivate.values["regularOnly"], "\"keep\"")
        XCTAssertNil(afterEndPrivate.values["privateKey"])
    }

    // MARK: - Deferred Tab Close Cleanup

    func testDeferredTabCloseRemovesTabImmediatelyAndSelectsAdjacent() throws {
        let harness = try BrowserHarness()
        // New tabs insert at the front of the unpinned strip, so the order is [third, second, first].
        let first = harness.tabManager.openTab(url: URL(string: "https://one.example")!, privacyMode: .regular, openSource: .user)
        let second = harness.tabManager.openTab(url: URL(string: "https://two.example")!, privacyMode: .regular, openSource: .user)
        let third = harness.tabManager.openTab(url: URL(string: "https://three.example")!, privacyMode: .regular, openSource: .user)
        harness.tabManager.activateTab(id: second.id)

        harness.tabManager.closeTab(id: second.id, preferAdjacent: true, deferCleanup: true)

        XCTAssertFalse(harness.tabManager.tabs.contains(where: { $0.id == second.id }))
        XCTAssertEqual(harness.tabManager.activeTabId, first.id)
        XCTAssertTrue(harness.tabManager.tabs.contains(where: { $0.id == third.id }))
    }

    // MARK: - Helpers

    private func solidIcon(side: Int) -> UIImage? {
        let size = CGSize(width: side, height: side)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
    }
}
