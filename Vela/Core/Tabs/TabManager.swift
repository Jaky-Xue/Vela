//
//  TabManager.swift
//  Vela
//
//  The open tabs: creation, closing, activation, ordering, pinning, the
//  recently-closed list, and ownership of the live web views.
//
//  Web views are pooled and capped. Holding a live `WKWebView` for every tab is
//  what actually gets an iOS browser jetsammed once a session grows, so the pool
//  keeps a bounded number live and discards the least recently used under
//  pressure — pinned tabs last — while keeping each tab's URL and title so the
//  reload is invisible to the user. A memory warning clears the backgrounded
//  ones outright.
//

import Foundation
import UIKit
import WebKit
import Observation

/// Supplies the `WKWebViewConfiguration` for a tab.
///
/// Kept as a protocol so `TabManager` does not depend on the web engine or the
/// user-script store directly.
@MainActor
public protocol BrowserWebViewConfigurationProviding: AnyObject {
    func makeConfiguration(for tab: BrowserTabState) -> WKWebViewConfiguration
    /// How a tab should identify itself to sites.
    ///
    /// Part of this protocol rather than read off the settings service directly
    /// so `TabManager` keeps owning web views without owning preferences, and so
    /// there is one place that decides what a tab looks like to a site.
    ///
    /// The prefix of the identifier is set on the configuration because WebKit
    /// appends it to its own, and the override is set on the web view; that split
    /// is why this returns a recipe rather than one string.
    func webIdentity(for tab: BrowserTabState) -> BrowserWebIdentity
    /// Configures a page's zoom limits from the 强制网页缩放 switch.
    func applyForcedZoom(to webView: WKWebView)
    /// The delegates a tab's web view reports to.
    ///
    /// WebKit holds both weakly, so whatever this returns has to be owned
    /// somewhere else — the app environment owns it.
    var navigationDelegate: WKNavigationDelegate? { get }
    var uiDelegate: WKUIDelegate? { get }
}

public extension BrowserWebViewConfigurationProviding {
    /// Test providers and any other non-browser configuration have nothing to
    /// force; the real provider overrides this.
    func applyForcedZoom(to webView: WKWebView) {}
}

@MainActor
@Observable
public final class TabManager {
    /// How many web views the pool holds before the least recently used
    /// background one is discarded.
    ///
    /// The cost of a discard is not just the reload: the tab's back/forward
    /// list lives in its web view, so a discarded tab comes back at the top
    /// of a fresh list with its history gone — which is what "back and
    /// forward sometimes stop working" is made of on sessions that open a
    /// tab per link. iOS will terminate a browser holding far more live web
    /// views than this, and each costs real memory; the number sits high
    /// enough that a normal session across tab-heavy sites keeps its
    /// history, and low enough that a parked session does not accumulate
    /// pages the system will tax.
    public static let maximumLiveWebViews = 8

    /// also caps.
    public static let recentlyClosedLimit = 25

    public private(set) var tabs: [BrowserTabState] = []
    public private(set) var activeTabId: String = ""
    public private(set) var recentlyClosed: [RecentlyClosedTabRecord] = []

    /// Live web views, keyed by tab id. A tab absent from this map is `cold`.
    private var webViews: [String: WKWebView] = [:]
    /// The appearance every new web view starts in, until the shell applies a
    /// newer one. Set through `applyAppearanceToAllWebViews`.
    private var appearanceStyle: UIUserInterfaceStyle = .unspecified
    /// Least-recently-active order, used to pick a victim when the cap is hit.
    private var activationOrder: [String] = []

    private let configurationProvider: BrowserWebViewConfigurationProviding
    private let sessionRepository: TabSessionRepository?
    /// Dedicated utility queue for debounced off-main session persistence so
    /// tab mutations and page finishes never contend for SQLite on the main thread.
    @ObservationIgnored private let sessionWriteQueue = DispatchQueue(
        label: "org.vela.browser.tab-session-writer",
        qos: .utility
    )
    @ObservationIgnored private var pendingSessionSaveTask: Task<Void, Never>?
    /// The `window_id` this manager's tabs are stored under.
    ///
    /// A Stage Manager window gets its own manager and its own id, so opening
    /// a link in one window cannot rewrite the tab strip of another.
    public let windowId: String

    /// The transition a navigation is recorded under is decided by the
    /// navigation delegate, which is the only place that sees WebKit's
    /// navigation type. Nothing is threaded in here for it: the closure this
    /// used to take was passed by the environment and never read.
    public init(
        configurationProvider: BrowserWebViewConfigurationProviding,
        sessionRepository: TabSessionRepository? = nil,
        windowId: String = TabSessionRepository.defaultWindowId
    ) {
        self.configurationProvider = configurationProvider
        self.sessionRepository = sessionRepository
        self.windowId = windowId
    }

    // MARK: - Queries

    /// The privacy mode a new page opens in when its caller does not name
    /// one — 无痕模式's routing, mirrored here by the shell. Enforcing it at
    /// the two creation entry points is what makes the mode's promise
    /// ("everything new is private") hold at every button, menu tile and
    /// inbound URL at once, instead of wherever a caller remembered it.
    public var newPagePrivacyMode: BrowserSessionPrivacyMode = .regular

    /// Whether tabs are retained at all. Set by the environment from
    /// 不保留标签页.
    ///
    /// When false the browser keeps nothing beyond the tabs open right now: no
    /// session is written or restored, closed tabs are not recorded for
    /// 最近关闭, and page pictures are not saved for a later launch. The switch
    /// used to cover only the session file, which left the strip's other two
    /// traces — the recently-closed list and the preview folder — retaining
    /// exactly the page titles and pictures the user had just asked it to
    /// forget.
    public var persistsSession = true

    /// When true (不保留标签页), opening any new page destroys all previous
    /// tabs so only the current page remains in memory, overview, and count (1).
    public var singleTabOnly = false

    /// Whether a closed tab is recorded for 最近关闭. Set by the environment
    /// from 记录最近关闭的标签页.
    ///
    /// 不保留标签页 still wins in `closeTab`: that switch asks for no traces
    /// at all, while this one asks for no list. With this off nothing new is
    /// recorded and the overview's 重新打开关闭的标签页 has nothing to offer.
    public var recordsRecentlyClosed = true

    /// Fired when the first private tab of a new session is appended.
    ///
    /// The environment rotates its private novel service and private WebKit
    /// store here. Only a strip that had no private tabs triggers it; adding a
    /// second private tab to a live session does not.
    public var onPrivateSessionStarted: (() -> Void)?

    /// Fired before a tab is destroyed by `closeTab` or `closeAllTabs`.
    /// The coordinator cancels the tab's user-script work and drops the
    /// state keyed by the tab id.
    public var onWillCloseTab: ((BrowserTabState) -> Void)?

    public var activeTab: BrowserTabState? {
        tabs.first { $0.id == activeTabId }
    }

    public var regularTabs: [BrowserTabState] {
        tabs.filter { $0.privacyMode == .regular }
    }

    public var privateTabs: [BrowserTabState] {
        tabs.filter { $0.privacyMode == .private }
    }

    /// The number of tabs one mode presents — what the overview's mode
    /// segment and the bar's tab button both show.
    ///
    /// Home tabs are the strip's filler, not its content — the overview does
    /// not list one while real tabs exist — so the count is the count of real
    /// tabs, or one when only a home tab remains, which is the one card the
    /// overview does show. There is deliberately no all-modes total: the
    /// regular and private strips are separate surfaces, and a number summing
    /// them matches none of them.
    public func displayedTabCount(privacyMode: BrowserSessionPrivacyMode) -> Int {
        let modeTabs = privacyMode == .private ? privateTabs : regularTabs
        if singleTabOnly {
            return modeTabs.isEmpty ? 0 : 1
        }
        let realTabs = modeTabs.filter { !$0.isHome }
        return realTabs.isEmpty ? (modeTabs.isEmpty ? 0 : 1) : realTabs.count
    }

    public func tab(id: String) -> BrowserTabState? {
        tabs.first { $0.id == id }
    }

    public func webView(for tabId: String) -> WKWebView? {
        webViews[tabId]
    }

    /// The tab-owned half of leaving a page for the native home surface.
    /// View state (find bar, reader overlay) stays with the shell; the tab's
    /// own fields are written here so there is one authority for them.
    public func showHome(_ tab: BrowserTabState) {
        tab.isHome = true
        tab.isLoading = false
        tab.estimatedProgress = 0
        schedulePersistSession()
    }

    /// The tab-owned half of returning from home to the page it kept.
    @discardableResult
    public func showPage(_ tab: BrowserTabState, currentURL: String?) -> Bool {
        if let currentURL, !currentURL.isEmpty { tab.url = currentURL }
        guard !tab.url.isEmpty else { return false }
        tab.isHome = false
        return true
    }

    /// Progress is a tab fact, but only this manager should publish it; the
    /// shell's web-view host calls through here.
    public func updateProgress(_ progress: Double, id: String) {
        tab(id: id)?.estimatedProgress = progress
    }

    /// The last picture each tab's page showed, for the overview's cards.
    ///
    /// The live pool keeps eight pages; the rest are cold and have no view to
    /// ask for a picture. Without one the overview can only draw the site icon
    /// for those cards, which reads as previews never having been implemented
    /// for every tab past the eighth. A picture is taken when a page finishes
    /// loading — the moment the view is certainly live and laid out — and kept
    /// on disk as well, so a restored session's cold tabs show the page they
    /// were left on.
    private let previews = TabPreviewStore()
    /// Monotonic token incremented whenever a fresh preview image enters the
    /// cache so visible overview cards refresh automatically if a snapshot
    /// finishes after initial render.
    public private(set) var previewVersion: Int = 0

    /// Memory-only preview lookup for immediate synchronous renders without disk I/O.
    public func cachedPreview(for tabId: String) -> UIImage? {
        previews.cachedImage(for: tabId)
    }

    public func preview(for tabId: String) -> UIImage? {
        previews.image(for: tabId)
    }

    /// The same picture, loaded off the main actor for the overview's cards.
    public func previewImage(for tabId: String) async -> UIImage? {
        await previews.imageAsync(for: tabId)
    }

    /// Keeps a page picture for the overview, high-resolution in memory and
    /// compact on disk.
    public func storePreview(_ image: UIImage, for tabId: String) {
        guard let tab = tab(id: tabId) else { return }
        previews.stageMemoryImage(image, for: tabId)
        previewVersion &+= 1
        previews.store(
            image,
            for: tabId,
            // 不保留标签页 also means the picture is not carried into a later
            // launch; the in-memory copy still serves the overview now.
            persistToDisk: persistsSession && tab.privacyMode != .private
        )
    }

    /// Takes a picture of a live tab's page and keeps it for the overview.
    ///
    /// Only a web view in a window can be asked: an off-screen view answers
    /// with a blank frame on this WebKit, and a stored blank would be worse
    /// than the icon placeholder it replaced.
    public func capturePreview(for tabId: String) {
        guard let webView = webViews[tabId],
              webView.window != nil,
              webView.bounds.width > 1,
              webView.bounds.height > 1 else { return }
        capturePreview(for: tabId) { webView in
            let config = WKSnapshotConfiguration()
            config.rect = webView.bounds
            config.afterScreenUpdates = false
            return await withCheckedContinuation { continuation in
                webView.takeSnapshot(with: config) { image, _ in continuation.resume(returning: image) }
            }
        }
    }

    @MainActor
    private final class SnapshotContinuationGate {
        private var continuation: CheckedContinuation<UIImage?, Never>?

        init(_ continuation: CheckedContinuation<UIImage?, Never>) {
            self.continuation = continuation
        }

        func resume(with image: UIImage?) {
            guard let continuation else { return }
            self.continuation = nil
            continuation.resume(returning: image)
        }
    }

    /// Captures a fresh snapshot of `tabId` bounded by `timeoutNanoseconds` so
    /// the overview Hero entrance always begins with the exact live viewport
    /// frame without ever stalling the UI.
    public func capturePreviewIfReady(
        for tabId: String,
        timeoutNanoseconds: UInt64 = 120_000_000
    ) async -> UIImage? {
        guard let tab = tab(id: tabId),
              let webView = webViews[tabId],
              webView.window != nil,
              webView.bounds.width > 1,
              webView.bounds.height > 1 else {
            return cachedPreview(for: tabId)
        }

        let revision = previews.revision(for: tabId)
        let mayPersist = persistsSession && tab.privacyMode != .private
        let config = WKSnapshotConfiguration()
        config.rect = webView.bounds
        config.afterScreenUpdates = false

        let captured: UIImage? = await withCheckedContinuation { continuation in
            let gate = SnapshotContinuationGate(continuation)
            let timeoutTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: timeoutNanoseconds)
                gate.resume(with: nil)
            }
            webView.takeSnapshot(with: config) { [weak self, weak tab] image, _ in
                timeoutTask.cancel()
                if let image, let self, let tab, self.tab(id: tabId) === tab {
                    self.previews.stageMemoryImage(image, for: tabId, expectedRevision: revision)
                    self.previewVersion &+= 1
                    self.previews.store(
                        image,
                        for: tabId,
                        persistToDisk: mayPersist && self.persistsSession && tab.privacyMode != .private,
                        expectedRevision: revision
                    )
                }
                gate.resume(with: image)
            }
        }
        return captured ?? cachedPreview(for: tabId)
    }

    /// Capture identity and storage revision before WebKit's asynchronous reply.
    /// A missing/closed tab is never interpreted as an ordinary tab.
    @discardableResult
    func capturePreview(for tabId: String,
                        snapshot: @escaping @MainActor (WKWebView) async -> UIImage?) -> Task<Void, Never>? {
        guard let tab = tab(id: tabId), let webView = webViews[tabId] else { return nil }
        let revision = previews.revision(for: tabId)
        let mayPersist = persistsSession && tab.privacyMode != .private
        return Task { @MainActor [weak self, weak tab] in
            guard let image = await snapshot(webView), let self, let tab,
                  self.tab(id: tabId) === tab else { return }
            await self.previews.store(image, for: tabId,
                                     persistToDisk: mayPersist && self.persistsSession && tab.privacyMode != .private,
                                     expectedRevision: revision).value
            if self.tab(id: tabId) === tab {
                self.previewVersion &+= 1
            }
        }
    }

    public var liveWebViewCount: Int { webViews.count }

    /// The views the pool currently holds, in no particular order.
    ///
    /// Used by the content blocker when a rule list compiled after these pages
    /// were built has to be re-applied to them.
    public func allWebViews() -> [WKWebView] {
        Array(webViews.values)
    }

    // MARK: - Creation

    /// Creates a tab and makes it active.
    ///
    /// A new tab starts on the home surface (`isHome == true`) rather than
    /// loading a blank document, which is what lets the native new-tab page
    /// render without a web view existing at all.
    ///
    /// The home tab is the strip's filler and there is one per privacy mode: a
    /// "new tab" while one exists means go to it, not stack another. A tab
    /// that is meant to show a page goes through `openTab(url:...)`, which is
    /// the one place that pairs "the tab exists" with "the request is issued"
    /// — the pairing that used to be reconstructed by the view layer and got
    /// it wrong for every tab that was not on screen — and which always
    /// builds a fresh tab, because loading into the filler would turn it into
    /// a page and leave the strip without one.
    @discardableResult
    public func createTab(
        privacyMode: BrowserSessionPrivacyMode? = nil,
        openerTabId: String = "",
        openSource: BrowserTabOpenSource = .user,
        activate: Bool = true
    ) -> BrowserTabState {
        // A caller that names a mode asked for that mode; one that does not
        // gets 无痕模式's routing.
        let resolvedMode = privacyMode ?? activeTab?.privacyMode ?? newPagePrivacyMode
        if let existing = tabs.first(where: { $0.isHome && $0.privacyMode == resolvedMode }) {
            if activate || singleTabOnly {
                activateTab(id: existing.id)
            }
            return existing
        }

        let tab = appendHomeTab(
            privacyMode: resolvedMode,
            openerTabId: openerTabId,
            openSource: openSource
        )

        if activate || singleTabOnly {
            activateTab(id: tab.id)
        }
        schedulePersistSession()
        return tab
    }

    /// Appends a fresh home tab, honouring the pinned block's leading edge.
    private func appendHomeTab(
        privacyMode: BrowserSessionPrivacyMode,
        openerTabId: String = "",
        openSource: BrowserTabOpenSource = .user
    ) -> BrowserTabState {
        if privacyMode == .private,
           !tabs.contains(where: { $0.privacyMode == .private }) {
            onPrivateSessionStarted?()
        }

        let tab = BrowserTabState(
            isHome: true,
            runtimeState: .cold,
            privacyMode: privacyMode,
            dataScope: privacyMode == .private ? .sessionEphemeral : .profilePersistent,
            openerTabId: openerTabId,
            openSource: openSource
        )

        // New tabs land at the front of the unpinned block, not at its tail:
        // the tab a user just opened is the one they are about to use, and
        // hunting for it at the far end of a long strip was the complaint this
        // ordering answers. Pinned tabs keep the leading edge they were given.
        //
        // The home tab is created long before it is used, so it is inserted
        // here once and then moves with the strip; a later page tab inserts
        // ahead of it, which is exactly the "new tab in front" the strip shows.
        let insertIndex = tabs.lastIndex(where: { $0.pinned }).map { $0 + 1 } ?? 0
        tabs.insert(tab, at: insertIndex)
        return tab
    }

    /// The mode's single home tab: the one that exists, or a fresh one.
    private func availableHomeTab(privacyMode: BrowserSessionPrivacyMode) -> BrowserTabState {
        if let existing = tabs.first(where: { $0.isHome && $0.privacyMode == privacyMode }) {
            return existing
        }
        return appendHomeTab(privacyMode: privacyMode)
    }

    /// Creates a tab and points it at a URL, in one step.
    ///
    /// The single entry point for "open this in a new tab", from a bookmark, a
    /// history row, a home-screen shortcut, a `target="_blank"` link, an inbound
    /// URL from another app or a reopened record. It exists so no caller has to
    /// remember to follow `createTab` with a load: a tab opened in the background
    /// whose load was left to the view layer was never fetched at all.
    @discardableResult
    public func openTab(
        url: URL,
        privacyMode: BrowserSessionPrivacyMode? = nil,
        openerTabId: String = "",
        openSource: BrowserTabOpenSource = .user,
        activate: Bool = true
    ) -> BrowserTabState {
        // Always a fresh tab, never the reused home one: loading into the
        // filler would turn it into a page and leave the mode without one.
        // The mode resolves the same way createTab's does.
        let tab = appendHomeTab(
            privacyMode: privacyMode ?? activeTab?.privacyMode ?? newPagePrivacyMode,
            openerTabId: openerTabId,
            openSource: openSource
        )
        load(url: url, in: tab)
        if activate || singleTabOnly {
            activateTab(id: tab.id)
        }
        return tab
    }

    /// Makes a tab out of the web view WebKit built for a page's `window.open`.
    ///
    /// A popup is not a tab Vela can build. The opener link between the page
    /// and its window lives in the web view WebKit created from the cloned
    /// configuration, so the view is adopted rather than replaced: from here
    /// on it is an ordinary tab — the strip lists it, the shell hosts it, the
    /// address bar reads it — which is the shape a popup takes in a browser.
    /// Answering `window.open` with nil instead (what Vela used to do) leaves
    /// the page holding no handle, and its sign-in flow waits on a window that
    /// can never answer.
    ///
    /// `activate` is the caller's choice: a window that steals focus from the
    /// page the user is reading is the rudest thing a page can do, and
    /// 后台打开新标签页 is the user's answer to it.
    @discardableResult
    public func openTab(
        adopting webView: WKWebView,
        url: URL?,
        privacyMode: BrowserSessionPrivacyMode?,
        openerTabId: String,
        activate: Bool
    ) -> BrowserTabState {
        let tab = appendHomeTab(
            privacyMode: privacyMode ?? activeTab?.privacyMode ?? newPagePrivacyMode,
            openerTabId: openerTabId,
            openSource: .webWindowOpen
        )
        tab.isHome = false
        let address = url?.absoluteString ?? ""
        tab.url = address
        tab.pendingUrl = address
        // The request is already WebKit's to make: it loads the view as soon
        // as the delegate returns. Marking the load in flight is what keeps
        // activation from issuing a second request for the same address —
        // and a second request is a popup that posts its form twice.
        tab.loadState = .requested
        tab.isLoading = !address.isEmpty
        tab.estimatedProgress = 0

        webView.navigationDelegate = configurationProvider.navigationDelegate
        webView.uiDelegate = configurationProvider.uiDelegate
        // Vela owns edge-swipe-back globally across web history, home, and
        // overlays with a unified elastic bezel and predictive-back animation.
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsLinkPreview = true
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.overrideUserInterfaceStyle = appearanceStyle

        webViews[tab.id] = webView
        tab.runtimeState = tab.id == activeTabId ? .active : .background
        touchActivationOrder(tab.id)
        enforceLiveWebViewCap(keepingTabId: tab.id)
        if activate || singleTabOnly {
            activateTab(id: tab.id)
        }
        schedulePersistSession()
        return tab
    }

    /// Restores a saved session.
    ///
    /// Private tabs are
    /// restored alongside regular ones; a private session that was open when the
    /// app was killed is reopened, and its data is cleared when the user leaves
    /// private mode rather than at launch.
    ///
    /// Only the records are restored here — no web view is built and no page is
    /// fetched. This runs during app initialisation, before SwiftUI has a
    /// window, and a `WKWebView` created there starts its life without a window
    /// for the whole first layout pass; the shell materialises the active tab
    /// through `activateTab` once it is on screen, which is the path every
    /// other cold tab already takes. Restoring the records is the one part that
    /// has to happen now: the tab strip the user is about to see is built from
    /// them.
    public func restoreSession(_ snapshot: BrowserSessionSnapshot) {
        tabs = snapshot.tabs.map { record in
            let tab = BrowserTabState(
                id: record.id,
                profileId: record.profileId,
                title: record.title,
                url: record.url,
                isHome: record.isHome,
                runtimeState: .cold,
                privacyMode: record.privacyMode,
                dataScope: record.dataScope,
                openerTabId: "",
                openSource: .restore,
                pinned: record.pinned
            )
            tab.apply(record, restoreReason: .sessionRestore)
            return tab
        }

        activeTabId = tabs.contains { $0.id == snapshot.activeTabId }
            ? snapshot.activeTabId
            : (tabs.first?.id ?? "")
    }

    // MARK: - Activation

    /// Makes a tab active and materialises its web view.
    ///
    /// A tab that has a URL but no document — one restored from a saved session,
    /// or whose web view was discarded under memory pressure, or which was opened
    /// in the background before this call — has its page fetched here. That is
    /// what makes activation the point at which a cold tab comes back to life,
    /// and it is why `WebViewHost` no longer starts loads: the fetch belongs to
    /// the tab's lifecycle, not to a view that may never appear.
    ///
    /// The fetch is skipped while a navigation is in flight and while a failure
    /// is on screen — the error surface offers its own retry, and re-fetching
    /// behind it would replace a page the user can read with a spinner.
    public func activateTab(id: String) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        // The page being left is the one the user was looking at, and this is
        // the last moment its view is in a window — the moment its card
        // picture can be taken.
        if activeTabId != id {
            capturePreview(for: activeTabId)
        }
        activeTabId = id
        let tab = tabs[index]
        tab.lastActiveAt = Date()
        // Selecting a private tab is the point at which its data store is
        // created; a private web view is never built for a tab the user has not
        // opened, so the ephemeral store's lifetime tracks real use.
        if !tab.isHome {
            let webView = ensureWebView(for: tab)
            if shouldFetchPage(for: tab, webView: webView) {
                if let url = URL(string: tab.url) {
                    load(url: url, in: tab)
                } else {
                    // A tab claiming to show a page whose URL will not parse has
                    // nothing to fetch. Falling back to the home surface is the
                    // only honest thing left, and it keeps a permanently blank
                    // web view off the screen.
                    tab.isHome = true
                    tab.loadState = .idle
                }
            }
        }
        touchActivationOrder(id)
        if singleTabOnly {
            pruneToSingleTab(keeping: id)
        }
        enforceLiveWebViewCap()
    }

    /// Immediately destroys all tabs other than the active tab when
    /// 不保留标签页 is enabled.
    public func enforceSingleTabRetention() {
        guard singleTabOnly else { return }
        if let active = activeTab {
            pruneToSingleTab(keeping: active.id)
        } else if let first = tabs.first {
            activeTabId = first.id
            pruneToSingleTab(keeping: first.id)
        }
        discardRetainedTabData()
    }

    /// Destroys every tab except `survivorId` (web views, previews, and
    /// script hooks) so only the single current page remains.
    private func pruneToSingleTab(keeping survivorId: String) {
        guard singleTabOnly else { return }
        let doomed = tabs.filter { $0.id != survivorId }
        guard !doomed.isEmpty else { return }
        for tab in doomed {
            onWillCloseTab?(tab)
            previews.remove(tab.id)
            destroyWebView(for: tab.id)
        }
        tabs.removeAll { $0.id != survivorId }
        if activeTabId != survivorId, tabs.contains(where: { $0.id == survivorId }) {
            activeTabId = survivorId
        }
    }

    /// Whether activating a tab should issue a request for its page.
    ///
    /// `needsPageFetch` answers the half that is a property of the tab: it has a
    /// URL, nothing is in flight, and no failure is waiting to be acknowledged.
    /// The web view answers the other half, which the tab's state cannot — is a
    /// document already on screen?
    ///
    /// That second half is what stops a page that is *displayed* from being
    /// reloaded. A page navigates itself without being asked: Bing fires a
    /// click-tracking beacon as a main-frame navigation, and WebKit can then
    /// abandon it and report it as cancelled — which leaves the tab's state at
    /// `cancelled` while the search results are still displayed and finished.
    /// Without this check, switching away from those results and back reloads
    /// them, and the user loses their place because a hidden beacon was
    /// interrupted.
    private func shouldFetchPage(for tab: BrowserTabState, webView: WKWebView) -> Bool {
        guard tab.needsPageFetch else { return false }
        // `webView.url` cannot answer this: it reports the navigation in flight,
        // so a stopped or cancelled navigation leaves it naming the page that was
        // never shown. `committedUrl` names the document that actually arrived.
        return tab.committedUrl.isEmpty
    }

    /// Moves the active tab by `offset` in the strip.
    public func switchTab(by offset: Int) {
        guard tabs.count > 1, let index = tabs.firstIndex(where: { $0.id == activeTabId }) else { return }
        let next = (index + offset + tabs.count) % tabs.count
        activateTab(id: tabs[next].id)
    }

    /// Drops one entry from the recently-closed list.
    ///
    /// Used by the home surface after a record has been reopened, so the list
    /// does not keep offering a page that is already open again.
    public func removeRecentlyClosedRecord(id: String) {
        recentlyClosed.removeAll { $0.id == id }
        try? sessionRepository?.removeRecentlyClosed(id: id)
    }

    /// Replaces the in-memory recently-closed list with records read at launch.
    ///
    /// The list is session state, but it is also persisted; a relaunch should
    /// offer the same "reopen closed tab" entries it saved. The records are
    /// deduplicated and capped by the same limit the live list uses.
    public func restoreRecentlyClosed(_ records: [RecentlyClosedTabRecord]) {
        var seen = Set<String>()
        recentlyClosed = records
            .sorted { $0.closedAt > $1.closedAt }
            .filter { seen.insert($0.id).inserted }
        if recentlyClosed.count > Self.recentlyClosedLimit {
            recentlyClosed.removeLast(recentlyClosed.count - Self.recentlyClosedLimit)
        }
    }

    // MARK: - Closing

    /// Closes a tab, recording it in the recently-closed list.
    ///
    /// What the strip is left with follows the home tab's one rule: it is the
    /// filler, present exactly when no real tab is. Closing a tab while real
    /// ones remain lands on a neighbour as before; closing the mode's last
    /// real tab — or the home tab when it is already the only one — leaves
    /// exactly one home tab, activated, which is the surface an emptied strip
    /// shows.
    public func closeTab(id: String, preferAdjacent: Bool = false, deferCleanup: Bool = false) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let closing = tabs[index]
        let mode = closing.privacyMode
        let modeRealIdsBeforeClose = tabs
            .filter { $0.privacyMode == mode && !$0.isHome }
            .map(\.id)
        let closingModeRealIndex = modeRealIdsBeforeClose.firstIndex(of: id)
        onWillCloseTab?(closing)

        // 不保留标签页 means a closed tab leaves no trace either: recording it
        // would retain its title and address until the next launch, which is
        // the retention the switch is asking to stop. 记录最近关闭的标签页
        // is the narrower switch: it stops the list without touching the
        // session or the previews.
        var closedRecordToPersist: RecentlyClosedTabRecord?
        if !closing.isHome, persistsSession, recordsRecentlyClosed {
            let record = RecentlyClosedTabRecord(
                title: closing.displayTitle,
                url: closing.url,
                privacyMode: closing.privacyMode
            )
            recentlyClosed.insert(record, at: 0)
            if recentlyClosed.count > Self.recentlyClosedLimit {
                recentlyClosed.removeLast(recentlyClosed.count - Self.recentlyClosedLimit)
            }
            closedRecordToPersist = record
        }

        previews.remove(id)
        tabs.remove(at: index)

        let remainingModeRealTabs = tabs.filter { $0.privacyMode == mode && !$0.isHome }
        var nextActiveId: String?
        if !remainingModeRealTabs.isEmpty {
            if activeTabId == id {
                let nextId: String
                if preferAdjacent, let relativeIndex = closingModeRealIndex {
                    let targetIndex = min(relativeIndex, remainingModeRealTabs.count - 1)
                    nextId = remainingModeRealTabs[targetIndex].id
                } else {
                    // Prefer the tab that was opened by the one being closed, else
                    // the neighbour.
                    let parentId = closing.openerTabId
                    nextId = tabs.contains(where: { $0.id == parentId })
                        ? parentId
                        : tabs[min(index, tabs.count - 1)].id
                }
                nextActiveId = nextId
            }
        } else {
            nextActiveId = availableHomeTab(privacyMode: mode).id
        }

        if deferCleanup {
            // Keep the animation frame budget free of synchronous SQLite I/O and
            // WKWebView teardown/cold-start creation; commit them right after
            // the card-removal spring settles.
            if let nextActiveId {
                activeTabId = nextActiveId
            }
            let record = closedRecordToPersist
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) { [weak self] in
                guard let self else { return }
                if let record {
                    let repo = self.sessionRepository
                    self.sessionWriteQueue.async {
                        try? repo?.recordClosed(record)
                    }
                }
                self.destroyWebView(for: id)
                self.schedulePersistSession()
            }
        } else {
            if let record = closedRecordToPersist {
                let repo = sessionRepository
                sessionWriteQueue.async {
                    try? repo?.recordClosed(record)
                }
            }
            destroyWebView(for: id)
            if let nextActiveId {
                activateTab(id: nextActiveId)
            }
            schedulePersistSession()
        }
    }

    /// Closes every tab of one privacy mode.
    ///
    /// The sweep leaves the mode's one home tab standing — created here when
    /// the sweep took everything, because a strip with no tab at all is not a
    /// state this browser shows. `endPrivateSession` is the one caller that
    /// declines the filler: ending private mode means no private tab remains,
    /// not even a pristine one.
    public func closeAllTabs(
        privacyMode: BrowserSessionPrivacyMode,
        fillingWithHomeTab: Bool = true
    ) {
        let doomed = tabs.filter { $0.privacyMode == privacyMode }.map(\.id)
        for id in doomed {
            if let tab = tab(id: id) {
                onWillCloseTab?(tab)
            }
            previews.remove(id)
            destroyWebView(for: id)
        }
        tabs.removeAll { $0.privacyMode == privacyMode }

        if fillingWithHomeTab {
            _ = availableHomeTab(privacyMode: privacyMode)
        }

        if tabs.contains(where: { $0.id == activeTabId }) {
            // The active tab survived the sweep.
        } else if let home = tabs.first(where: { $0.isHome && $0.privacyMode == privacyMode }) {
            activateTab(id: home.id)
        } else if let first = tabs.first {
            activateTab(id: first.id)
        } else {
            activeTabId = ""
        }
        schedulePersistSession()
    }

    /// Reopens the most recently closed tab.
    public func reopenLastClosedTab(privacyMode: BrowserSessionPrivacyMode) -> BrowserTabState? {
        // Only the matching privacy mode is eligible; a private tab must not be
        // reopened into a regular session from the regular UI.
        guard let index = recentlyClosed.firstIndex(where: { $0.privacyMode == privacyMode }) else {
            return nil
        }
        let record = recentlyClosed.remove(at: index)
        try? sessionRepository?.removeRecentlyClosed(id: record.id)
        guard let url = URL(string: record.url) else {
            // A recorded URL that no longer parses cannot be fetched; the tab is
            // still worth reopening, on the home surface, rather than silently
            // dropping the user's action.
            return createTab(privacyMode: record.privacyMode, openSource: .restore)
        }
        // Reopening is a request to see the page again, so it is fetched now
        // rather than when its web view happens to be built.
        return openTab(
            url: url,
            privacyMode: record.privacyMode,
            openSource: .restore
        )
    }

    // MARK: - Ordering

    public func move(fromIndex: Int, toIndex: Int) {
        guard tabs.indices.contains(fromIndex), tabs.indices.contains(toIndex) else { return }
        let tab = tabs.remove(at: fromIndex)
        tabs.insert(tab, at: min(toIndex, tabs.count))
        schedulePersistSession()
    }

    /// Pins or unpins a tab.
    public func setPinned(_ pinned: Bool, id: String) {
        guard let tab = tab(id: id) else { return }
        tab.pinned = pinned
        // Re-sort: pinned block first, preserving relative order within each
        // block.
        let pinnedTabs = tabs.filter(\.pinned)
        let unpinnedTabs = tabs.filter { !$0.pinned }
        tabs = pinnedTabs + unpinnedTabs
        schedulePersistSession()
    }

    // MARK: - Web view ownership

    /// Returns a tab's web view, creating it when the tab is cold.
    @discardableResult
    public func ensureWebView(for tab: BrowserTabState) -> WKWebView {
        if let existing = webViews[tab.id] {
            tab.runtimeState = tab.id == activeTabId ? .active : .background
            return existing
        }

        let configuration = configurationProvider.makeConfiguration(for: tab)
        let webView = WKWebView(frame: .zero, configuration: configuration)

        // A system identity has no override: assigning nil still marks the
        // view as carrying one, and WebKit then drops the suffix it would
        // have appended itself (`Mobile/15E148`). Nothing is set unless the
        // tab actually claims a string.
        if let customIdentifier = configurationProvider.webIdentity(for: tab).customUserAgent {
            webView.customUserAgent = customIdentifier
        }
        // Zoom is applied by the document's forced root style, not by
        // `pageZoom`: a page with its own viewport can ignore the latter.
        webView.pageZoom = 1

        // Without these the web view reports nothing: no `didFinish`, so back
        // and forward never become available; no title, URL or progress; no
        // navigation policy, so an external scheme is never intercepted. The
        // message handlers are registered separately in the configuration, so
        // script traffic worked while all of this silently did not.
        webView.navigationDelegate = configurationProvider.navigationDelegate
        webView.uiDelegate = configurationProvider.uiDelegate

        // Vela owns edge-swipe-back globally across web history, home, and
        // overlays with a unified elastic bezel and predictive-back animation.
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsLinkPreview = true
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        // A tab opened after an appearance switch starts in the style the app
        // is showing, not in whatever the window happens to have.
        webView.overrideUserInterfaceStyle = appearanceStyle

        webViews[tab.id] = webView
        tab.runtimeState = tab.id == activeTabId ? .active : .background
        // A background tab opened without activation grows the pool too. Treat
        // it as the newest entry and enforce the cap here, not only on the next
        // activation; the new view is last in the victim order and survives.
        touchActivationOrder(tab.id)
        // The tab whose view was just created is never a victim: a background
        // open must not hand the caller a view the cap discards immediately.
        enforceLiveWebViewCap(keepingTabId: tab.id)
        return webView
    }

    /// Points a tab at a URL and starts the load, creating its web view if it
    /// does not have one.
    ///
    /// The single path for "this tab should now be showing this page". Loading
    /// here rather than in the view layer means the tab is fetched when it is
    /// opened, whether or not it is the one being looked at — a view that never
    /// appears never runs its update, which is how a tab opened in the
    /// background used to be left with no request at all.
    ///
    /// A navigation already in flight is superseded by this one, and the tab's
    /// state says so immediately: `requested` is written before WebKit is handed
    /// the request, so a late callback from the navigation this replaced is
    /// recognisable as stale rather than being mistaken for the new one's.
    @discardableResult
    public func load(url: URL, in tab: BrowserTabState) -> WKWebView {
        // A position saved for the document the tab was showing belongs to
        // that document. Navigating somewhere else drops it; re-issuing the
        // same address — which is what reactivating a discarded tab does —
        // keeps it and restores it at `didFinish`.
        if tab.url != url.absoluteString {
            tab.pendingScrollRestore = false
        }
        tab.isOfflinePage = false
        tab.isHome = false
        tab.url = url.absoluteString
        tab.pendingUrl = url.absoluteString
        tab.lastFailure = nil
        tab.serverStatus = 0
        tab.loadState = .requested
        tab.isLoading = true
        tab.estimatedProgress = 0
        let webView = ensureWebView(for: tab)
        if singleTabOnly {
            activeTabId = tab.id
            pruneToSingleTab(keeping: tab.id)
        }
        // The identifier can depend on the host (the video-site rule above),
        // and a tab that navigates from one site to another still carries the
        // identifier it was created with. Refreshing it here, before the
        // request goes out, is what makes the rule apply to every navigation
        // rather than only to a tab that started on the video site.
        let identity = configurationProvider.webIdentity(for: tab)
        if (webView.customUserAgent ?? "") != (identity.customUserAgent ?? "") {
            webView.customUserAgent = identity.customUserAgent
        }
        if url.isFileURL {
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    /// Shows a saved web archive in a tab.
    ///
    /// This is the same tab lifecycle as `load(url:in:)`, with WebKit's
    /// data-loading entry point in place of a request. The tab keeps the
    /// address the page was saved from, and `isOfflinePage` tells the
    /// navigation delegate not to overwrite it with the archive's synthetic
    /// document URL.
    @discardableResult
    public func loadOfflineArchive(
        data: Data,
        baseURL: URL,
        title: String,
        in tab: BrowserTabState
    ) -> WKWebView {
        tab.isHome = false
        tab.url = baseURL.absoluteString
        tab.pendingUrl = baseURL.absoluteString
        tab.title = title
        tab.lastFailure = nil
        tab.serverStatus = 0
        tab.loadState = .requested
        tab.isLoading = true
        tab.estimatedProgress = 0
        tab.pendingScrollRestore = false
        tab.isOfflinePage = true
        let webView = ensureWebView(for: tab)
        if singleTabOnly {
            activeTabId = tab.id
            pruneToSingleTab(keeping: tab.id)
        }
        webView.load(
            data,
            mimeType: "application/x-webarchive",
            characterEncodingName: "utf-8",
            baseURL: baseURL
        )
        return webView
    }

    /// Reloads a tab's current document.
    ///
    /// Routed through here rather than calling `reload()` on the web view from
    /// the shell so that the state write and the request stay in one place: a
    /// reload is a new navigation, and a tab left showing `finished` while a
    /// fresh request was in flight is exactly the desync the state machine
    /// exists to prevent.
    ///
    /// Only a committed, non-placeholder document can be re-displayed by
    /// WebKit's own `reload()`. Everything else — a web view that was just
    /// rebuilt, a provisional navigation that never committed, the empty
    /// document a failed connection leaves behind — has nothing to re-show,
    /// and handing it to `reload()` is a silent no-op: the button reads as
    /// dead. Those cases issue the request fresh from the tab's URL.
    @discardableResult
    public func reload(tab: BrowserTabState) -> Bool {
        guard !tab.isHome else { return false }
        if let webView = webViews[tab.id],
           let url = webView.url,
           !url.absoluteString.lowercased().hasPrefix("about:") {
            tab.loadState = .requested
            tab.isLoading = true
            tab.lastFailure = nil
            tab.serverStatus = 0
            webView.reload()
            return true
        }
        guard let url = URL(string: tab.url) else { return false }
        load(url: url, in: tab)
        return true
    }

    /// Stops the active load, moving the tab to `cancelled` rather than leaving
    /// it looking like it is still fetching.
    public func stopLoading(tab: BrowserTabState) {
        webViews[tab.id]?.stopLoading()
        if tab.loadState.isInFlight {
            tab.loadState = .cancelled
        }
        tab.isLoading = false
        tab.pendingUrl = ""
    }

    /// Re-applies the forced page zoom to every live web view.
    ///
    /// The zoom is a rule on the document's root element, so a live page has
    /// to be told about a new factor directly; new documents receive it from
    /// the injected script at document start and end. Applying it here makes a
    /// change visible on the page in front of the user without a reload, and
    /// on backgrounded tabs before they are switched back to.
    public func applyGestureZoomToAllWebViews() {
        for tab in tabs {
            guard let webView = webViews[tab.id] else { continue }
            configurationProvider.applyForcedZoom(to: webView)
        }
    }

    /// Pins every live web view to the appearance the app is showing.
    ///
    /// A window's `overrideUserInterfaceStyle` reaches the chrome immediately,
    /// but WebKit resolves a page's `prefers-color-scheme` from the web view's
    /// own trait collection, and it does not always inherit a window override
    /// until the next document. Setting the style on the web view itself makes
    /// the page re-resolve its media queries in place — the same instant
    /// switch the chrome gets, without a reload.
    ///
    /// The style is concrete even in 跟随系统: when the system flips, the shell
    /// calls this again with the new style, which is a trait change WebKit can
    /// observe; leaving it `.unspecified` produced no change event on a page
    /// that was already following the system.
    public func applyAppearanceToAllWebViews(_ style: UIUserInterfaceStyle) {
        appearanceStyle = style
        for tab in tabs {
            guard let webView = webViews[tab.id] else { continue }
            if webView.overrideUserInterfaceStyle != style {
                webView.overrideUserInterfaceStyle = style
            }
            webView.setNeedsLayout()
        }
    }

    /// Re-applies the `User-Agent` to every live web view.
    ///
    /// Called when the appearance of a tab to a site changes — the desktop-site
    /// toggle or the custom identifier — because `customUserAgent` only takes
    /// effect on the next request. Backgrounded tabs are updated too: a tab the
    /// user switches back to must already be presenting the right identity, or
    /// the change looks like it did not apply until a reload.
    public func applyUserAgentToAllWebViews() {
        for tab in tabs {
            guard let webView = webViews[tab.id] else { continue }
            let identity = configurationProvider.webIdentity(for: tab)
            guard (webView.customUserAgent ?? "") != (identity.customUserAgent ?? "") else { continue }
            webView.customUserAgent = identity.customUserAgent
        }
    }

    /// Drops a tab's web view but keeps the tab, its URL and its title.
    ///
    /// The tab becomes `cold`; reactivating it loads the URL again. The scroll
    /// offset is written to the tab first and flagged for restore, so the
    /// document comes back where the user left it rather than at its top.
    ///
    /// Returns whether there was a web view to release. The cap needs the
    /// answer: `activationOrder` records tabs in the order they were *activated*,
    /// not the order they were given a web view, so a tab in it can already be
    /// cold — and counting a no-op as one of the victims means the cap stops
    /// after freeing nothing, leaving more web views alive than it allows.
    @discardableResult
    public func discardWebView(
        for tabId: String,
        reason: TabDiscardReason = .memoryPressure
    ) -> Bool {
        guard let webView = webViews[tabId], let tab = tab(id: tabId) else { return false }
        // Normalised against the top inset, which is the same space the scroll
        // reporter and the host's observation use: at the document's own top
        // the raw offset is `-contentInset.top`, not zero.
        let scrollView = webView.scrollView
        let documentOffset = Double(scrollView.contentOffset.y + scrollView.contentInset.top)
        tab.scrollOffsetY = max(0, documentOffset)
        tab.pendingScrollRestore = tab.scrollOffsetY > 1
        tab.lastDiscardReason = reason
        tab.runtimeState = .cold
        // The back/forward list lives in the web view, so it is discarded with
        // it. Leaving the flags set would leave the toolbar's back and forward
        // buttons enabled on a tab that can no longer do either — a button that
        // looks live and does nothing when pressed.
        tab.canGoBack = false
        tab.canGoForward = false
        tab.isLoading = false
        tab.estimatedProgress = 0
        // The navigation went with the web view. Returning the tab to `idle`
        // rather than leaving the outcome on it is what lets reactivation fetch
        // the URL again — and what stops a failure that happened ten minutes ago
        // from being shown over a page that has not been requested yet.
        tab.loadState = .idle
        tab.lastFailure = nil
        tab.serverStatus = 0
        tab.committedUrl = ""
        tab.pendingUrl = ""
        // Stop loading before release so a transfer in flight cannot deliver a
        // callback to a web view the manager no longer owns.
        webView.stopLoading()
        detachDelegates(from: webView)
        webViews.removeValue(forKey: tabId)
        return true
    }

    private func destroyWebView(for tabId: String) {
        guard let webView = webViews[tabId] else { return }
        webView.stopLoading()
        detachDelegates(from: webView)
        if let tab = tab(id: tabId) {
            tab.canGoBack = false
            tab.canGoForward = false
            tab.isLoading = false
        }
        webViews.removeValue(forKey: tabId)
        activationOrder.removeAll { $0 == tabId }
    }

    /// Severs every link from a web view the manager is letting go.
    ///
    /// Both delegates are held weakly by WebKit, so clearing them is about not
    /// delivering a late callback into the coordinator for a tab that no longer
    /// has a web view. The message handlers are the half that *is* retained: the
    /// content controller owns each `MessageBridge`, and each bridge holds the
    /// coordinator weakly, so the handler objects themselves are released with
    /// the configuration — which is why nothing has to be unregistered here.
    private func detachDelegates(from webView: WKWebView) {
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
    }

    private func touchActivationOrder(_ tabId: String) {
        activationOrder.removeAll { $0 == tabId }
        activationOrder.append(tabId)
    }

    /// Discards the least-recently-used background web views when over the cap.
    ///
    /// The active tab is never a victim, and pinned tabs are spared until
    /// nothing else is left, because a pinned tab is an explicit statement that
    /// the user wants it kept.
    ///
    /// The loop counts only the discards that actually released a web view.
    /// `activationOrder` records tabs in the order they were activated, and a
    /// tab in it can already be cold, so a victim list built from it may contain
    /// entries with nothing to release — and crediting one of those as a freed
    /// web view is what let the pool stay over the cap.
    private func enforceLiveWebViewCap(keepingTabId: String? = nil) {
        guard webViews.count > Self.maximumLiveWebViews else { return }

        let candidates = activationOrder.filter { $0 != activeTabId && $0 != keepingTabId }
        let orderedVictims = candidates.filter { tab(id: $0)?.pinned != true }
            + candidates.filter { tab(id: $0)?.pinned == true }

        var excess = webViews.count - Self.maximumLiveWebViews
        for victim in orderedVictims {
            guard excess > 0 else { return }
            if discardWebView(for: victim) {
                excess -= 1
            }
        }
    }

    /// Called on a memory warning.
    public func handleMemoryPressure() {
        let backgroundTabs = activationOrder.filter { $0 != activeTabId }
        let victims = backgroundTabs.filter { tab(id: $0)?.pinned != true }
        for victim in victims {
            discardWebView(for: victim)
        }
        // WebKit's own caches are the other half of the same response.
        WKWebsiteDataStore.default().removeData(
            ofTypes: [WKWebsiteDataTypeMemoryCache],
            modifiedSince: Date(timeIntervalSince1970: 0)
        ) {}
    }

    // MARK: - Audio state

    public func setAudible(_ audible: Bool, id: String) {
        tab(id: id)?.audible = audible
    }

    public func setMuted(_ muted: Bool, id: String) {
        guard let tab = tab(id: id) else { return }
        tab.muted = muted

        guard let webView = webViews[id] else { return }
        if muted {
            // `WKWebView` has no per-view mute API; the public options are
            // inline playback and the audio session, neither of which is
            // per-tab. Muting is therefore done in the page, which is also what
            // makes it reversible and what keeps a second tab's audio playing.
            webView.evaluateJavaScript(Self.muteAllMediaScript)
        } else {
            webView.evaluateJavaScript(Self.unmuteAllMediaScript)
        }
    }

    /// Silences every media element and keeps new ones silenced.
    private static let muteAllMediaScript = """
    (function () {
      if (window.__velaMediaMuteInstalled) { return; }
      window.__velaMediaMuteInstalled = true;
      var elements = document.querySelectorAll('video, audio');
      for (var i = 0; i < elements.length; i++) { elements[i].muted = true; }
      // A site can attach media after load, so the property is also overridden
      // rather than only applied to what exists now.
      var nativePlay = HTMLMediaElement.prototype.play;
      HTMLMediaElement.prototype.play = function () {
        try { this.muted = true; } catch (_error) {}
        return nativePlay.apply(this, arguments);
      };
    })();
    """

    private static let unmuteAllMediaScript = """
    (function () {
      var elements = document.querySelectorAll('video, audio');
      for (var i = 0; i < elements.length; i++) { elements[i].muted = false; }
    })();
    """

    // MARK: - Persistence

    /// Drops every retained trace of the strip for 不保留标签页.
    ///
    /// Called when the switch is turned on and at launch while it is on. The
    /// open tabs stay exactly as they are — the switch is about what survives
    /// the session, not about closing what the user is using.
    public func discardRetainedTabData() {
        clearRecentlyClosed()
        previews.removeAll()
    }

    /// Drops the recently-closed list in memory and on disk.
    ///
    /// Called when 记录最近关闭的标签页 is turned off. The list holds page
    /// titles and addresses, and the switch asks the browser not to keep them;
    /// the session and the page pictures belong to the other switches and are
    /// left alone.
    public func clearRecentlyClosed() {
        recentlyClosed.removeAll()
        try? sessionRepository?.clearRecentlyClosed(privacyMode: .regular)
        try? sessionRepository?.clearRecentlyClosed(privacyMode: .private)
    }

    /// The write is
    /// fire-and-forget: a session save must never block a navigation.
    public private(set) var sessionSaveError: String?

    /// Coalesces frequent tab/navigation mutations and writes the snapshot off
    /// the main actor so rapid page finishes and tab edits never block UI frames.
    public func schedulePersistSession() {
        guard persistsSession, sessionRepository != nil else { return }
        pendingSessionSaveTask?.cancel()
        pendingSessionSaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled, let self, self.persistsSession,
                  let repo = self.sessionRepository else { return }
            self.pendingSessionSaveTask = nil
            let snapshot = BrowserSessionSnapshot(
                tabs: self.tabs.map(\.record),
                activeTabId: self.activeTabId,
                tabSequence: self.tabs.count
            )
            let windowId = self.windowId
            self.sessionWriteQueue.async { [weak self] in
                do {
                    try repo.saveSession(snapshot, windowId: windowId)
                    Task { @MainActor [weak self] in
                        self?.sessionSaveError = nil
                    }
                } catch {
                    let message = error.localizedDescription
                    Task { @MainActor [weak self] in
                        self?.sessionSaveError = message
                    }
                }
            }
        }
    }

    /// Immediately flushes the current tab session synchronously (used on app
    /// backgrounding, private session termination, and direct persistence checks).
    public func persistSession() {
        pendingSessionSaveTask?.cancel()
        pendingSessionSaveTask = nil
        guard persistsSession, let sessionRepository else { return }
        let snapshot = BrowserSessionSnapshot(
            tabs: tabs.map(\.record),
            activeTabId: activeTabId,
            tabSequence: tabs.count
        )
        do {
            try sessionRepository.saveSession(snapshot, windowId: windowId)
            sessionSaveError = nil
        } catch { sessionSaveError = error.localizedDescription }
    }

    /// Enters 无痕模式's browsing surface: the private home tab, created when
    /// the mode has none. The visible half of turning the mode on.
    public func enterPrivateBrowsing() {
        activateTab(id: availableHomeTab(privacyMode: .private).id)
    }

    /// Leaves 无痕模式 for the regular surface. The mode's exit is a routing
    /// change, not the wipe `endPrivateSession` performs — the private tabs
    /// stay until their own rule ends the session.
    public func exitPrivateBrowsing() {
        activateTab(id: availableHomeTab(privacyMode: .regular).id)
    }

    /// Clears private tabs and their records at the end of a private session.
    public func endPrivateSession() {
        closeAllTabs(privacyMode: .private, fillingWithHomeTab: false)
        recentlyClosed.removeAll { $0.privacyMode == .private }
        try? sessionRepository?.clearRecentlyClosed(privacyMode: .private)
        persistSession()
    }
}

/// How a tab identifies itself to sites.
///
/// Expressed as a recipe rather than a finished string, because the whole prefix
/// of the identifier belongs to WebKit and only its tail belongs to Vela. That
/// split is the point: it is what makes the identifier adapt to a new iOS without
/// a code change, which the previous implementation did not.
public struct BrowserWebIdentity: Equatable, Sendable {
    public var applicationNameForUserAgent: String?

    /// An explicitly chosen User-Agent, or nil to use the WebKit identity.
    public var customUserAgent: String?

    /// Whether the page should be laid out as a desktop document.
    ///
    /// The identifier and this flag are two halves of one claim. WebKit picks
    /// the *rendering* — the viewport it makes, `navigator.platform`, the
    /// `100vh` it reports — from a page preference, not from the header
    /// string; setting only `customUserAgent` told a site it was a Mac while
    /// changing nothing about how the document was laid out. The coordinator
    /// maps this onto `WKWebpagePreferences.preferredContentMode`, which is
    /// the same switch Safari's 请求桌面网站 uses.
    public var isDesktop: Bool
    public var usesRecommendedContentMode: Bool

    var contentMode: WKWebpagePreferences.ContentMode {
        if usesRecommendedContentMode { return .recommended }
        return isDesktop ? .desktop : .mobile
    }

    public init(
        applicationNameForUserAgent: String? = nil,
        customUserAgent: String? = nil,
        isDesktop: Bool = false,
        usesRecommendedContentMode: Bool = false
    ) {
        self.applicationNameForUserAgent = applicationNameForUserAgent
        self.customUserAgent = customUserAgent
        self.isDesktop = isDesktop
        self.usesRecommendedContentMode = usesRecommendedContentMode
    }
}
