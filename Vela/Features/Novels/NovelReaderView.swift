//
//  NovelReaderView.swift
//  Vela
//
//  The novel reading surface supporting three reading modes:
//    * 上下滚动 (continuous scroll with automatic seamless chapter appending)
//    * 平移翻页 (full-screen horizontal slide pagination)
//    * 仿真翻页 (full-screen realistic 3D book page curl)
//
//  Entering novel mode immediately preloads the next several chapters in the
//  background so reaching the end of any chapter flows seamlessly into the next
//  chapter without needing a manual "next chapter" tap.
//

import SwiftUI
import UIKit
import WebKit

struct NovelReaderView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase

    var onClose: () -> Void
    var onOpenInBrowser: (URL) -> Void

    private let runtime: NovelReaderRuntime
    private var library: NovelLibraryService? { runtime.library }
    private let isPrivateSession: Bool
    private let sessionGeneration: Int

    /// Number of upcoming chapters automatically preloaded in the background.
    private static let preloadAheadCount = 3

    @State private var currentBook: NovelBook
    @State private var chapter: NovelChapter?
    /// Continuous chapter list shown in scroll mode so chapters append seamlessly.
    @State private var streamChapters: [NovelChapter] = []
    @State private var isLoading = false
    @State private var isAppendingNext = false
    @State private var statusMessage: String?
    @State private var progress: Double = 0
    @State private var currentPageSummary: String?
    @State private var progressBox: NovelProgressBox
    @State private var lastSavedAt = Date.distantPast
    @State private var fontSize: Double = 19
    @State private var appearance: NovelReadingAppearance = .system
    @State private var pageMode: NovelPageMode = .scroll
    @State private var tocEntries: [NovelTOCEntry] = []
    @State private var isLoadingTOC = false
    @State private var preloadTask: Task<Void, Never>?
    @State private var preloadTargetURL: String?
    @State private var preloadVersion = 0
    @State private var navigationNonce = 0
    @State private var chapterAliases: [String: String] = [:]
    @State private var showTOC = false
    @State private var chromeVisible = false

    init(
        book: NovelBook,
        initialChapter: NovelChapter?,
        runtime: NovelReaderRuntime,
        isPrivateSession: Bool,
        sessionGeneration: Int,
        onClose: @escaping () -> Void,
        onOpenInBrowser: @escaping (URL) -> Void
    ) {
        self.runtime = runtime
        self.isPrivateSession = isPrivateSession
        self.sessionGeneration = sessionGeneration
        self.onClose = onClose
        self.onOpenInBrowser = onOpenInBrowser
        _currentBook = State(initialValue: book)
        _chapter = State(initialValue: initialChapter)
        _streamChapters = State(initialValue: initialChapter.map { [$0] } ?? [])
        _progress = State(initialValue: book.progress)
        _progressBox = State(initialValue: NovelProgressBox(book.progress))
    }

    var body: some View {
        ZStack {
            AmbientBackgroundView()

            Group {
                if let chapter {
                    if pageMode.isPaged {
                        NovelPagedReaderView(
                            mode: pageMode,
                            bookTitle: currentBook.title,
                            chapter: chapter,
                            initialProgress: progressBox.value,
                            fontSize: CGFloat(fontSize),
                            isDark: resolvedScheme == .dark,
                            navigationNonce: navigationNonce,
                            preloadVersion: preloadVersion,
                            resolveAdjacentChapter: { current, offset in
                                cachedAdjacentChapter(from: current, offset: offset)
                            },
                            requestChapterLoad: { from, offset in
                                Task { @MainActor in
                                    await loadAdjacentFromPaged(from: from, offset: offset)
                                }
                            },
                            onChapterActivated: { newChapter, newProgress, pageIndex, totalPages in
                                handleSeamlessChapterActivation(
                                    newChapter,
                                    progress: newProgress,
                                    pageIndex: pageIndex,
                                    totalPages: totalPages
                                )
                            },
                            onPageChanged: { fraction, pageIndex, totalPages in
                                currentPageSummary = "\(pageIndex + 1)/\(max(1, totalPages))页"
                                handleProgress(fraction)
                            },
                            onCenterTap: toggleChrome
                        )
                        // Recreate UIPageViewController cleanly when switching
                        // between slide (.scroll) and curl (.pageCurl).
                        .id(pageMode)
                    } else {
                        NovelScrollReaderView(
                            chapters: streamChapters.isEmpty ? [chapter] : streamChapters,
                            fontSize: fontSize,
                            isDark: resolvedScheme == .dark,
                            hasMoreChapters: neighborTarget(from: streamChapters.last ?? chapter, offset: 1) != nil,
                            isAppendingNext: isAppendingNext,
                            onChapterVisible: { visibleChapter in
                                handleScrolledChapterVisible(visibleChapter)
                            },
                            onNearBottom: {
                                Task { @MainActor in
                                    await appendNextChapterToStream()
                                }
                            },
                            onProgressChanged: handleProgress,
                            onCenterTap: toggleChrome
                        )
                    }
                } else if isLoading {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("正在载入章节…")
                            .font(.footnote)
                            .foregroundStyle(palette.secondaryText)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    EmptyState(
                        systemImage: "book.closed",
                        title: String(localized: "无法打开这一章", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                        message: statusMessage ?? String(localized: "这一页没有正文。", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                        actionTitle: String(localized: "在浏览器中打开", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                        action: openCurrentInBrowser
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea()
        }
        .overlay(alignment: .top) {
            if chromeVisible {
                headerInGlassContainer
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .overlay(alignment: .bottom) {
            if chromeVisible {
                bottomBarInGlassContainer
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(BrowserMotion.chrome(reduceMotion), value: chromeVisible)
        .task { await prepare() }
        .onDisappear {
            saveNow()
            cancelPreload()
            runtime.cancel()
        }
        .onChange(of: env.privateNovelSessionGeneration) { _, generation in
            guard isPrivateSession, sessionGeneration != generation else { return }
            cancelPreload()
            runtime.cancel()
            onClose()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { saveNow() }
        }
        .onChange(of: pageMode) { _, newMode in
            if !newMode.isPaged {
                currentPageSummary = nil
                if let current = chapter {
                    streamChapters = [current]
                }
            } else {
                navigationNonce &+= 1
            }
        }
        .alert(
            "无法载入章节",
            isPresented: Binding(
                get: { statusMessage != nil && chapter != nil },
                set: { if !$0 { statusMessage = nil } }
            )
        ) {
            Button("好") { statusMessage = nil }
        } message: {
            Text(statusMessage ?? "")
        }
        .onChange(of: showTOC) { _, shown in
            if shown {
                Task { await loadTOCIfNeeded(force: true) }
            }
        }
        .sheet(isPresented: $showTOC) {
            NovelTOCSheet(
                entries: $tocEntries,
                currentUrl: chapter?.url ?? "",
                isLoading: $isLoadingTOC,
                onSelect: { entry in
                    showTOC = false
                    let index = tocEntries.firstIndex(where: { $0.url == entry.url }) ?? 0
                    Task { @MainActor in
                        await load(url: entry.url, index: index)
                    }
                },
                onRefresh: {
                    Task { @MainActor in
                        await loadTOCIfNeeded(force: true)
                    }
                },
                onClose: { showTOC = false }
            )
            .environment(env)
            .browserAmbientSheet()
        }
    }

    // MARK: - Chrome

    private var header: some View {
        HStack(spacing: BrowserSpacing.compact) {
            Button {
                close()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(ChromeButtonStyle())
            .foregroundStyle(palette.primaryText)
            .accessibilityLabel("关闭小说模式")

            VStack(alignment: .leading, spacing: 1) {
                Text(currentBook.title.isEmpty ? String(localized: "小说", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : currentBook.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(1)
                Text(chapter?.title ?? String(localized: "正在载入…", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale))
                    .font(.caption2)
                    .foregroundStyle(palette.secondaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            Text(progressSummary)
                .font(.system(size: 10, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(palette.secondaryText)
                .accessibilityHidden(true)

            if isLoading {
                ProgressView()
                    .controlSize(.small)
            }

            Menu {
                Section("字号") {
                    ForEach([16.0, 19.0, 22.0, 25.0], id: \.self) { size in
                        Button {
                            setFontSize(size)
                        } label: {
                            if abs(fontSize - size) < 0.1 {
                                Label(sizeLabel(size), systemImage: "checkmark")
                            } else {
                                Text(sizeLabel(size))
                            }
                        }
                    }
                }
                Section("外观") {
                    ForEach(NovelReadingAppearance.allCases) { option in
                        Button {
                            appearance = option
                            env.settings.update { $0.readerAppearance = option.rawValue }
                        } label: {
                            if appearance == option {
                                Label(option.displayName, systemImage: "checkmark")
                            } else {
                                Text(option.displayName)
                            }
                        }
                    }
                }
                Section("翻页方式") {
                    ForEach(NovelPageMode.allCases) { option in
                        Button {
                            pageMode = option
                            env.settings.update { $0.novelPageMode = option.rawValue }
                        } label: {
                            if pageMode == option {
                                Label(option.displayName, systemImage: "checkmark")
                            } else {
                                Label(option.displayName, systemImage: option.symbolName)
                            }
                        }
                    }
                }
                Divider()
                Button("在浏览器中打开本章", systemImage: "safari") {
                    openCurrentInBrowser()
                }
                .disabled(currentBook.currentChapterUrl.isEmpty)
            } label: {
                Image(systemName: "textformat.size")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .foregroundStyle(palette.primaryText)
            .accessibilityLabel("阅读设置")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .browserFloatingChrome(
            radius: BrowserRadius.card,
            material: .regularMaterial,
            tintStrength: 0.45,
            elevation: .card
        )
        .padding(.horizontal, BrowserChrome.sideInset)
        .padding(.top, 6)
    }

    @ViewBuilder
    private var headerInGlassContainer: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: BrowserChrome.barGap) {
                header
            }
        } else {
            header
        }
    }

    @ViewBuilder
    private var bottomBarInGlassContainer: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: BrowserChrome.barGap) {
                bottomBar
            }
        } else {
            bottomBar
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 0) {
            NovelReadingProgressBar(progress: progress)
                .padding(.horizontal, 12)
                .padding(.top, 6)

            HStack(spacing: BrowserSpacing.compact) {
                Button {
                    goPrevious()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                        Text("上一章")
                    }
                    .font(.system(size: 13, weight: .medium))
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .contentShape(Rectangle())
                }
                .disabled(resolvedPreviousUrl.isEmpty || isLoading)

                Button {
                    showTOC = true
                } label: {
                    Text("目录")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.primaryText)
                        .frame(minWidth: 52, minHeight: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("目录")

                Button {
                    goNext()
                } label: {
                    HStack(spacing: 4) {
                        Text("下一章")
                        Image(systemName: "chevron.right")
                    }
                    .font(.system(size: 13, weight: .medium))
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .contentShape(Rectangle())
                }
                .disabled(resolvedNextUrl.isEmpty || isLoading)
            }
            .foregroundStyle(palette.primaryText)
            .buttonStyle(ChromeButtonStyle())
            .padding(.horizontal, 10)
            .frame(height: 44)
        }
        .browserFloatingChrome(
            radius: BrowserRadius.card,
            material: .regularMaterial,
            tintStrength: 0.45,
            elevation: .card
        )
        .padding(.horizontal, BrowserChrome.sideInset)
        .padding(.bottom, 2)
    }

    // MARK: - Loading & multi-chapter preloading

    private var isSessionCurrent: Bool {
        !isPrivateSession || sessionGeneration == env.privateNovelSessionGeneration
    }

    private var loaderDataStore: WKWebsiteDataStore {
        NovelLoaderDataStore.resolve(
            isPrivateSession: isPrivateSession,
            privateStore: env.webCoordinator.privateWebsiteDataStore()
        )
    }

    private func prepare() async {
        guard isSessionCurrent, let library else { return }
        if let stored = env.settings.preferences.readerFontSize, stored >= 12, stored <= 40 {
            fontSize = stored
        }
        if let raw = env.settings.preferences.readerAppearance,
           let stored = NovelReadingAppearance(rawValue: raw) {
            appearance = stored
        }
        pageMode = NovelPageMode.resolve(env.settings.preferences.novelPageMode)
        tocEntries = library.tocEntries(bookId: currentBook.id)

        if let existing = chapter {
            streamChapters = [existing]
            progress = currentBook.progress
            progressBox.value = currentBook.progress
            saveNow()
        } else if let cached = library.cachedChapter(book: currentBook) {
            chapter = cached
            streamChapters = [cached]
            progress = currentBook.progress
            progressBox.value = currentBook.progress
            saveNow()
        } else {
            await load(
                url: currentBook.currentChapterUrl,
                index: currentBook.chapterIndex,
                restoring: currentBook.progress
            )
        }

        // Immediately start preloading the next several chapters so reaching
        // chapter end transitions seamlessly without waiting.
        if let current = chapter {
            scheduleAheadPreload(from: current)
        }
        await loadTOCIfNeeded()
    }

    private func loadTOCIfNeeded(force: Bool = false) async {
        guard isSessionCurrent, let library else { return }
        if force {
            tocEntries = library.tocEntries(bookId: currentBook.id)
        }
        guard force || tocEntries.isEmpty, !isLoadingTOC else { return }

        let chapterURL = chapter?.url ?? currentBook.currentChapterUrl
        var source = library.tocSource(bookId: currentBook.id) ?? ""
        if source.isEmpty, let derived = NovelURLRoute.catalogURL(for: chapterURL) {
            source = derived
            library.saveTOCSource(bookId: currentBook.id, url: derived)
        }
        guard !source.isEmpty else { return }

        isLoadingTOC = true
        defer { isLoadingTOC = false }
        let dataStore = loaderDataStore
        var result = await runtime.tocLoader.load(urlString: source, dataStore: dataStore)
        guard isSessionCurrent, runtime.library != nil, !Task.isCancelled else { return }
        if result == nil || result?.isEmpty == true,
           let derived = NovelURLRoute.catalogURL(for: chapterURL),
           derived != source {
            result = await runtime.tocLoader.load(urlString: derived, dataStore: dataStore)
            guard isSessionCurrent, runtime.library != nil, !Task.isCancelled else { return }
            if let entries = result, !entries.isEmpty {
                library.saveTOCSource(bookId: currentBook.id, url: derived)
            }
        }

        if let entries = result, !entries.isEmpty {
            let merged = NovelModeService.mergeTOC(tocEntries, with: entries)
            if merged != tocEntries {
                tocEntries = merged
                library.saveTOC(bookId: currentBook.id, entries: merged)
            }
            if let current = chapter {
                scheduleAheadPreload(from: current)
            }
        }
    }

    private func load(url: String, index: Int, restoring: Double = 0) async {
        guard isSessionCurrent, let library else { return }
        guard !isLoading, !url.isEmpty else { return }

        if let cached = cachedChapter(for: url) {
            applyLoadedChapter(cached, restoring: restoring)
            return
        }

        isLoading = true
        statusMessage = nil
        let dataStore = loaderDataStore
        let extraction = await runtime.chapterLoader.load(urlString: url, dataStore: dataStore)
        isLoading = false
        guard isSessionCurrent, runtime.library != nil, !Task.isCancelled else { return }

        guard let extraction else {
            statusMessage = "网络或页面结构让这一章无法载入。"
            withAnimation(BrowserMotion.chrome(reduceMotion)) { chromeVisible = true }
            return
        }

        if extraction.chapterUrl != url {
            chapterAliases[url] = extraction.chapterUrl
        }
        let stored = library.store(extraction, bookId: currentBook.id, index: max(index, 0))
            ?? NovelChapter(
                bookId: currentBook.id,
                index: max(index, 0),
                url: extraction.chapterUrl,
                title: extraction.chapterTitle,
                contentHtml: extraction.contentHtml,
                previousUrl: extraction.previousUrl,
                nextUrl: extraction.nextUrl
            )

        applyLoadedChapter(stored, restoring: restoring)
    }

    private func applyLoadedChapter(_ stored: NovelChapter, restoring: Double) {
        progress = restoring
        progressBox.value = restoring
        chapter = stored
        streamChapters = [stored]
        navigationNonce &+= 1
        currentBook.currentChapterUrl = stored.url
        currentBook.currentChapterTitle = stored.title
        currentBook.chapterIndex = stored.index
        saveNow()
        scheduleAheadPreload(from: stored)
    }

    // MARK: - Seamless chapter transitions

    /// Synchronous cache lookup for an adjacent chapter, used by both paged
    /// modes (平移 & 仿真) and scroll stream appending.
    private func cachedAdjacentChapter(from source: NovelChapter, offset: Int) -> NovelChapter? {
        guard let target = neighborTarget(from: source, offset: offset) else { return nil }
        return cachedChapter(for: target.url)
    }

    private func cachedChapter(for url: String) -> NovelChapter? {
        guard let library, !url.isEmpty else { return nil }
        let resolvedUrl = chapterAliases[url] ?? url
        return library.chapter(bookId: currentBook.id, url: resolvedUrl)
    }

    /// Called when the user flips past the first/last page of a chapter in
    /// Slide or Page-Curl mode and crosses seamlessly into the adjacent chapter.
    private func handleSeamlessChapterActivation(
        _ newChapter: NovelChapter,
        progress newProgress: Double,
        pageIndex: Int,
        totalPages: Int
    ) {
        guard isSessionCurrent else { return }
        chapter = newChapter
        currentPageSummary = "\(pageIndex + 1)/\(max(1, totalPages))页"
        progress = newProgress
        progressBox.value = newProgress
        currentBook.currentChapterUrl = newChapter.url
        currentBook.currentChapterTitle = newChapter.title
        currentBook.chapterIndex = newChapter.index
        saveNow()
        scheduleAheadPreload(from: newChapter)
    }

    /// Fallback when the user flips faster than background preload finished in
    /// paged mode: loads the target chapter immediately and lands cleanly on it.
    private func loadAdjacentFromPaged(from source: NovelChapter, offset: Int) async {
        guard isSessionCurrent, !isLoading,
              let target = neighborTarget(from: source, offset: offset) else { return }
        await load(url: target.url, index: target.index, restoring: offset > 0 ? 0 : 1)
    }

    /// Called in scroll mode when scrolling crosses into another chapter section.
    private func handleScrolledChapterVisible(_ visible: NovelChapter) {
        guard isSessionCurrent, chapter?.url != visible.url else { return }
        chapter = visible
        currentBook.currentChapterUrl = visible.url
        currentBook.currentChapterTitle = visible.title
        currentBook.chapterIndex = visible.index
        saveNow()
        scheduleAheadPreload(from: visible)
    }

    /// Appends the next chapter seamlessly onto the bottom of `streamChapters`
    /// in continuous scroll mode.
    private func appendNextChapterToStream() async {
        guard isSessionCurrent, !isAppendingNext, let library,
              let tail = streamChapters.last ?? chapter,
              let target = neighborTarget(from: tail, offset: 1) else { return }

        // Prevent duplicate chapters in the stream.
        if streamChapters.contains(where: { $0.url == target.url || $0.url == chapterAliases[target.url] }) {
            return
        }

        if let cached = cachedChapter(for: target.url) {
            if !streamChapters.contains(where: { $0.url == cached.url }) {
                streamChapters.append(cached)
            }
            scheduleAheadPreload(from: cached)
            return
        }

        isAppendingNext = true
        defer { isAppendingNext = false }

        let dataStore = loaderDataStore
        let extraction = await runtime.chapterLoader.load(urlString: target.url, dataStore: dataStore)
        guard isSessionCurrent, runtime.library != nil, !Task.isCancelled,
              let extraction else { return }

        if extraction.chapterUrl != target.url {
            chapterAliases[target.url] = extraction.chapterUrl
        }
        let stored = library.store(extraction, bookId: currentBook.id, index: target.index)
            ?? NovelChapter(
                bookId: currentBook.id,
                index: target.index,
                url: extraction.chapterUrl,
                title: extraction.chapterTitle,
                contentHtml: extraction.contentHtml,
                previousUrl: extraction.previousUrl,
                nextUrl: extraction.nextUrl
            )
        if !streamChapters.contains(where: { $0.url == stored.url }) {
            streamChapters.append(stored)
        }
        preloadVersion &+= 1
        scheduleAheadPreload(from: stored)
    }

    /// Preloads the next `preloadAheadCount` chapters sequentially in the
    /// background so reading across chapter boundaries stays instant.
    private func scheduleAheadPreload(from anchor: NovelChapter) {
        guard isSessionCurrent, let library else { return }
        if preloadTargetURL == anchor.url, preloadTask != nil { return }

        cancelPreload()
        preloadTargetURL = anchor.url
        let bookId = currentBook.id
        let dataStore = loaderDataStore

        preloadTask = Task { @MainActor [weak runtime] in
            guard let runtime else { return }
            var cursor = anchor
            var visited: Set<String> = [anchor.url]

            for _ in 0..<Self.preloadAheadCount {
                guard !Task.isCancelled, self.isSessionCurrent,
                      runtime.library != nil, self.currentBook.id == bookId else { return }
                guard let target = self.neighborTarget(from: cursor, offset: 1),
                      visited.insert(target.url).inserted else { break }

                if let cached = self.cachedChapter(for: target.url) {
                    cursor = cached
                    visited.insert(cached.url)
                    continue
                }

                guard let extraction = await runtime.adjacentChapterLoader.load(
                    urlString: target.url,
                    dataStore: dataStore
                ), !Task.isCancelled else {
                    break
                }

                guard self.isSessionCurrent, runtime.library != nil,
                      self.currentBook.id == bookId else { return }

                if extraction.chapterUrl != target.url {
                    self.chapterAliases[target.url] = extraction.chapterUrl
                }
                let stored = library.store(extraction, bookId: bookId, index: target.index)
                    ?? NovelChapter(
                        bookId: bookId,
                        index: target.index,
                        url: extraction.chapterUrl,
                        title: extraction.chapterTitle,
                        contentHtml: extraction.contentHtml,
                        previousUrl: extraction.previousUrl,
                        nextUrl: extraction.nextUrl
                    )
                visited.insert(stored.url)
                self.preloadVersion &+= 1
                cursor = stored
            }
            self.preloadTask = nil
            self.preloadTargetURL = nil
        }
    }

    private func cancelPreload() {
        preloadTask?.cancel()
        preloadTask = nil
        preloadTargetURL = nil
        runtime.adjacentChapterLoader.cancel()
    }

    // MARK: - Navigation

    private func neighborTarget(from source: NovelChapter?, offset: Int) -> (url: String, index: Int)? {
        guard let source else { return nil }
        let linked = offset > 0 ? source.nextUrl : source.previousUrl
        let derived = NovelURLRoute.shifted(source.url, by: offset)
        let index = max(0, source.index + offset)
        if !linked.isEmpty, linked != derived, linked != source.url {
            return (linked, index)
        }
        if let neighbor = library?.tocNeighbor(
            bookId: currentBook.id,
            url: source.url,
            offset: offset
        ) {
            return (neighbor.entry.url, neighbor.index)
        }
        if !linked.isEmpty, linked != source.url {
            return (linked, index)
        }
        guard let derived, derived != source.url else { return nil }
        return (derived, index)
    }

    private var resolvedNextUrl: String {
        neighborTarget(from: chapter, offset: 1)?.url ?? ""
    }

    private var resolvedPreviousUrl: String {
        neighborTarget(from: chapter, offset: -1)?.url ?? ""
    }

    private func goNext() {
        guard isSessionCurrent else { return }
        guard !isLoading, let target = neighborTarget(from: chapter, offset: 1) else { return }
        saveNow()
        Task { @MainActor in
            await load(url: target.url, index: target.index)
        }
    }

    private func goPrevious() {
        guard isSessionCurrent else { return }
        guard !isLoading, let target = neighborTarget(from: chapter, offset: -1) else { return }
        saveNow()
        Task { @MainActor in
            await load(url: target.url, index: target.index)
        }
    }

    private func close() {
        saveNow()
        onClose()
    }

    private func toggleChrome() {
        withAnimation(BrowserMotion.chrome(reduceMotion)) {
            chromeVisible.toggle()
        }
    }

    private var progressLabel: String {
        if let currentPageSummary, pageMode.isPaged {
            return currentPageSummary
        }
        return "\(Int((progress * 100).rounded()))%"
    }

    private var progressSummary: String {
        guard let chapterPositionLabel else { return progressLabel }
        return "\(chapterPositionLabel) · \(progressLabel)"
    }

    private var chapterPositionLabel: String? {
        guard tocEntries.count > 1, let chapter else { return nil }
        let number = NovelURLRoute.chapterNumber(for: chapter.url)
        let index = tocEntries.firstIndex { entry in
            entry.url == chapter.url ||
                (number != nil && NovelURLRoute.chapterNumber(for: entry.url) == number)
        }
        guard let index else { return nil }
        return "\(index + 1)/\(tocEntries.count)"
    }

    private func openCurrentInBrowser() {
        guard isSessionCurrent else { return }
        let urlString = chapter?.url ?? currentBook.currentChapterUrl
        guard let url = URL(string: urlString) else { return }
        saveNow()
        onOpenInBrowser(url)
    }

    // MARK: - Position

    private func handleProgress(_ value: Double) {
        guard isSessionCurrent else { return }
        let fraction = min(max(value, 0), 1)
        progressBox.value = fraction

        if Int((fraction * 100).rounded()) != Int((progress * 100).rounded()) {
            progress = fraction
        }

        let now = Date()
        guard now.timeIntervalSince(lastSavedAt) > 2 else { return }
        lastSavedAt = now
        library?.updateProgress(bookId: currentBook.id, progress: fraction)
    }

    private func saveNow() {
        guard isSessionCurrent, let library else { return }
        guard let chapter else { return }
        let fraction = progressBox.value
        library.markPosition(bookId: currentBook.id, chapter: chapter, progress: fraction)
        currentBook.progress = fraction
        currentBook.currentChapterUrl = chapter.url
        currentBook.currentChapterTitle = chapter.title
        currentBook.chapterIndex = chapter.index
    }

    private func setFontSize(_ size: Double) {
        fontSize = size
        env.settings.update { $0.readerFontSize = size }
    }

    private func sizeLabel(_ size: Double) -> String {
        switch size {
        case ..<17.5: return "小"
        case ..<20.5: return "中"
        case ..<23.5: return "大"
        default: return "特大"
        }
    }

    private var resolvedScheme: ColorScheme {
        appearance.colorScheme ?? colorScheme
    }
}

// MARK: - Progress bar

private struct NovelReadingProgressBar: View {
    @Environment(\.browserPalette) private var palette
    var progress: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(palette.primaryText.opacity(0.10))
                Capsule()
                    .fill(palette.accent)
                    .frame(width: CGFloat(max(0, min(1, progress))) * geo.size.width)
            }
        }
        .frame(height: 2)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Progress box

private final class NovelProgressBox {
    var value: Double

    init(_ value: Double = 0) {
        self.value = value
    }
}

// MARK: - Appearance

private enum NovelReadingAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: return String(localized: "跟随系统", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .light: return String(localized: "浅色", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .dark: return String(localized: "深色", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}
