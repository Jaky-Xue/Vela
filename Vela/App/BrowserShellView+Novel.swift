import SwiftUI
import UIKit
import WebKit

extension BrowserShellView {
    /// The reader's arrival: the shell's one ceremonial moment. It rises from
    /// just under the page's own size and fades in, while the command bar
    /// leaves on the same curve. Reduce Motion keeps the fade alone.
    var novelLayerTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .opacity
                .combined(with: .scale(scale: 0.97, anchor: .center))
                .combined(with: .offset(y: 14)),
            removal: .opacity
                .combined(with: .scale(scale: 1.006, anchor: .center))
        )
    }

    /// The novel reader layer.
    ///
    /// Kept out of the root modifier chain: that chain is already at the type
    /// checker's budget, and the reader's closures are large.
    @ViewBuilder
    var novelReaderLayer: some View {
        if let session = novelSession {
            swipeBackTransformed(
                NovelReaderView(
                    book: session.book,
                    initialChapter: session.chapter,
                    runtime: session.runtime,
                    isPrivateSession: session.isPrivateSession,
                    sessionGeneration: session.sessionGeneration,
                    onClose: {
                        if session.isCurrent(in: novelSession) {
                            closeNovelSession()
                        }
                    },
                    onOpenInBrowser: { url in
                        guard session.isCurrent(in: novelSession) else { return }
                        closeNovelSession()
                        openInBrowser(url, for: session)
                    }
                ),
                for: .novelReader
            )
            .transition(novelLayerTransition)
            .zIndex(40)
        }
    }

    /// Closes a reader or shelf left behind by an earlier private generation.
    ///
    /// A regular reader always answers false, so a private session's begin/end
    /// never dismisses it.
    func handlePrivateNovelGeneration(_ generation: Int) {
        if bookshelfIsPrivate, bookshelfGeneration != generation {
            shell.dismiss(kind: .bookshelf)
        }
        guard let session = novelSession, session.shouldClose(for: generation) else { return }
        session.runtime.cancel()
        novelSession = nil
    }

    // MARK: - Novel mode

    /// Extracts the page as a novel chapter and opens it on the shelf.
    ///
    /// A page that does not yield a chapter is reported rather than silently
    /// ignored: the user pressed a button and is owed an answer. Extraction
    /// runs on the live web view, so the chapter it opens is the page that is
    /// actually on screen.
    func activateNovelMode() {
        guard NovelModeService.isLikelyNovel(activeTab?.url ?? ""),
              let tab = activeTab, !tab.isHome,
              let webView = tabManager.webView(for: tab.id) else {
            novelNotice = String(localized: "这个页面看起来不是小说章节。打开一本小说的正文页后再试。", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
            return
        }

        // Bind the shelf to the tab's session before extraction starts: the
        // private service belongs to this private session, and the reader
        // must keep using it even if the environment later drops its reference.
        let isPrivate = tab.privacyMode == .private
        let generation = env.privateNovelSessionGeneration
        let identity = TabDocumentIdentity(tab: tab)

        Task { @MainActor in
            guard let library = await env.novelLibrary(privateMode: isPrivate) else {
                novelNotice = String(localized: "私密模式下无法创建独立的小说存储。", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
                return
            }
            let chapterURL = tab.url
            var extraction: NovelExtraction?
            for delay in [0, 150, 250, 400, 650] {
                if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
                guard !Task.isCancelled, identity.matches(activeTab),
                      !isPrivate || generation == env.privateNovelSessionGeneration else { return }
                extraction = await NovelModeService.extract(from: webView, url: chapterURL)
                if extraction != nil { break }
            }
            guard !Task.isCancelled, identity.matches(activeTab),
                  !isPrivate || generation == env.privateNovelSessionGeneration else { return }
            guard var extraction else {
                novelNotice = String(localized: "没能从这一页提取出正文。它可能不是章节页，或正文由脚本动态加载。", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
                return
            }
            if !extraction.nextPageUrl.isEmpty {
                let dataStore = NovelLoaderDataStore.resolve(
                    isPrivateSession: isPrivate,
                    privateStore: env.webCoordinator.privateWebsiteDataStore()
                )
                let stitcher = NovelChapterLoader()
                extraction = await stitcher.stitchSubpages(startingWith: extraction, dataStore: dataStore)
                guard !Task.isCancelled, identity.matches(activeTab),
                      !isPrivate || generation == env.privateNovelSessionGeneration else { return }
            }
            guard let opened = library.open(extraction) else {
                novelNotice = String(localized: "这一章无法加入书架，请稍后再试。", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
                return
            }
            openNovel(
                opened.book,
                chapter: opened.chapter,
                sourceTabId: tab.id,
                library: library,
                isPrivateSession: isPrivate,
                sessionGeneration: generation
            )
        }
    }

    func openNovel(
        _ book: NovelBook,
        chapter: NovelChapter?,
        sourceTabId: String,
        library: NovelLibraryService,
        isPrivateSession: Bool,
        sessionGeneration: Int
    ) {
        // A late open from an ended private session must not resurrect a
        // reader into the session that replaced it.
        guard !isPrivateSession || sessionGeneration == env.privateNovelSessionGeneration else { return }
        novelSession = NovelSession(
            book: book,
            chapter: chapter,
            sourceTabId: sourceTabId,
            isPrivateSession: isPrivateSession,
            sessionGeneration: sessionGeneration,
            library: library
        )
    }

    /// Opens the shelf for the active tab's session.
    ///
    /// The library is captured now so a tab switch behind the sheet cannot
    /// swap the database under it, and a private shelf never falls back to the
    /// regular one when its in-memory database cannot be created.
    func openBookshelf() {
        let isPrivate = activeTab?.privacyMode == .private
        let generation = env.privateNovelSessionGeneration
        let sourceTabId = activeTab?.id ?? ""
        Task { @MainActor in
            guard let library = await env.novelLibrary(privateMode: isPrivate) else {
                novelNotice = String(localized: "私密模式下无法创建独立的小说存储。", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
                return
            }
            guard !isPrivate || generation == env.privateNovelSessionGeneration else { return }
            shell.present(.bookshelf(BookshelfContext(
                library: library,
                isPrivate: isPrivate,
                generation: generation,
                sourceTabId: sourceTabId
            )))
        }
    }

    /// Opens a chapter in the browser on behalf of a novel session.
    ///
    /// The target is decided from the session, not from whatever tab happens
    /// to be active: a private reader may only use its own live private source
    /// tab or a new private tab. A stale private session is refused. The
    /// regular path keeps the previous behaviour exactly.
    func openInBrowser(_ url: URL, for session: NovelSession) {
        let target = NovelBrowserRouting.target(
            isPrivateSession: session.isPrivateSession,
            sessionGeneration: session.sessionGeneration,
            currentGeneration: env.privateNovelSessionGeneration,
            sourceTabId: session.sourceTabId,
            tabs: tabManager.tabs.map { (id: $0.id, privacyMode: $0.privacyMode) },
            activeTabId: activeTab?.id
        )
        switch target {
        case .refuse:
            return
        case let .existingTab(id):
            guard let tab = tabManager.tab(id: id) else { return }
            // Issue the request before activation: activating a cold tab would
            // otherwise fetch its old URL first, only for this load to replace it.
            navigate(to: url, in: tab)
            tabManager.activateTab(id: tab.id)
        case .newPrivateTab:
            tabManager.openTab(url: url, privacyMode: .private, openSource: .user)
        case let .activeTab(id):
            guard let tab = tabManager.tab(id: id) else { return }
            navigate(to: url, in: tab)
        case .newRegularTab:
            let tab = tabManager.createTab(openSource: .user)
            navigate(to: url, in: tab)
        }
    }

    /// Runs the failed navigation again.
    ///
    /// Deliberately not `reloadActiveTab`: a tab showing the error surface may
    /// have no committed document at all, in which case `reload()` is a no-op on
    /// its web view and the button would appear to do nothing. `TabManager.reload`
    /// decides between re-requesting and re-displaying; this only has to say
    /// which tab.
    func retry(_ tab: BrowserTabState) {
        _ = tabManager.reload(tab: tab)
    }
}
