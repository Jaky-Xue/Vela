//
//  AppLanguageTests.swift
//  VelaTests
//
//  Unit tests for instant in-app language switching, `AppleLanguages` sync,
//  RTL/LTR layout direction, and overview adjacent-close / mini-window wake.
//

import SwiftUI
import WebKit
import XCTest
@testable import Vela

@MainActor
private final class MiniWindowStubProvider: BrowserWebViewConfigurationProviding {
    func makeConfiguration(for tab: BrowserTabState) -> WKWebViewConfiguration {
        WKWebViewConfiguration()
    }

    func webIdentity(for tab: BrowserTabState) -> BrowserWebIdentity {
        BrowserWebIdentity(applicationNameForUserAgent: "VelaTests/1.0")
    }

    var navigationDelegate: WKNavigationDelegate? { nil }
    var uiDelegate: WKUIDelegate? { nil }
}

@MainActor
final class AppLanguageTests: XCTestCase {
    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suiteName = "org.vela.browser.tests.language.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }

    override func tearDown() {
        AppLocalization.apply(.system, syncAppleLanguages: false)
        super.tearDown()
    }

    func testBundledLanguagesCoverAllSixteenSupportedLocales() {
        let expected: Set<String> = [
            "zh-Hans", "zh-Hant-TW", "zh-Hant-HK", "en",
            "fr", "es", "pt-BR", "de", "it", "ja", "ko",
            "ar", "hi", "id", "ru", "tr"
        ]
        XCTAssertEqual(Set(AppLanguage.bundledLanguages.map(\.rawValue)), expected)
    }

    func testSettingAppLanguageUpdatesRuntimeLocaleAndAppleLanguages() {
        let (defaults, suiteName) = makeIsolatedDefaults()
        let settings = SettingsService(defaults: defaults)
        XCTAssertEqual(settings.appLanguage, .system)

        settings.setAppLanguage(.ja)
        XCTAssertEqual(settings.appLanguage, .ja)
        XCTAssertEqual(AppLocalization.currentLanguage, .ja)
        XCTAssertEqual(AppLocalization.currentLocale.identifier, "ja")
        XCTAssertEqual(defaults.stringArray(forKey: "AppleLanguages"), ["ja"])

        // Switching to Arabic flips layout direction to right-to-left.
        settings.setAppLanguage(.ar)
        XCTAssertEqual(settings.appLanguage.resolvedLayoutDirection(using: defaults), .rightToLeft)
        XCTAssertEqual(defaults.stringArray(forKey: "AppleLanguages"), ["ar"])

        // Returning to system clears the suite-level AppleLanguages override so
        // UserDefaults falls back to NSGlobalDomain's system languages.
        settings.setAppLanguage(.system)
        XCTAssertEqual(AppLocalization.currentLanguage, .system)
        XCTAssertNil(defaults.persistentDomain(forName: suiteName)?["AppleLanguages"])
    }

    func testRuntimeStringsSwitchImmediatelyWithoutRelaunch() {
        let (defaults, _) = makeIsolatedDefaults()
        let settings = SettingsService(defaults: defaults)

        settings.setAppLanguage(.en)
        XCTAssertEqual(
            String(localized: "应用语言", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
            "App Language"
        )
        XCTAssertEqual(
            Bundle.main.localizedString(forKey: "应用语言", value: nil, table: nil),
            "App Language"
        )
        XCTAssertEqual(
            String(localized: "菜单", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
            "menu"
        )

        settings.setAppLanguage(.ja)
        XCTAssertEqual(
            String(localized: "应用语言", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
            "アプリケーション言語"
        )
        XCTAssertEqual(
            Bundle.main.localizedString(forKey: "菜单", value: nil, table: nil),
            "メニュー"
        )

        settings.setAppLanguage(.zhHans)
        XCTAssertEqual(
            String(localized: "应用语言", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
            "应用语言"
        )
        XCTAssertEqual(
            String(localized: "菜单", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
            "菜单"
        )
    }

    func testCloseTabWithPreferAdjacentSelectsNeighbourInsteadOfOpener() {
        let manager = TabManager(configurationProvider: MiniWindowStubProvider())
        let oldest = manager.openTab(url: URL(string: "https://one.example")!)
        let middle = manager.openTab(url: URL(string: "https://two.example")!, openerTabId: oldest.id)
        let newest = manager.openTab(url: URL(string: "https://three.example")!, openerTabId: oldest.id)

        // Order in `manager.tabs`: [newest, middle, oldest]
        manager.activateTab(id: middle.id)
        manager.closeTab(id: middle.id, preferAdjacent: true)
        // Right-hand neighbour of `middle` is `oldest` (index 1 in remaining [newest, oldest]).
        XCTAssertEqual(manager.activeTabId, oldest.id)

        // Closing the rightmost tab falls back to its left neighbour (`newest`).
        manager.closeTab(id: oldest.id, preferAdjacent: true)
        XCTAssertEqual(manager.activeTabId, newest.id)
    }

    func testWakeWebViewForMiniWindowMaterialisesColdTabWithoutStealingActiveTab() {
        let manager = TabManager(configurationProvider: MiniWindowStubProvider())
        let snapshot = BrowserSessionSnapshot(
            tabs: [
                TabRecord(
                    id: "tab-1",
                    profileId: browserMainProfileId,
                    title: "One",
                    url: "https://one.example",
                    isHome: false,
                    lastActiveAt: Date(),
                    pinned: false,
                    privacyMode: .regular,
                    dataScope: .profilePersistent,
                    openSource: .restore,
                    lastGoodUrl: "",
                    lastGoodTitle: "",
                    scrollOffsetY: 0
                ),
                TabRecord(
                    id: "tab-2",
                    profileId: browserMainProfileId,
                    title: "Two",
                    url: "https://two.example",
                    isHome: false,
                    lastActiveAt: Date(),
                    pinned: false,
                    privacyMode: .regular,
                    dataScope: .profilePersistent,
                    openSource: .restore,
                    lastGoodUrl: "",
                    lastGoodTitle: "",
                    scrollOffsetY: 0
                )
            ],
            activeTabId: "tab-1",
            tabSequence: 2
        )

        manager.restoreSession(snapshot)
        XCTAssertNil(manager.webView(for: "tab-2"))

        let woken = manager.wakeWebViewForMiniWindow(tabId: "tab-2")
        XCTAssertNotNil(woken)
        XCTAssertNotNil(manager.webView(for: "tab-2"))
        XCTAssertEqual(manager.activeTabId, "tab-1")
    }
}
