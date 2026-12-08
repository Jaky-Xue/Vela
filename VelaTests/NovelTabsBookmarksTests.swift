//
//  NovelTabsBookmarksTests.swift
//  VelaTests
//
//  Regression tests for:
//    * Enhanced Novel Mode extraction, URL routing, HTML parsing & pagination
//    * Single-tab "不保留标签页" (`singleTabOnly`) enforcement
//    * Bookmark sorting persistence across folders and roots
//

import XCTest
import UIKit
@testable import Vela

@MainActor
final class NovelTabsBookmarksTests: XCTestCase {

    // MARK: - Novel Mode

    func testNovelPageModeResolutionAndLegacyCompatibility() {
        XCTAssertEqual(NovelPageMode.resolve(nil), .scroll)
        XCTAssertEqual(NovelPageMode.resolve("scroll"), .scroll)
        XCTAssertEqual(NovelPageMode.resolve("slide"), .slide)
        XCTAssertEqual(NovelPageMode.resolve("curl"), .curl)
        XCTAssertEqual(NovelPageMode.resolve("paged"), .slide)
        XCTAssertFalse(NovelPageMode.scroll.isPaged)
        XCTAssertTrue(NovelPageMode.slide.isPaged)
        XCTAssertTrue(NovelPageMode.curl.isPaged)
    }

    func testNovelURLRoutePreservesPrefixShiftsQueryAndDetectsSubpages() {
        XCTAssertEqual(
            NovelURLRoute.shifted("https://book.test/novel/chapter-12.html", by: 1),
            "https://book.test/novel/chapter-13.html"
        )
        XCTAssertEqual(
            NovelURLRoute.shifted("https://book.test/novel/chapter-12.html", by: -1),
            "https://book.test/novel/chapter-11.html"
        )
        XCTAssertEqual(
            NovelURLRoute.shifted("https://book.test/read.php?book=9&cid=42", by: 1),
            "https://book.test/read.php?book=9&cid=43"
        )

        XCTAssertTrue(
            NovelURLRoute.isSameChapterSubpage(
                "https://book.test/100/12345_2.html",
                of: "https://book.test/100/12345.html"
            )
        )
        XCTAssertTrue(
            NovelURLRoute.isSameChapterSubpage(
                "https://book.test/100/12345-3.html",
                of: "https://book.test/100/12345_2.html"
            )
        )
        XCTAssertTrue(
            NovelURLRoute.isSameChapterSubpage(
                "https://book.test/read?cid=12345&page=2",
                of: "https://book.test/read?cid=12345"
            )
        )
        XCTAssertFalse(
            NovelURLRoute.isSameChapterSubpage(
                "https://book.test/100/12346.html",
                of: "https://book.test/100/12345.html"
            )
        )
    }

    func testNovelModeServiceDecodesShortChapterAndReclassifiesSubpage() throws {
        let shortBody = "<p>夜风拂过石阶，灯火在远处的长廊里微微摇曳。他停下脚步，回头望向渐渐隐没在雨幕中的城门，心中忽然生出一阵久违的平静。这一夜比想象中还要漫长，却也终于有了新的起点，风声渐歇，星光穿过云层落了下来。</p>"
        let payload: [String: Any] = [
            "bookTitle": "长夜行",
            "author": "林舟",
            "chapterTitle": "第十二章 雨夜初霁",
            "contentHtml": shortBody,
            "previousUrl": "https://book.test/100/12344.html",
            "nextUrl": "https://book.test/100/12345_2.html",
            "nextPageUrl": "",
            "tocUrl": "https://book.test/100/"
        ]
        let data = try JSONSerialization.data(withJSONObject: payload)
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        let extraction = NovelModeService.decode(json, url: "https://book.test/100/12345.html")
        XCTAssertNotNil(extraction)
        XCTAssertEqual(extraction?.nextPageUrl, "https://book.test/100/12345_2.html")
        XCTAssertEqual(extraction?.nextUrl, "")
        XCTAssertEqual(extraction?.bookTitle, "长夜行")
    }

    func testNovelContentParserAndPaginatorSplitMultiPageChapterCleanly() {
        let repeatedHtml = "<p>第一章 启程</p>" + (1...45).map { idx in
            "<p>第\(idx)段：清晨的薄雾尚未散去，远山在微光中勾勒出柔和的轮廓，&ldquo;旅程&rdquo;才刚刚开始&#x3002;风吹过林梢，带来松针与泥土的气息 &amp; 远方钟声。</p>"
        }.joined()

        let paragraphs = NovelContentParser.paragraphs(from: repeatedHtml, chapterTitle: "第一章 启程")
        XCTAssertEqual(paragraphs.count, 45)
        XCTAssertTrue(paragraphs.first?.contains("“旅程”才刚刚开始。") == true)
        XCTAssertTrue(paragraphs.first?.contains("& 远方钟声") == true)

        let chapter = NovelChapter(
            bookId: "book-1",
            index: 0,
            url: "https://book.test/100/1.html",
            title: "第一章 启程",
            contentHtml: repeatedHtml,
            previousUrl: "",
            nextUrl: "https://book.test/100/2.html"
        )
        let style = NovelTypographyStyle(fontSize: 19, isDark: false)
        let pages = NovelPaginator.paginate(
            chapter: chapter,
            contentSize: CGSize(width: 340, height: 560),
            style: style
        )
        XCTAssertGreaterThan(pages.count, 2, "Long chapter should paginate across multiple screens")
        XCTAssertEqual(pages.first?.pageIndex, 0)
        XCTAssertEqual(pages.last?.pageIndex, pages.count - 1)
        XCTAssertEqual(pages.first?.progressFraction ?? -1, 0, accuracy: 0.001)
        XCTAssertEqual(pages.last?.progressFraction ?? -1, 1, accuracy: 0.001)
        XCTAssertEqual(NovelPaginator.pageIndex(forProgress: 0, totalPages: pages.count), 0)
        XCTAssertEqual(NovelPaginator.pageIndex(forProgress: 1, totalPages: pages.count), pages.count - 1)
    }

    // MARK: - Single-Tab Retention ("不保留标签页")

    func testSingleTabRetentionDestroysPreviousTabsAndKeepsCountOne() throws {
        let harness = try BrowserHarness()
        let manager = harness.tabManager
        manager.persistsSession = false
        manager.singleTabOnly = false

        // Start with the harness's initial tab + 3 distinct page tabs, then enable single-tab retention.
        let initialTab = try XCTUnwrap(manager.tabs.first)
        let tabA = manager.openTab(url: URL(string: "https://example.test/page-a")!, privacyMode: .regular)
        let tabB = manager.openTab(url: URL(string: "https://example.test/page-b")!, privacyMode: .regular)
        let tabC = manager.openTab(url: URL(string: "https://example.test/page-c")!, privacyMode: .regular)
        XCTAssertEqual(manager.tabs.count, 4)

        var closedIds: [String] = []
        manager.onWillCloseTab = { closedIds.append($0.id) }

        manager.singleTabOnly = true
        manager.enforceSingleTabRetention()

        XCTAssertEqual(manager.tabs.count, 1)
        XCTAssertEqual(manager.activeTabId, tabC.id)
        XCTAssertEqual(Set(closedIds), Set([initialTab.id, tabA.id, tabB.id]))
        XCTAssertEqual(manager.displayedTabCount(privacyMode: .regular), 1)
        XCTAssertEqual(manager.displayedTabCount(privacyMode: .private), 0)
        XCTAssertLessThanOrEqual(manager.liveWebViewCount, 1)

        // Opening a new page destroys the previous one immediately.
        let tabD = manager.openTab(
            url: URL(string: "https://example.test/page-2")!,
            privacyMode: .regular,
            activate: false
        )
        XCTAssertEqual(manager.tabs.count, 1)
        XCTAssertEqual(manager.activeTabId, tabD.id)
        XCTAssertTrue(closedIds.contains(tabC.id))
        XCTAssertEqual(manager.displayedTabCount(privacyMode: .regular), 1)

        // Creating a home tab also replaces the previous page.
        let tabE = manager.createTab(privacyMode: .regular)
        XCTAssertEqual(manager.tabs.count, 1)
        XCTAssertEqual(manager.activeTabId, tabE.id)
        XCTAssertTrue(closedIds.contains(tabD.id))
        XCTAssertEqual(manager.displayedTabCount(privacyMode: .regular), 1)

        manager.closeTab(id: tabE.id)
    }

    // MARK: - Bookmark Sorting

    func testBookmarkSortChildrenPersistsAcrossReload() throws {
        let database = try SQLiteDatabase(path: ":memory:")
        for statement in BrowserSchema.creationStatements {
            try database.execute(statement)
        }
        let repo = BookmarkRepository(database: database)
        let service = BookmarkService(repository: repo)
        service.reload()

        let rootId = try XCTUnwrap(service.toolbarRootNodeId)
        let folder = try XCTUnwrap(service.addFolder(title: "阅读清单", parentNodeId: rootId))
        let b1 = try XCTUnwrap(service.addBookmark(url: "https://zeta.test", title: "Zeta", parentNodeId: rootId))
        let b2 = try XCTUnwrap(service.addBookmark(url: "https://alpha.test", title: "Alpha", parentNodeId: rootId))
        let b3 = try XCTUnwrap(service.addBookmark(url: "https://mid.test", title: "Mid", parentNodeId: rootId))

        // Sort A → Z: folders come first, then Alpha, Mid, Zeta.
        service.sortChildren(of: rootId, by: .nameAscending)
        XCTAssertEqual(
            service.children(of: rootId).map(\.node.id),
            [folder.id, b2.id, b3.id, b1.id]
        )

        // Reload from SQLite to confirm persistence.
        let reloaded = BookmarkService(repository: repo)
        reloaded.reload()
        XCTAssertEqual(
            reloaded.children(of: rootId).map(\.node.id),
            [folder.id, b2.id, b3.id, b1.id]
        )

        // Sort Z → A via root scope (parentNodeId == nil): folders still first, then Zeta, Mid, Alpha.
        reloaded.sortChildren(of: nil, by: .nameDescending)
        XCTAssertEqual(
            reloaded.children(of: rootId).map(\.node.id),
            [folder.id, b1.id, b3.id, b2.id]
        )
    }
}
