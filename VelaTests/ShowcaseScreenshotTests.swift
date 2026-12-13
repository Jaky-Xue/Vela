//
//  ShowcaseScreenshotTests.swift
//  VelaTests
//
//  Renders crisp @2x Retina showcase captures for iPhone and iPad surfaces
//  used in the in-app onboarding guide and README gallery, plus previews of
//  the upgraded Novel Reader (Slide / Curl / Scroll) and iPad Bookmarks sheet.
//

import XCTest
import SwiftUI
import UIKit
import WebKit
@testable import Vela

@MainActor
final class ShowcaseScreenshotTests: XCTestCase {

    func testCaptureShowcaseGuideScreenshots() async throws {
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let size = isPad ? CGSize(width: 820, height: 940) : CGSize(width: 393, height: 852)
        let prefix = isPad ? "showcase-pad" : "showcase-phone"

        let env = AppEnvironment(services: AppServices(), windowId: "Showcase-" + UUID().uuidString)
        let originalLayout = env.settings.interfaceLayout
        let originalBackground = env.settings.backgroundStyle
        let originalPaletteId = env.settings.preferences.themePaletteId
        let originalFavorites = env.homeFavorites.favorites
        let originalSearchEngine = env.settings.preferences.searchEngine

        env.settings.interfaceLayout = isPad ? .pad : .phone
        env.settings.backgroundStyle = .glacier
        env.settings.update {
            $0.themePaletteId = "default"
            $0.searchEngine.defaultSearchEngineId = BuiltInSearchEngineId.google.rawValue
        }

        // Seed tasteful, realistic Home favorites so the start page showcases
        // Vela's favorite icon grid instead of an empty placeholder.
        let showcaseFavorites: [(String, String)] = [
            ("https://github.com", "GitHub"),
            ("https://www.apple.com", "Apple"),
            ("https://zh.wikipedia.org", "维基百科"),
            ("https://sspai.com", "少数派"),
            ("https://www.zhihu.com", "知乎"),
            ("https://www.bilibili.com", "哔哩哔哩"),
            ("https://www.douban.com", "豆瓣"),
            ("https://www.v2ex.com", "V2EX")
        ]
        for existing in env.homeFavorites.favorites {
            env.homeFavorites.remove(id: existing.id)
        }
        for (url, title) in showcaseFavorites {
            _ = env.homeFavorites.add(url: url, title: title, showsTitle: true)
        }

        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.frame = CGRect(origin: .zero, size: size)
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()

        defer {
            window.isHidden = true
            for tab in Array(env.tabManager.tabs) { env.tabManager.closeTab(id: tab.id) }
            for fav in env.homeFavorites.favorites { env.homeFavorites.remove(id: fav.id) }
            for fav in originalFavorites {
                _ = env.homeFavorites.add(url: fav.url, title: fav.title, showsTitle: fav.showsTitle)
            }
            env.settings.interfaceLayout = originalLayout
            env.settings.backgroundStyle = originalBackground
            env.settings.update {
                $0.themePaletteId = originalPaletteId
                $0.searchEngine = originalSearchEngine
            }
        }

        let host = try XCTUnwrap(window.rootViewController?.view)

        // Start cleanly without leftover initial blank tabs in the overview grid.
        let initialTabs = Array(env.tabManager.tabs)

        // Load 4 richly designed local HTML pages with clean HTTPS `.vela.app`
        // base URLs so WebKit never redirects to an external login wall and all
        // 4 cards render deterministically.
        let pages: [(url: String, title: String, html: String)] = [
            ("https://code.vela.app/trending", "GitHub · 开源精选", Self.githubShowcaseHTML),
            ("https://read.vela.app/matrix", "少数派 · 效率指南", Self.sspaiShowcaseHTML),
            ("https://discuss.vela.app/explore", "知乎 · 深度圆桌", Self.zhihuShowcaseHTML),
            ("https://vela.app/discover", "Vela · 轻快纯净的移动浏览", Self.velaEditorialHTML)
        ]

        var primaryBrowserTab: BrowserTabState?
        for page in pages {
            let tab = env.tabManager.openTab(
                url: URL(string: "about:blank")!,
                privacyMode: .regular
            )
            let web = try await loadShowcaseHTML(
                page.html,
                baseURLString: page.url,
                title: page.title,
                in: tab,
                manager: env.tabManager,
                host: host,
                size: size
            )
            let snapshot = await captureSnapshot(of: web, width: size.width)
            if let snapshot {
                env.tabManager.storePreview(snapshot, for: tab.id)
            }
            web.removeFromSuperview()
            primaryBrowserTab = tab
        }
        for blank in initialTabs {
            env.tabManager.closeTab(id: blank.id)
        }

        // 1. Browser page (active editorial article with clean HTTPS omnibox)
        if let browserTab = primaryBrowserTab {
            env.tabManager.activateTab(id: browserTab.id)
        }
        try await capture(
            name: "\(prefix)-browser",
            view: BrowserShellView(environment: env),
            env: env,
            window: window,
            size: size,
            scheme: .light,
            settleNs: 700_000_000
        )

        // 2. Tabs Overview (4 populated high-res cards over luminous glacier backdrop)
        try await capture(
            name: "\(prefix)-tabs",
            view: TabsOverviewView(onClose: {}),
            env: env,
            window: window,
            size: size,
            scheme: .light,
            settleNs: 550_000_000
        )

        // 3. Home (populated 8 favorites + brand Google icon in search bar)
        let homeTab = env.tabManager.createTab(privacyMode: .regular, activate: true)
        env.tabManager.showHome(homeTab)
        try await capture(
            name: "\(prefix)-home",
            view: BrowserShellView(environment: env),
            env: env,
            window: window,
            size: size,
            scheme: .light,
            settleNs: 550_000_000
        )

        // 4. Menu Panel (unified cohesive tiles, clean header without globe/title)
        let menuSize = isPad ? CGSize(width: 820, height: 740) : CGSize(width: 393, height: 670)
        try await capture(
            name: "\(prefix)-menu",
            view: ZStack {
                AmbientBackgroundView()
                MenuPanelView(
                    settings: env.settings,
                    canActOnPage: true,
                    isPrivateMode: false,
                    isPrivateBrowsingOn: false,
                    pageTitle: "",
                    onPerform: { _ in },
                    onOpenShortcut: { _ in }
                )
            },
            env: env,
            window: window,
            size: menuSize,
            scheme: .light,
            settleNs: 400_000_000
        )

        // 5. Settings (standalone User Avatar Login module + vibrant icons + Google search engine icon)
        try await capture(
            name: "\(prefix)-settings",
            view: NavigationStack {
                SettingsView()
            }
            .browserListSurface()
            .background { AmbientBackgroundView() },
            env: env,
            window: window,
            size: size,
            scheme: .light,
            settleNs: 450_000_000
        )

        // 6. Private Home (iPhone) + Novel Reader previews (Slide / Curl / Scroll)
        if !isPad {
            let privateTab = env.tabManager.createTab(privacyMode: .private, activate: true)
            env.tabManager.showHome(privateTab)
            try await capture(
                name: "showcase-phone-private",
                view: BrowserShellView(environment: env),
                env: env,
                window: window,
                size: size,
                scheme: .dark,
                settleNs: 550_000_000
            )
            env.tabManager.closeTab(id: privateTab.id)

            // Novel Reader previews in Slide, Curl, and Scroll modes
            let database = try SQLiteDatabase(path: ":memory:")
            for statement in BrowserSchema.creationStatements { try database.execute(statement) }
            let novelLibrary = NovelLibraryService(repository: NovelRepository(database: database))
            let runtime = NovelReaderRuntime(library: novelLibrary)
            defer { runtime.cancel() }

            let sampleChapter = NovelChapter(
                bookId: "showcase-book",
                index: 0,
                url: "https://novel.vela.app/book/1/12.html",
                title: "第十二章 山雨初霁",
                contentHtml: Self.novelSampleHTML,
                previousUrl: "https://novel.vela.app/book/1/11.html",
                nextUrl: "https://novel.vela.app/book/1/13.html"
            )
            let sampleBook = NovelBook(
                id: "showcase-book",
                title: "青云志",
                author: "萧潜",
                sourceUrl: "https://novel.vela.app/book/1/",
                currentChapterUrl: sampleChapter.url,
                currentChapterTitle: sampleChapter.title,
                chapterIndex: 0,
                progress: 0
            )
            for mode in [NovelPageMode.slide, .curl, .scroll] {
                env.settings.update { $0.novelPageMode = mode.rawValue }
                try await capture(
                    name: "showcase-novel-\(mode.rawValue)",
                    view: NovelReaderView(
                        book: sampleBook,
                        initialChapter: sampleChapter,
                        runtime: runtime,
                        isPrivateSession: false,
                        sessionGeneration: 0,
                        onClose: {},
                        onOpenInBrowser: { _ in }
                    ),
                    env: env,
                    window: window,
                    size: size,
                    scheme: .light,
                    settleNs: 550_000_000
                )
            }
        } else {
            // Seed sample bookmarks so the sort control is active in the iPad sheet preview.
            let added = [
                env.bookmarks.addBookmark(url: "https://vela.app", title: "Vela 官网"),
                env.bookmarks.addBookmark(url: "https://github.com", title: "GitHub"),
                env.bookmarks.addBookmark(url: "https://sspai.com", title: "少数派")
            ].compactMap { $0 }
            defer {
                for node in added { env.bookmarks.removeNode(id: node.id) }
            }
            let sheetSize = CGSize(width: 540, height: 640)
            try await capture(
                name: "showcase-pad-bookmarks-sheet",
                view: NavigationStack {
                    BookmarksView(onClose: {})
                }
                .browserListSurface()
                .background { AmbientBackgroundView() },
                env: env,
                window: window,
                size: sheetSize,
                scheme: .light,
                settleNs: 450_000_000
            )
        }
    }

    // MARK: - Helpers

    private func loadShowcaseHTML(
        _ html: String,
        baseURLString: String,
        title: String,
        in tab: BrowserTabState,
        manager: TabManager,
        host: UIView,
        size: CGSize
    ) async throws -> WKWebView {
        let baseURL = try XCTUnwrap(URL(string: baseURLString))
        let web = manager.ensureWebView(for: tab)
        web.frame = CGRect(origin: .zero, size: size)
        host.addSubview(web)
        tab.url = baseURLString
        tab.committedUrl = baseURLString
        tab.title = title
        tab.isHome = false
        tab.loadState = .finished
        web.loadHTMLString(html, baseURL: baseURL)

        for _ in 0..<25 {
            let ready = try? await web.callAsyncJavaScript(
                "return document.readyState === 'complete' && document.body && document.body.innerText.trim().length > 10;",
                arguments: [:],
                in: nil,
                contentWorld: .page
            ) as? Bool
            if ready == true { break }
            try await Task.sleep(nanoseconds: 80_000_000)
        }
        _ = try? await web.callAsyncJavaScript(
            "await new Promise(r => { const timer = setTimeout(r, 250); requestAnimationFrame(() => requestAnimationFrame(() => { clearTimeout(timer); r(); })); });",
            arguments: [:],
            in: nil,
            contentWorld: .page
        )
        // Re-assert display metadata after WebKit finishes committing.
        tab.url = baseURLString
        tab.committedUrl = baseURLString
        tab.title = title
        tab.isHome = false
        tab.loadState = .finished
        return web
    }

    private func captureSnapshot(of webView: WKWebView, width: CGFloat) async -> UIImage? {
        let config = WKSnapshotConfiguration()
        config.snapshotWidth = NSNumber(value: Double(width))
        return await withCheckedContinuation { continuation in
            var resumed = false
            let finish: @MainActor (UIImage?) -> Void = { image in
                guard !resumed else { return }
                resumed = true
                continuation.resume(returning: image)
            }
            webView.takeSnapshot(with: config) { image, _ in
                Task { @MainActor in finish(image) }
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                finish(nil)
            }
        }
    }

    private func capture<V: View>(
        name: String,
        view: V,
        env: AppEnvironment,
        window: UIWindow,
        size: CGSize,
        scheme: ColorScheme,
        settleNs: UInt64
    ) async throws {
        let content = view
            .environment(env)
            .environment(\.browserPalette, BrowserPalette.default)
            .environment(\.browserBackgroundStyle, env.settings.backgroundStyle)
            .environment(\.colorScheme, scheme)
        let controller = UIHostingController(rootView: content)
        window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        env.tabManager.applyAppearanceToAllWebViews(window.overrideUserInterfaceStyle)
        window.rootViewController = controller
        window.frame = CGRect(origin: .zero, size: size)
        controller.view.frame = window.bounds
        controller.view.layoutIfNeeded()
        try await Task.sleep(nanoseconds: settleNs)

        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            controller.view.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // MARK: - Rich editorial showcase HTML

    private static let velaEditorialHTML = """
    <!doctype html>
    <html lang="zh-CN">
    <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
    <title>Vela · 轻快纯净的移动浏览</title>
    <style>
      * { box-sizing: border-box; margin: 0; padding: 0; }
      body {
        font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", sans-serif;
        background: linear-gradient(180deg, #f3f7ff 0%, #f9fbff 42%, #ffffff 100%);
        color: #182230;
        padding: 64px 22px 120px;
        line-height: 1.65;
      }
      .wrap { max-width: 680px; margin: 0 auto; }
      .kicker {
        display: inline-flex; align-items: center; gap: 6px;
        padding: 5px 12px; border-radius: 999px;
        background: rgba(37, 99, 235, 0.10); color: #2563eb;
        font-size: 12px; font-weight: 600; letter-spacing: 0.4px;
      }
      h1 {
        margin-top: 16px; font-size: 30px; line-height: 1.24; font-weight: 700;
        letter-spacing: -0.4px; color: #0f172a;
      }
      .lead { margin-top: 12px; font-size: 15px; color: #475569; }
      .hero {
        margin-top: 24px; border-radius: 24px; padding: 26px 24px;
        background: linear-gradient(135deg, #2563eb 0%, #3b82f6 48%, #06b6d4 100%);
        color: #ffffff; box-shadow: 0 18px 40px rgba(37, 99, 235, 0.22);
      }
      .hero-tag { font-size: 12px; opacity: 0.85; font-weight: 600; letter-spacing: 0.6px; }
      .hero h2 { margin-top: 8px; font-size: 21px; font-weight: 700; line-height: 1.35; }
      .hero p { margin-top: 8px; font-size: 14px; opacity: 0.92; }
      .grid { display: grid; grid-template-columns: 1fr 1fr; gap: 14px; margin-top: 20px; }
      .card {
        background: #ffffff; border-radius: 18px; padding: 18px;
        border: 1px solid rgba(15, 23, 42, 0.06);
        box-shadow: 0 8px 24px rgba(15, 23, 42, 0.04);
      }
      .dot { width: 10px; height: 10px; border-radius: 999px; margin-bottom: 10px; }
      .card h3 { font-size: 15px; font-weight: 600; color: #0f172a; }
      .card p { margin-top: 6px; font-size: 13px; color: #64748b; line-height: 1.5; }
      .article { margin-top: 26px; font-size: 16px; color: #334155; }
      .article p + p { margin-top: 14px; }
    </style>
    </head>
    <body>
      <div class="wrap">
        <span class="kicker">DESIGN STORY · 移动阅读</span>
        <h1>把界面退到内容之后，让每一次阅读都更专注</h1>
        <p class="lead">现代移动浏览器不该堆满广告与悬浮弹窗。克制的玻璃工具栏与原生排版，让网页重新成为主角。</p>
        <div class="hero">
          <div class="hero-tag">NATIVE WEBKIT · ZERO TELEMETRY</div>
          <h2>极速渲染、广告过滤与沉浸式小说模式，全在本地完成</h2>
          <p>支持平移与仿真翻页、章节自动预载、脚本扩展与隐私无痕隔离。</p>
        </div>
        <div class="grid">
          <div class="card">
            <div class="dot" style="background:#3b82f6"></div>
            <h3>流畅手势操控</h3>
            <p>边缘侧滑返回，工具栏上下轻拖即可收起或直达主页。</p>
          </div>
          <div class="card">
            <div class="dot" style="background:#10b981"></div>
            <h3>默认保护隐私</h3>
            <p>拦截第三方追踪器与弹窗，离线记录全部留在本机。</p>
          </div>
        </div>
        <div class="article">
          <p>当地址栏与操作栏退居屏幕边缘并随滚动自动隐藏时，整块屏幕都留给了文字、图像与排版节奏。</p>
          <p>无论是查阅技术文档、追踪日常资讯，还是在夜间进入沉浸式小说阅读，界面始终保持轻盈与清晰。</p>
        </div>
      </div>
    </body>
    </html>
    """

    private static let githubShowcaseHTML = """
    <!doctype html>
    <html lang="zh-CN">
    <head>
    <meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
    <title>GitHub · 开源精选</title>
    <style>
      body { margin:0; font-family:-apple-system,sans-serif; background:#0d1117; color:#e6edf3; padding:54px 20px; }
      .badge { display:inline-block; padding:4px 10px; border-radius:999px; background:#1f6feb33; color:#58a6ff; font-size:12px; font-weight:600; }
      h1 { margin:14px 0 8px; font-size:24px; }
      p { color:#8b949e; font-size:14px; line-height:1.6; }
      .repo { margin-top:16px; background:#161b22; border:1px solid #30363d; border-radius:14px; padding:16px; }
      .repo b { color:#58a6ff; font-size:15px; }
      .meta { margin-top:10px; font-size:12px; color:#8b949e; }
    </style>
    </head>
    <body>
      <span class="badge">TRENDING TODAY</span>
      <h1>今日热门开源项目</h1>
      <p>探索 Swift、AI 与系统开发社区最受关注的新工具。</p>
      <div class="repo"><b>apple / swift-foundation</b><p>跨平台现代 Swift 基础库与高性能文本解析引擎。</p><div class="meta">★ 18.4k · Swift</div></div>
      <div class="repo"><b>vela-browser / vela-ios</b><p>原生 iOS / iPadOS 浏览器，支持广告拦截与沉浸式阅读。</p><div class="meta">★ 6.2k · SwiftUI</div></div>
    </body>
    </html>
    """

    private static let sspaiShowcaseHTML = """
    <!doctype html>
    <html lang="zh-CN">
    <head>
    <meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
    <title>少数派 · 效率指南</title>
    <style>
      body { margin:0; font-family:-apple-system,sans-serif; background:#fffaf6; color:#1f2937; padding:54px 20px; }
      .tag { color:#e11d48; font-size:12px; font-weight:700; letter-spacing:0.5px; }
      h1 { margin:10px 0 12px; font-size:24px; line-height:1.3; }
      .banner { height:130px; border-radius:18px; background:linear-gradient(135deg,#fb7185,#f59e0b); margin:16px 0; padding:18px; color:#fff; display:flex; align-items:flex-end; font-weight:700; font-size:17px; }
      p { color:#4b5563; font-size:14px; line-height:1.7; }
    </style>
    </head>
    <body>
      <div class="tag">SSPAI · 首页推荐</div>
      <h1>打造轻盈高效的 iOS 信息阅读工作流</h1>
      <div class="banner">少即是多：让数字工具回归安静与顺手</div>
      <p>从过滤网页干扰、整理常用书签，到使用离线存档与沉浸式阅读，建立一套可持续的日常阅读习惯。</p>
    </body>
    </html>
    """

    private static let zhihuShowcaseHTML = """
    <!doctype html>
    <html lang="zh-CN">
    <head>
    <meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
    <title>知乎 · 发现更大的世界</title>
    <style>
      body { margin:0; font-family:-apple-system,sans-serif; background:#f4f7fb; color:#111827; padding:54px 20px; }
      .bar { font-size:13px; font-weight:700; color:#0066ff; margin-bottom:14px; }
      .item { background:#fff; border-radius:16px; padding:18px; margin-bottom:14px; box-shadow:0 4px 16px rgba(15,23,42,0.05); }
      .item h2 { font-size:16px; line-height:1.4; margin:0 0 8px; }
      .item p { margin:0; font-size:13px; color:#6b7280; line-height:1.6; }
    </style>
    </head>
    <body>
      <div class="bar">知乎 · 每日精选圆桌</div>
      <div class="item"><h2>为什么极简克制的软件界面更耐看？</h2><p>优秀的交互设计把复杂能力藏在顺手的位置，只在需要时出现，不打断思考节奏。</p></div>
      <div class="item"><h2>移动端电子书与网页排版有哪些值得学习的细节？</h2><p>合适的字距、行高、段首缩进与柔和纸色，能显著减轻长时间阅读的视觉疲劳。</p></div>
    </body>
    </html>
    """

    private static let novelSampleHTML = """
    <p>夜雨刚歇，青石板路上还泛着微凉的水光。远处竹林在晚风里轻轻摇曳，叶片上积蓄的雨珠偶尔滑落，砸在檐角青瓦上，发出清脆而短促的声响。</p>
    <p>林舟站在廊下，抬手将微湿的袖口拢了拢。堂内的灯火透过窗纸映在阶前，把长廊拉出一道暖黄的影子，与院外深沉的夜色泾渭分明。</p>
    <p>「前面的山路已经通了，」身后的老掌柜端来一盏热茶，搁在栏杆旁的木几上，「只是雾气未散，天亮之前还是莫要急着启程。」</p>
    <p>他颔首道谢，捧起瓷杯抿了一口。茶香微苦，很快在唇齿间化开一丝回甘。这一路走来，许多原本以为会悬而未决的事，竟都在不知不觉间有了着落。</p>
    <p>院门外忽然传来几声清越的铃响，像是早行的旅人牵着马车经过镇口。林舟望向东方天际那一抹极淡的鱼肚白，心中明白，新的一程已近在眼前。</p>
    <p>他放下茶盏，回身取过桌上的行囊与长剑，轻轻推开木门，步入微凉而清澈的晨风之中。</p>
    """
}
