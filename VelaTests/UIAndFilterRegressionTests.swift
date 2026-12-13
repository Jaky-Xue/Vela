// Visual regressions preserve the distinguishable settings icon tokens and
// exercise representative browser surfaces in rendered fixtures.
import XCTest
import SwiftUI
import WebKit
@testable import Vela

@MainActor
final class UIAndFilterRegressionTests: XCTestCase {
    func testFavoriteSwapSurvivesReloadAndPreservesTileSettings() throws {
        let suite = "FavoriteSwap-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let service = HomeFavoritesService(defaults: defaults)
        let a = try XCTUnwrap(service.add(url: "https://a.test", title: "A", showsTitle: false))
        let b = try XCTUnwrap(service.add(url: "https://b.test", title: "B", showsTitle: true))
        let c = try XCTUnwrap(service.add(url: "https://c.test", title: "C"))
        XCTAssertTrue(service.swap(a.id, with: c.id))
        let restored = HomeFavoritesService(defaults: defaults)
        XCTAssertEqual(restored.favorites.map(\.id), [c.id, b.id, a.id])
        XCTAssertEqual(restored.favorites.last?.showsTitle, false)
        XCTAssertEqual(restored.favorites.last?.url, a.url)
        XCTAssertFalse(restored.swap(a.id, with: "missing"))
    }

    func testFavoriteMoveUsesListCoordinates() throws {
        let suite = "FavoriteMove-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let service = HomeFavoritesService(defaults: defaults)
        let a = try XCTUnwrap(service.add(url: "https://a.test", title: "A"))
        let b = try XCTUnwrap(service.add(url: "https://b.test", title: "B"))
        let c = try XCTUnwrap(service.add(url: "https://c.test", title: "C"))

        // Dragging A past C is the same call List.onMove makes.
        XCTAssertTrue(service.move(fromOffsets: IndexSet(integer: 0), toOffset: 3))
        XCTAssertEqual(service.favorites.map(\.id), [b.id, c.id, a.id])

        // A move to where the tile already is changes nothing and writes
        // nothing, so the grid does not animate a no-op.
        XCTAssertFalse(service.move(fromOffsets: IndexSet(integer: 1), toOffset: 2))
        XCTAssertEqual(service.favorites.map(\.id), [b.id, c.id, a.id])
    }

    func testMenuDragKeepsHiddenAndShortcutTiles() {
        let shortcut = MenuShortcut(title: "Work", url: "https://work.test", symbolName: "star")
        let original = MenuLayout().adding(shortcut).settingVisible(false, id: VelaMenuAction.share.id)
        let moved = original.movingTile(shortcut.id, before: VelaMenuAction.addBookmark.id)
        XCTAssertEqual(moved.visibleTiles.first?.id, shortcut.id)
        XCTAssertEqual(moved.hidden, original.hidden)
        XCTAssertEqual(moved.shortcuts, original.shortcuts)
        XCTAssertEqual(Set(moved.order).count, moved.order.count)
        XCTAssertEqual(moved.movingTile("foreign", before: shortcut.id), moved)
    }

    func testSettingsDestinationsAreDistinct() {
        let titles = SettingsDestination.allCases.map(\.title)
        XCTAssertEqual(Set(titles).count, titles.count)
        let symbols = SettingsDestination.allCases.map(\.symbolName)
        XCTAssertEqual(Set(symbols).count, symbols.count)
        for destination in SettingsDestination.allCases {
            XCTAssertFalse(destination.searchKeywords.isEmpty, destination.rawValue)
            XCTAssertFalse(destination.symbolName.isEmpty, destination.rawValue)
        }
    }

    func testSettingsRowIconsAreDistinctGradients() {
        let tops = SettingsDestination.allCases.map(\.iconTopHex)
        XCTAssertEqual(Set(tops).count, tops.count)
        for destination in SettingsDestination.allCases {
            XCTAssertNotEqual(destination.iconTopHex, destination.iconBottomHex, destination.rawValue)
            XCTAssertGreaterThanOrEqual(
                contrast(.white, Color(velaHex: destination.iconTopHex)),
                3.0,
                "top contrast for \(destination.rawValue)"
            )
            XCTAssertGreaterThanOrEqual(
                contrast(.white, Color(velaHex: destination.iconBottomHex)),
                4.5,
                "bottom contrast for \(destination.rawValue)"
            )
        }
    }

    func testBuiltInSearchEnginesHaveBundledIconAssets() {
        for engine in BuiltInSearchEngineId.allCases {
            XCTAssertNotNil(
                UIImage(named: engine.iconAssetName),
                "Missing bundled icon asset \(engine.iconAssetName)"
            )
        }
    }

    private func luminance(_ color: UIColor) -> Double {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        func linear(_ x: CGFloat) -> Double { let v = Double(x); return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }
    private func contrast(_ a: Color, _ b: Color) -> Double {
        let x = luminance(UIColor(a)), y = luminance(UIColor(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
    func testNewPalettesAndIconColorsHaveReadableContrast() {
        XCTAssertEqual(Set(BrowserPalette.all.map(\.id)).count, BrowserPalette.all.count)
        XCTAssertGreaterThanOrEqual(BrowserPalette.all.count, 10)
        for palette in BrowserPalette.all where ["iris", "jade", "amber", "rose", "cobalt", "slate"].contains(palette.id) {
            for tokens in [palette.light, palette.dark] {
                XCTAssertGreaterThanOrEqual(contrast(tokens.primaryText, tokens.surface), 4.5, palette.id)
                XCTAssertGreaterThanOrEqual(contrast(tokens.secondaryText, tokens.surface), 4.5, palette.id)
                XCTAssertGreaterThanOrEqual(contrast(tokens.onAccent, tokens.accent), 4.5, palette.id)
            }
        }
        for hex in IconColorStyle.hexColors { XCTAssertGreaterThanOrEqual(contrast(.white, Color(velaHex: hex)), 4.5) }
    }

    func testRuleOptionsAndInvalidScriptPatterns() {
        let exclusion = AdBlockRuleCompiler.compile(filterList: "||ad.test^$~image")
        XCTAssertFalse(exclusion.rules.first?.trigger.resourceType?.contains("image") ?? true)
        let caseSensitive = AdBlockRuleCompiler.compile(filterList: "||ad.test^$match-case")
        XCTAssertEqual(caseSensitive.rules.first?.trigger.urlFilterIsCaseSensitive, true)
        let unknown = AdBlockRuleCompiler.compile(filterList: "||ad.test^$unknown-option")
        XCTAssertTrue(unknown.rules.isEmpty)
        XCTAssertEqual(unknown.unsupportedRuleCount, 1)
        XCTAssertNil(UserScriptMatcher.ruleError("https://*.example.com/*", isMatch: true))
        XCTAssertNotNil(UserScriptMatcher.ruleError("bad pattern", isMatch: true))
        XCTAssertNotNil(UserScriptMatcher.ruleError("/[broken/", isMatch: false))
    }

    func testInvalidFilterInputsAreRejectedWithoutNetwork() throws {
        for text in ["", "<html><body>error</body></html>", "!#include https://bad.test/list", String(repeating: "x", count: 2_000_001)] {
            XCTAssertThrowsError(try FilterValidation.validate(text))
        }
        XCTAssertNoThrow(try FilterValidation.validate("||tracker.test^\n##.ad-banner"))
    }

    func testInvalidCustomRuleDoesNotReplaceActiveSnapshot() async throws {
        let suite = "Filters-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsService(defaults: defaults)
        let blocker = ContentBlocker(settings: settings)
        let saved = await blocker.saveCustomRules("##.test-ad")
        XCTAssertTrue(saved)
        let snapshot = settings.contentBlocker.activeSnapshot
        let count = blocker.ruleCount
        let rejected = await blocker.saveCustomRules("##[")
        XCTAssertFalse(rejected)
        XCTAssertEqual(settings.contentBlocker.activeSnapshot, snapshot)
        XCTAssertEqual(settings.contentBlocker.customRules, "##.test-ad")
        XCTAssertEqual(blocker.ruleCount, count)
        XCTAssertTrue(blocker.isReady)
    }

    func testLocalScriptRulesAndDraftDoNotOverwriteActiveSource() async throws {
        let suite = "ScriptOverrides-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let database = try SQLiteDatabase(path: ":memory:")
        for statement in BrowserSchema.creationStatements { try database.execute(statement) }
        let repo = UserScriptRepository(database: database)
        let settings = SettingsService(defaults: defaults)
        let service = UserScriptService(repository: repo, settings: settings)
        let source = "// ==UserScript==\n// @name Local\n// @match https://original.test/*\n// @grant none\n// ==/UserScript==\nwindow.ran = true;"
        guard case let .success(outcome) = await service.install(text: source, source: .paste, sourceUrl: "") else { return XCTFail("install failed") }
        try service.updateRules(matches: ["https://local.test/*"], includes: [], for: outcome.script)
        let local = try XCTUnwrap(service.script(id: outcome.script.id))
        let exported = UserScriptParser.parse(service.exportSource(for: local, includingLocalRules: true))
        XCTAssertEqual(exported.candidate?.matches, ["https://local.test/*"])
        let original = UserScriptParser.parse(service.exportSource(for: local, includingLocalRules: false))
        XCTAssertEqual(original.candidate?.matches, ["https://original.test/*"])
        try service.saveRawSource("unfinished {", for: local)
        XCTAssertEqual(service.script(id: local.id)?.source, "window.ran = true;")
        XCTAssertEqual(service.draftSource(for: local), "unfinished {")
        let result = await service.saveEditedSource(service.editableSource(for: local), for: local)
        guard case .saved = result else { return XCTFail("valid source save failed") }
        XCTAssertEqual(service.script(id: local.id)?.matches, ["https://local.test/*"])
        XCTAssertNil(service.draftSource(for: local))
        let restored = UserScriptService(repository: repo, settings: SettingsService(defaults: defaults))
        XCTAssertEqual(restored.script(id: local.id)?.matches, ["https://local.test/*"])
    }

    func testRenderSettingsLayoutsAndUpdateReview() async throws {
        let env = AppEnvironment(services: AppServices(), windowId: "SettingsQA-" + UUID().uuidString)
        let namespace = UUID().uuidString
        let first = "// ==UserScript==\n// @name 更新预览\n// @namespace " + namespace + "\n// @version 1\n// @match https://example.test/*\n// @grant none\n// ==/UserScript==\nwindow.qa = 1;"
        guard case let .success(outcome) = await env.userScripts.install(text: first, source: .paste, sourceUrl: "") else { return XCTFail("preview fixture failed") }
        defer { env.userScripts.delete(id: outcome.script.id) }
        let current = try XCTUnwrap(env.userScripts.script(id: outcome.script.id))
        let second = first.replacingOccurrences(of: "@version 1", with: "@version 2")
            .replacingOccurrences(of: "@grant none", with: "@grant GM_xmlhttpRequest\n// @connect api.example.test")
        let candidate = try XCTUnwrap(UserScriptParser.parse(second).candidate)
        _ = try await env.userScripts.stageUpdate(candidate, for: current)
        let omniboxPreview = OmniboxViewModel(
            settings: env.settings,
            history: env.history,
            bookmarks: env.bookmarks,
            searchHistory: env.searchHistory,
            tabManager: env.tabManager
        )
        omniboxPreview.beginEditing()
        omniboxPreview.setText("SwiftUI")

        let screens: [(String, AnyView)] = [
            ("settings-root", AnyView(NavigationStack { SettingsView() })),
            ("settings-general", AnyView(NavigationStack { GeneralSettingsView() })),
            ("settings-about", AnyView(NavigationStack { AboutView() })),
            ("settings-blocker", AnyView(NavigationStack { ContentBlockerSettingsView() })),
            ("settings-clear-data", AnyView(NavigationStack { ClearDataView() })),
            ("settings-data-transfer", AnyView(NavigationStack { DataTransferSettingsView() })),
            ("settings-private", AnyView(NavigationStack { PrivateBrowsingSettingsView() })),
            ("settings-login", AnyView(NavigationStack { LoginSettingsView() })),
            ("settings-search-engine", AnyView(NavigationStack { SearchEngineSettingsView() })),
            ("omnibox-search-light", AnyView(OmniboxSearchPageView(
                viewModel: omniboxPreview,
                keyboardHeight: 260,
                cardMaxHeight: 360,
                topGap: 56
            ))),
            ("settings-filters", AnyView(NavigationStack { FilterSourcesSettingsView() })),
            ("settings-appearance", AnyView(NavigationStack { AppearanceSettingsView() })),
            ("settings-security", AnyView(NavigationStack { SafeBrowsingSettingsView() })),
            ("settings-webrtc", AnyView(NavigationStack { WebRTCProtectionSettingsView() })),
            ("settings-webdav", AnyView(NavigationStack { WebDAVBackupView() })),
            ("page-tools", AnyView(PageToolsView(webView: WKWebView(), pageTitle: "示例网页",
                pageURL: URL(string: "https://example.test"), isPrivate: false, onOpenURL: { _ in }))),
            ("site-permission", AnyView(PermissionPromptView(request: SitePermissionRequest(
                tabId: "fixture", host: "example.test", kind: .camera,
                coveredKinds: [.camera], isPrivate: false, respond: { _ in }
            ), onDecision: { _, _ in }))),
            ("settings-input", AnyView(NavigationStack { List {
                Section { SettingsInputRow(title: "订阅名称", prompt: "常用过滤", text: .constant(""))
                          SettingsInputRow(title: "订阅地址", prompt: "https://example.com/filter.txt", text: .constant(""), keyboard: .URL) }
            }.settingsList().navigationTitle("添加订阅").navigationBarTitleDisplayMode(.inline) })),
            ("update-review", AnyView(PendingScriptUpdateView(scriptID: current.id)))
        ]
        for (name, screen) in screens {
            let content = screen.environment(env).environment(\.browserPalette, BrowserPalette.default).environment(\.colorScheme, .light)
            let controller = UIHostingController(rootView: content)
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 780))
            window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            window.overrideUserInterfaceStyle = .light
            window.rootViewController = controller; window.makeKeyAndVisible()
            window.frame = CGRect(x: 0, y: 0, width: 375, height: 780)
            controller.view.frame = window.bounds; controller.view.layoutIfNeeded()
            try await Task.sleep(nanoseconds: 350_000_000)
            let format = UIGraphicsImageRendererFormat(); format.scale = 1
            let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
                controller.view.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image); attachment.name = name; attachment.lifetime = .keepAlways
            add(attachment); window.isHidden = true
        }
    }

    func testRenderBrightTabOverviewAndPrivateHome() async throws {
        let server = try LocalHTTPServer(routes: [
            "/one": .html("<meta name=viewport content=width=device-width><title>阅读 · 测试页面</title><body style='background:#f7faff;color:#20314b;font:24px system-ui;padding:24px'><h1>阅读时刻</h1><p>保持专注，轻松浏览。</p>"),
            "/two": .html("<meta name=viewport content=width=device-width><title>灵感 · 测试页面</title><body style='background:#fff8ef;color:#4e342e;font:24px system-ui;padding:24px'><h1>灵感笔记</h1><p>让好想法留下来。</p>"),
            "/three": .html("<meta name=viewport content=width=device-width><meta name=color-scheme content='light dark'><title>探索 · 测试页面</title><style>body{background:#f2fbf5;color:#244235}@media(prefers-color-scheme:dark){body{background:#243850;color:#f2fbf5}}</style><body style='font:24px system-ui;padding:24px'><h1>发现新意</h1><p>开启下一段旅程。</p><div style='position:fixed;left:0;right:0;bottom:0;height:130px;background:linear-gradient(90deg,#efaaa2,#88b5ed,#91d6bd);pointer-events:none'></div>")
        ])
        let base = try await server.start(); defer { server.stop() }
        let env = AppEnvironment(services:AppServices(),windowId:"OverviewQA-"+UUID().uuidString)
        let window = UIWindow(frame:CGRect(x:0,y:0,width:375,height:780))
        window.windowScene=UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.first
        window.frame=CGRect(x:0,y:0,width:375,height:780); window.overrideUserInterfaceStyle = .light
        window.rootViewController=UIViewController(); window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            for tab in Array(env.tabManager.tabs) { env.tabManager.closeTab(id: tab.id) }
        }
        let fixtures = [("one", "阅读 · 测试页面"), ("two", "灵感 · 测试页面"), ("three", "探索 · 测试页面")]
        let host = try XCTUnwrap(window.rootViewController?.view)
        for (path, title) in fixtures {
            let tab = env.tabManager.createTab(privacyMode: .regular)
            let web = try await loadMountedFixture(
                base.appendingPathComponent(path),
                title: title,
                in: tab,
                manager: env.tabManager,
                host: host
            )
            let colors: [String: [UInt8]] = ["one": [247,250,255], "two": [255,248,239], "three": [242,251,245]]
            var readyImage: UIImage?
            let deadline = ContinuousClock.now + .seconds(20)
            for _ in 0..<30 where ContinuousClock.now < deadline {
                await waitForFixturePaint(web)
                let image = await captureWebFixtureSnapshot(of: web, width: 375)
                if let image, fixtureBackgroundIsVisible(image, rgb: colors[path]!) { readyImage = image; break }
                try await Task.sleep(nanoseconds:100_000_000)
            }
            let image = try XCTUnwrap(readyImage, "WebKit must paint the fixture before its preview is accepted")
            env.tabManager.storePreview(image,for:tab.id)
            let original = XCTAttachment(image:image); original.name = "tabs-fixture-" + path; original.lifetime = .keepAlways; add(original)
            web.removeFromSuperview()
        }
        var screens:[(String,AnyView,Double,ColorScheme)] = [
            ("tabs-overview-light",AnyView(TabsOverviewView(onClose:{})),375,.light),
            ("tabs-overview-dark",AnyView(TabsOverviewView(onClose:{})),375,.dark),
            ("tabs-overview-pad",AnyView(TabsOverviewView(onClose:{})),744,.light),
            ("private-home",AnyView(NewTabHomeView(settings:env.settings,favoritesService:env.homeFavorites,tabManager:env.tabManager,isPrivate:true,onNavigate:{_ in})),375,.light),
            ("browser-page",AnyView(BrowserShellView(environment:env)),375,.light),
            ("browser-page-dark",AnyView(BrowserShellView(environment:env)),375,.dark),
            ("settings-root-dark",AnyView(NavigationStack { SettingsView() }),375,.dark),
            ("omnibox-search-dark",AnyView(OmniboxSearchPageView(
                viewModel: {
                    let vm = OmniboxViewModel(
                        settings: env.settings,
                        history: env.history,
                        bookmarks: env.bookmarks,
                        searchHistory: env.searchHistory,
                        tabManager: env.tabManager
                    )
                    vm.beginEditing()
                    vm.setText("Vela")
                    return vm
                }(),
                keyboardHeight: 260,
                cardMaxHeight: 360,
                topGap: 56
            )),375,.dark)
        ]
        let capturesPad = UIDevice.current.userInterfaceIdiom == .pad
        if capturesPad {
            screens.append(("browser-page-pad", AnyView(BrowserShellView(environment: env)), 744, .light))
        }
        let homeTab = env.tabManager.createTab(privacyMode: .regular, activate: false)
        screens.append((capturesPad ? "guide-home-pad" : "guide-home-phone",
                        AnyView(BrowserShellView(environment: env)), capturesPad ? 744 : 375, .light))
        let originalLayout = env.settings.interfaceLayout
        defer { env.settings.interfaceLayout = originalLayout }
        for (name,view,width,scheme) in screens {
            env.settings.interfaceLayout = width > 500 ? .pad : .phone
            if name.hasPrefix("guide-home") { env.tabManager.activateTab(id: homeTab.id) }
            let content=view.environment(env).environment(\.browserPalette,BrowserPalette.default).environment(\.colorScheme,scheme)
            let controller=UIHostingController(rootView:content)
            window.overrideUserInterfaceStyle=scheme == .dark ? .dark : .light
            env.tabManager.applyAppearanceToAllWebViews(window.overrideUserInterfaceStyle)
            window.rootViewController=controller;window.frame=CGRect(x:0,y:0,width:width,height:780)
            controller.view.frame=window.bounds;controller.view.layoutIfNeeded()
            try await Task.sleep(nanoseconds:700_000_000)
            let format=UIGraphicsImageRendererFormat();format.scale=1
            func render() -> UIImage {
                UIGraphicsImageRenderer(size:window.bounds.size,format:format).image{_ in controller.view.drawHierarchy(in:window.bounds,afterScreenUpdates:true)}
            }
            var image = render()
            if name.hasPrefix("browser-page") {
                let web = try XCTUnwrap(env.tabManager.activeTab.flatMap { env.tabManager.webView(for: $0.id) })
                let expectedBackground: [UInt8] = scheme == .dark ? [36, 56, 80] : [242, 251, 245]
                for _ in 0..<30 {
                    if fixtureBackgroundIsVisible(image, rgb: expectedBackground) { break }
                    await waitForFixturePaint(web)
                    try await Task.sleep(nanoseconds:100_000_000)
                    image = render()
                }
                XCTAssertTrue(fixtureBackgroundIsVisible(image, rgb: expectedBackground), "\(name) must render the fixture's background")
            }
            let attachment=XCTAttachment(image:image);attachment.name=name;attachment.lifetime = .keepAlways;add(attachment)
        }
    }

    private func waitForFixturePaint(_ web: WKWebView) async {
        _ = try? await web.callAsyncJavaScript(
            """
            await new Promise(resolve => {
                const timer = setTimeout(resolve, 250);
                document.fonts.ready.then(() => requestAnimationFrame(() => requestAnimationFrame(() => {
                    clearTimeout(timer);
                    resolve();
                })));
            });
            """,
            arguments: [:], in: nil, contentWorld: .page
        )
    }

    /// A local fixture's flat center distinguishes actual web content from an
    /// empty native surface. Use a known RGBA context instead of assuming the
    /// renderer's native BGRA layout or color space.
    private func fixtureBackgroundIsVisible(_ image: UIImage, rgb: [UInt8]) -> Bool {
        guard let cg = image.cgImage else { return false }
        var pixel = [UInt8](repeating: 0, count: 4)
        let rendered = pixel.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: 1, height: 1,
                                          bitsPerComponent: 8, bytesPerRow: 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(cg, in: CGRect(x: -CGFloat(cg.width / 2), y: -CGFloat(cg.height / 2),
                                       width: CGFloat(cg.width), height: CGFloat(cg.height)))
            return true
        }
        return rendered && zip(pixel.prefix(3), rgb).allSatisfy { abs(Int($0.0) - Int($0.1)) <= 2 }
    }

    func testRenderMenuAndPalettePreviews() async throws {
        let env = AppEnvironment(services: AppServices(), windowId: "UIQA-" + UUID().uuidString)
        for (name, width, scheme) in [("menu-phone-light", 375.0, ColorScheme.light), ("menu-phone-dark", 375.0, .dark), ("menu-pad", 744.0, .light)] {
            let menu = MenuPanelView(settings: env.settings, canActOnPage: true, isPrivateMode: false, isPrivateBrowsingOn: false,
                pageTitle: "Vela · 当前页面", onPerform: { _ in }, onOpenShortcut: { _ in })
                .environment(env).environment(\.browserPalette, BrowserPalette.all.first { $0.id == "iris" }!)
                .environment(\.colorScheme, scheme).frame(width: width, height: 670)
            let controller = UIHostingController(rootView: menu)
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 670))
            window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            window.rootViewController = controller
            window.makeKeyAndVisible()
            controller.view.frame = window.bounds
            controller.view.layoutIfNeeded()
            try await Task.sleep(nanoseconds: 200_000_000)
            let format = UIGraphicsImageRendererFormat(); format.scale = 1
            let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
                controller.view.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image); attachment.name = name; attachment.lifetime = .keepAlways
            add(attachment)
            window.isHidden = true
        }
    }
}
