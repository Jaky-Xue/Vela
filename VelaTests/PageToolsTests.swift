//
//  PageToolsTests.swift
//  VelaTests
//
//  网页工具 and 下拉刷新: the menu routes to the tools sheet, the reader
//  document escapes what the page supplied, exports get safe file names, and
//  an existing preferences document gains pull-to-refresh switched on.
//

import XCTest
import WebKit
@testable import Vela

@MainActor
final class PageToolsTests: XCTestCase {
    // MARK: Menu and presentation

    func testThePageToolsTileNeedsAPageAndFitsTheMenu() {
        XCTAssertTrue(VelaMenuAction.pageTools.requiresPage)
        XCTAssertLessThanOrEqual(VelaMenuAction.pageTools.title.count, 4)
        XCTAssertTrue(MenuLayout.defaultOrder.contains(VelaMenuAction.pageTools.rawValue))
    }

    func testAnExistingMenuOrderGainsThePageToolsTile() {
        let saved = MenuLayout.defaultOrder.filter { $0 != VelaMenuAction.pageTools.rawValue }
        let layout = MenuLayout(orderRaw: saved)
        XCTAssertEqual(layout.visibleTiles.last?.id, VelaMenuAction.pageTools.rawValue)
    }

    func testTheMenuOpensPageToolsAfterItIsGone() {
        let shell = ShellState()
        shell.present(.menu)
        shell.queueMenu(.pageTools)
        XCTAssertFalse(shell.isPresented(kind: .pageTools))

        shell.dismiss(.menu)
        shell.performPendingMenuPresentation()
        XCTAssertTrue(shell.isPresented(kind: .pageTools))
    }

    // MARK: Reader document

    func testTheReaderDocumentEscapesThePagesTitleAndMetadata() {
        let article = ReaderArticle(
            title: "<script>alert(1)</script>",
            byline: "A & B",
            site: "example.com",
            html: "<p>正文</p>",
            textLength: 1200,
            imageCount: 0,
            lang: "zh\"><script>"
        )
        let html = ReaderDocument.html(
            for: article,
            style: ReaderStyle(fontSize: 18, theme: .auto, serif: false)
        )
        XCTAssertFalse(html.contains("<script>alert(1)</script>"))
        XCTAssertTrue(html.contains("&lt;script&gt;alert(1)&lt;/script&gt;"))
        XCTAssertTrue(html.contains("A &amp; B"))
        XCTAssertFalse(html.contains("lang=\"zh\"><script>"))
        XCTAssertTrue(html.contains("Content-Security-Policy"))
        XCTAssertTrue(html.contains("<p>正文</p>"))
    }

    func testReaderStyleIsClampedAndThemed() {
        let tiny = ReaderDocument.variables(for: ReaderStyle(fontSize: 2, theme: .dark, serif: true))
        XCTAssertTrue(tiny.contains("--size:14px"))
        XCTAssertTrue(tiny.contains("serif"))
        XCTAssertTrue(tiny.contains("color-scheme:dark"))
        let auto = ReaderDocument.variables(for: ReaderStyle(fontSize: 99, theme: .auto, serif: false))
        XCTAssertTrue(auto.contains("--size:30px"))
        XCTAssertTrue(auto.contains("prefers-color-scheme: dark"))
    }

    func testShortPagesAreNotOfferedAsArticles() {
        var article = ReaderArticle(title: "", byline: "", site: "", html: "", textLength: 40, imageCount: 0, lang: "")
        XCTAssertFalse(article.isReadable)
        article.textLength = 2000
        XCTAssertTrue(article.isReadable)
    }

    /// The extraction runs against a real document and returns the article,
    /// not the navigation and comment blocks around it.
    func testTheExtractionFindsTheArticleAndDropsItsSurroundings() async throws {
        let paragraph = String(repeating: "这是一段用于测试阅读模式的正文内容，包含逗号，也包含句号。", count: 4)
        let html = """
        <html><head><title>测试文章</title></head><body>
        <nav class="menu"><a href="/a">首页</a><a href="/b">频道</a></nav>
        <div class="article-content">
          <p>\(paragraph)</p><p>\(paragraph)</p><p>\(paragraph)</p>
          <img src="/pic.jpg" width="600"><script>window.bad = 1</script>
          <p onclick="steal()">最后一段<a href="javascript:alert(1)">坏链接</a><a href="/next">下一页</a></p>
        </div>
        <div class="comments"><p>评论一</p><a href="/u">用户</a></div>
        </body></html>
        """
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
        let delegate = LoadWaiter()
        webView.navigationDelegate = delegate
        webView.loadHTMLString(html, baseURL: URL(string: "https://news.example.com/story/1"))
        try await delegate.wait()

        let value = try await webView.evaluateJavaScript(ReaderModeScript.extraction, in: nil, contentWorld: .defaultClient)
        let json = try XCTUnwrap(value as? String)
        let article = try JSONDecoder().decode(ReaderArticle.self, from: Data(json.utf8))

        XCTAssertEqual(article.title, "测试文章")
        XCTAssertTrue(article.isReadable)
        XCTAssertTrue(article.html.contains("https://news.example.com/pic.jpg"))
        XCTAssertTrue(article.html.contains("https://news.example.com/next"))
        XCTAssertFalse(article.html.contains("javascript:"))
        XCTAssertFalse(article.html.contains("<script"))
        XCTAssertFalse(article.html.contains("onclick"))
        XCTAssertFalse(article.html.contains("频道"))
    }

    // MARK: Exports

    func testExportNamesAreSafeFileNames() {
        XCTAssertEqual(PageToolFiles.safeFileName("a/b:c?d"), "a-b-c-d")
        XCTAssertEqual(PageToolFiles.safeFileName("   "), "网页")
        XCTAssertEqual(PageToolFiles.safeFileName("..."), "网页")
        XCTAssertEqual(PageToolFiles.safeFileName(String(repeating: "长", count: 200)).count, 80)
    }

    func testAnExportReplacesThePreviousOne() throws {
        let first = try PageToolFiles.write(Data("one".utf8), name: "first", extension: "txt")
        let second = try PageToolFiles.write(Data("two".utf8), name: "second", extension: "txt")
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
        PageToolFiles.clear()
        XCTAssertFalse(FileManager.default.fileExists(atPath: second.path))
    }

    // MARK: Preferences

    func testAnOlderPreferencesDocumentPullsToRefresh() throws {
        let data = try JSONEncoder().encode(BrowserPreferences())
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "pullToRefreshEnabled")
        let old = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(BrowserPreferences.self, from: old)
        XCTAssertTrue(decoded.pullsToRefresh)
        XCTAssertEqual(decoded.webSecurity.trackingProtection, .standard)
        XCTAssertTrue(decoded.webSecurity.httpsFirstNavigation)
    }
}

/// Resumes once the web view finishes its navigation.
@MainActor
private final class LoadWaiter: NSObject, WKNavigationDelegate {
    private var continuation: CheckedContinuation<Void, Error>?
    private var finished = false

    func wait() async throws {
        if finished { return }
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            self.finished = true
            self.continuation?.resume()
            self.continuation = nil
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in
            self.finished = true
            self.continuation?.resume(throwing: error)
            self.continuation = nil
        }
    }
}
