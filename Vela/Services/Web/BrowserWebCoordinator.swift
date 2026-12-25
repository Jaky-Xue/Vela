//
//  BrowserWebCoordinator.swift
//  Vela
//
//  Owns every `WKWebView` interaction: configuration, navigation policy,
//  window-open handling, permissions, downloads and script messages.
//
//  All of it is one object because WebKit asks for it that way. A web view's
//  delegates come as a small set of protocols — `WKNavigationDelegate`,
//  `WKUIDelegate`, `WKScriptMessageHandler` — and all of them need the same tab
//  registry and the same services, so splitting them would only mean passing
//  that state around.
//
//  The values the delegates produce go somewhere else. Anything the shell renders
//  and the user answers lives on `WebPageOverlays`, so a view showing a dialog
//  observes the dialog rather than the engine.
//
//  Concurrency note: the delegate methods are `nonisolated` and hop to the main
//  actor before touching state. WebKit calls them on the main thread anyway, but
//  saying so explicitly keeps the class correct under strict concurrency rather
//  than relying on an unstated guarantee.
//

import Foundation
import Network
import UIKit
import WebKit
import Observation

@MainActor
@Observable
public final class BrowserWebCoordinator: NSObject {
    // MARK: - Collaborators

    let settings: SettingsService
    let contentBlocker: ContentBlocker
    private let attachedContentRules = NSMapTable<WKUserContentController, WKContentRuleList>.weakToStrongObjects()
    /// The 跟踪保护 list attached to each controller, tracked apart from the ad
    /// filter so either can change without disturbing the other.
    private let attachedTrackingRules = NSMapTable<WKUserContentController, WKContentRuleList>.weakToStrongObjects()
    /// HTTPS 优先: the cleartext address each tab's in-flight upgrade replaced,
    /// so a failed secure attempt can fall back to it exactly once.
    @ObservationIgnored var httpsUpgradeOrigins: [String: URL] = [:]
    /// Hosts that failed an HTTPS upgrade this launch and are loaded as asked.
    @ObservationIgnored var httpsUpgradeExemptHosts: Set<String> = []
    let history: HistoryService
    let downloads: DownloadService
    let userScripts: UserScriptRepository
    /// The shared record of permission answers, written on every decision.
    let permissionAudit: PermissionAuditService
    /// Queries and requests real iOS OS permissions.
    let systemPermissions: SystemPermissionService
    /// The shared record of external application jump requests.
    let externalNavigationAudit: ExternalNavigationAuditService
    weak var tabManager: TabManager?
    var downloadWindowId: String?
    var downloadPrivateSessionId: String?

    func downloadBoundary(for tab: BrowserTabState) -> BrowserDataBoundary {
        BrowserDataBoundary(profileId: tab.profileId, dataScope: tab.dataScope,
                            privacyMode: tab.privacyMode, windowId: downloadWindowId,
                            privateSessionId: tab.privacyMode == .private ? downloadPrivateSessionId : nil)
    }

    /// The structured record of what happened to each navigation. In memory
    /// only; see `NavigationLog`.
    public let navigationLog: NavigationLog

    /// The values the shell renders over a page. Owned by the environment and
    /// handed in, so a view can observe one dialog without observing the engine.
    public let overlays: WebPageOverlays

    /// Opens a tab a user script asked for with `GM_openInTab`. Set by the
    /// environment, because the tab manager lives there.
    public var userScriptOpenTabHandler: ((URL, Bool, BrowserSessionPrivacyMode) -> Void)?

    /// In-flight `GM_xmlhttpRequest` tasks, keyed by script and request id.
    var userScriptXHRTasks: [String: Task<Void, Never>] = [:]
    /// The per-tab object store behind `GM_getTab` / `GM_saveTab` / `GM_getTabs`.
    var userScriptTabStates: [String: String] = [:]
    /// Fresh isolated world per script and navigation; old documents lose authority.
    var userScriptWorlds: [String: String] = [:]
    var userScriptFrames: [String: WKFrameInfo] = [:]
    var manualHideFrames: [String: WKFrameInfo] = [:]
    var userScriptVersions: [String: Date] = [:]
    let preparedUserScriptSources: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.totalCostLimit = 32_000_000
        cache.countLimit = 32
        return cache
    }()
    var userScriptCommandFrames: [String: WKFrameInfo] = [:]
    /// In-memory GM storage overlay for private tabs (read-through from regular
    /// storage, write-isolated per private session; discarded when the session ends).
    var privateUserScriptStorageOverrides: [String: [String: String?]] = [:]
    var privateUserScriptStorageRevisions: [String: Int] = [:]
    var cachedEnabledScripts: [InstalledUserScriptState]?
    @ObservationIgnored private let userScriptValueObserver = UserScriptValueObserver()
    @ObservationIgnored let userScriptPolicyObserver = UserScriptValueObserver()
    @ObservationIgnored private let proxyObserver = NotificationObserverToken()
    @ObservationIgnored private var lastAppliedProxyConfigVersion: UInt64?

    /// What is known about the navigation each live web view is running.
    ///
    /// Keyed by web-view identity rather than by tab, because that is what WebKit
    /// identifies a callback by — the tab is only reachable through it. The
    /// `WKNavigation` object is the correlation the app needs and WebKit does
    /// hand out: it is passed to `didCommit`, `didFinish` and both failure
    /// callbacks, and it is the same object for all of them. Comparing it by
    /// identity is how a callback from a navigation that has been superseded is
    /// recognised as stale — which a URL comparison cannot do, because two
    /// navigations to the same URL are indistinguishable by URL and a redirect
    /// changes the URL mid-navigation.
    struct NavigationTrace {
        /// Held weakly and checked by identity on every lookup. The dictionary is
        /// keyed by `ObjectIdentifier`, and an identifier is only unique among
        /// live objects.
        weak var webView: WKWebView?
        var navigation: WKNavigation?
        /// The id assigned when this navigation started, recorded on the tab and
        /// in every log entry for it.
        var serial: Int
        var startedAt: Date
        /// The URL the navigation was for when it started.
        var url: String
    }

    var traces: [ObjectIdentifier: NavigationTrace] = [:]
    var nextNavigationSerial = 1

    /// The non-persistent data store every private tab in this window shares.
    ///
    /// Created on the first private web view and reused for the rest of the
    /// window's private session. `WKWebsiteDataStore.nonPersistent()` returns a
    /// new store on every call, so building one per configuration gave every
    /// private tab its own cookie jar: a link opened from a private tab arrived
    /// logged out, and the end-of-session cleanup had no store to clear. One
    /// store per window makes the window's private tabs one session; the window
    /// is also the unit whose tabs, `windowId` and end-of-session cleanup are
    /// already scoped together.
    private var sharedPrivateDataStore: WKWebsiteDataStore?

    /// The URLs this coordinator is re-issuing to strip their app-link
    /// permission.
    ///
    /// A navigation the web view starts itself carries no app-link permission;
    /// the per-tab URL is how the re-issued load is recognised on its way back through
    /// the policy callback and allowed as the plain web navigation it is,
    /// rather than being rewritten again — which would loop forever.
    var pendingAppLinkReloads: [String: String] = [:]

    /// Answers the user gave without choosing "以后对这个网站都这样".
    ///
    /// Keyed by host and kind. Held for the life of the process, which is the
    /// session a browser is; a relaunch asks again. A site rule stored in
    /// settings takes precedence over this map.
    var permissionSessionDecisions: [String: SitePermissionRule] = [:]

    /// The web views whose page reported a video in the system player's
    /// full-screen presentation.
    ///
    /// Held weakly — a closed tab's web view must not be kept alive by this —
    /// and cleared when the web view starts a navigation, because a page that
    /// goes away with the player up never gets to report that it ended.
    @ObservationIgnored
    var fullscreenMediaWebViews = NSHashTable<WKWebView>.weakObjects()

    /// The keyboard observer that keeps a full-screen film clear of the
    /// keyboard. Boxed so the token is removed with the coordinator.
    @ObservationIgnored
    private let fullscreenKeyboardObserver = NotificationObserverToken()

    public init(
        overlays: WebPageOverlays,
        settings: SettingsService,
        contentBlocker: ContentBlocker,
        history: HistoryService,
        downloads: DownloadService,
        userScripts: UserScriptRepository,
        permissionAudit: PermissionAuditService,
        systemPermissions: SystemPermissionService? = nil,
        externalNavigationAudit: ExternalNavigationAuditService? = nil,
        navigationLog: NavigationLog
    ) {
        self.overlays = overlays
        self.settings = settings
        self.contentBlocker = contentBlocker
        self.history = history
        self.downloads = downloads
        self.userScripts = userScripts
        self.permissionAudit = permissionAudit
        self.systemPermissions = systemPermissions ?? SystemPermissionService()
        self.externalNavigationAudit = externalNavigationAudit ?? ExternalNavigationAuditService()
        self.navigationLog = navigationLog
        super.init()
        observeScriptPolicy()
        proxyObserver.token = NotificationCenter.default.addObserver(
            forName: .velaProxySettingsChanged, object: nil, queue: nil
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncProxyToPrivateDataStore()
            }
        }
        fullscreenKeyboardObserver.token = NotificationCenter.default.addObserver(
            forName: UIResponder.keyboardWillShowNotification, object: nil, queue: nil
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.dismissKeyboardOverFullscreenMedia()
            }
        }
        userScriptValueObserver.token = NotificationCenter.default.addObserver(
            forName: .velaScriptValueChanged, object: nil, queue: nil
        ) { [weak self] notification in
            let repository = notification.object as? UserScriptRepository
            let scriptId = notification.userInfo?["scriptId"] as? String ?? ""
            let key = notification.userInfo?["key"] as? String ?? ""
            let value = notification.userInfo?["value"] as? String ?? ""
            let origin = notification.userInfo?["origin"] as? String ?? ""
            let removed = notification.userInfo?["removed"] as? Bool ?? false
            let reset = notification.userInfo?["reset"] as? Bool ?? false
            let revision = notification.userInfo?["revision"] as? Int ?? 0
            Task { @MainActor [weak self] in
                guard let self, repository === self.userScripts else { return }
                self.broadcastUserScriptValue(scriptId: scriptId, key: key, value: value,
                                              origin: origin, removed: removed, reset: reset, revision: revision)
            }
        }
    }

    public func attach(tabManager: TabManager) {
        self.tabManager = tabManager
    }

    /// Releases the per-tab work a user script left behind.
    ///
    /// Called from `TabManager.onWillCloseTab`. XHR tasks are keyed by tab so
    /// a closed tab's requests stop instead of holding its web view until a
    /// timeout; the GM tab state and menu commands belong to the document and
    /// are meaningless without it.
    func cleanupClosedTab(_ tab: BrowserTabState) {
        cancelPendingPrompts(forTabId: tab.id)
        pendingAppLinkReloads.removeValue(forKey: tab.id)
        httpsUpgradeOrigins.removeValue(forKey: tab.id)
        let prefix = "\(tab.id)|"
        for key in Array(userScriptXHRTasks.keys) where key.hasPrefix(prefix) {
            userScriptXHRTasks.removeValue(forKey: key)?.cancel()
        }
        userScriptWorlds = userScriptWorlds.filter { !$0.key.hasPrefix(prefix) }
        userScriptVersions = userScriptVersions.filter { !$0.key.hasPrefix(prefix) }
        userScriptCommandFrames = userScriptCommandFrames.filter { !$0.key.hasPrefix(prefix) }
        userScriptFrames = userScriptFrames.filter { !$0.key.hasPrefix(prefix) }
        manualHideFrames = manualHideFrames.filter { !$0.key.hasPrefix(prefix) }
        overlays.userScriptRuntimeErrors = overlays.userScriptRuntimeErrors.filter { !$0.key.hasPrefix(prefix) }
        userScriptTabStates.removeValue(forKey: tab.id)
        history.clearTabChain(tabId: tab.id)
        overlays.userScriptMenuCommands.removeAll { $0.tabId == tab.id }
        if let webView = tabManager?.webView(for: tab.id) {
            traces.removeValue(forKey: ObjectIdentifier(webView))
        }
    }

    // MARK: - Element picker

    /// Arms the picker on the page already on screen.
    ///
    /// Evaluating the script here instead of reloading the page keeps the
    /// user's scroll position and the document they were reading; the reload
    /// was only ever a way to get the script injected, and a direct evaluation
    /// does the same job. The script is also added to the next navigation's
    /// configuration while the picker stays armed.
    public func armElementPicker(in webView: WKWebView?) {
        overlays.isElementPickerArmed = true
        webView?.evaluateJavaScript(WebPageScripts.elementPickerScript)
    }

    public func disarmElementPicker(in webView: WKWebView?) {
        overlays.isElementPickerArmed = false
        webView?.evaluateJavaScript(WebPageScripts.stopElementPickerScript)
    }

    /// The `id` of the style element manual hides are written into.
    static let manualHideStyleIdentifier = "org.vela.browser.manual-hide"

    /// The CSS for a host's manual hides, or nil when it has none.
    ///
    /// Selectors containing a brace are skipped rather than allowed to break
    /// out of the declaration block.
    private func manualHideSelectorJSON(for host: String) -> String? {
        let selectors = settings.manualElementHide.effectiveSelectors(for: host)
            .filter { !$0.contains("{") && !$0.contains("}") }
        guard !selectors.isEmpty else { return nil }
        guard let data = try? JSONEncoder().encode(selectors) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Applies a host's manual hides to the document already on screen.
    ///
    /// The rule is already stored; this only updates the stylesheet. Reloading
    /// the page after a hide was the old behaviour, and it threw away the
    /// user's scroll position and any state the page held to achieve something
    /// a style element can do on the spot.
    public func applyManualElementHides(to webView: WKWebView?, host: String) {
        guard let webView, let tab = tab(for: webView) else { return }
        for (key, frame) in manualHideFrames where key.hasPrefix(tab.id + "|") {
            guard let currentHost = frame.request.url?.host else { continue }
            let token = String(key.split(separator: "|").last ?? "")
            let selectors = manualHideSelectorJSON(for: currentHost) ?? "[]"
            webView.evaluateJavaScript("if(window.__velaManualDocument === \(jsonLiteral(token))) window.__velaApplyManualCSS(\(selectors));", in: frame, in: .defaultClient) { _ in }
        }
    }

    // MARK: - Script message dispatch

    /// Routes a page message. One `switch` over the handler name, which is why
    /// the handlers are registered separately rather than multiplexed.
    fileprivate func handle(message: WKScriptMessage, from webView: WKWebView) {
        guard let tab = tabManager?.tabs.first(where: { tabManager?.webView(for: $0.id) === webView }) else {
            return
        }

        if message.name == "velaManualStyle", message.world == .defaultClient,
           let payload = message.body as? [String: Any], let token = payload["token"] as? String,
           UUID(uuidString: token) != nil, let url = message.frameInfo.request.url,
           ["http", "https"].contains(url.scheme ?? ""), let host = url.host {
            guard manualHideFrames.keys.filter({ $0.hasPrefix(tab.id + "|") }).count < 256 else { return }
            manualHideFrames[tab.id + "|" + token] = message.frameInfo
            guard let selectors = manualHideSelectorJSON(for: host) else { return }
            webView.evaluateJavaScript("if(window.__velaManualDocument === \(jsonLiteral(token))) window.__velaApplyManualCSS(\(selectors));", in: message.frameInfo, in: .defaultClient) { _ in }
            return
        }
        switch WebPageScripts.Handler(rawValue: message.name) {
        case .historyApi:
            handleHistoryApiMessage(message, tab: tab)
        case .scroll:
            handleScrollMessage(message, tab: tab, webView: webView)
        case .pageMetrics:
            handlePageMetricsMessage(message, tab: tab)
        case .elementPick:
            handleElementPickMessage(message, tab: tab)
        case .permissionAsk:
            handlePermissionAsk(message, webView: webView)
        case .mediaFullscreen:
            handleMediaFullscreenMessage(message, webView: webView)
        case .userScript:
            handleUserScriptMessage(message, tab: tab, webView: webView)
        case .console:
            handleConsoleMessage(message, tab: tab)
        case .none:
            break
        }
    }

    /// A single-page app changed its URL without navigating, so the tab's URL and
    /// the history both have to be updated, and the change recorded as a visit.
    func handleHistoryApiMessage(_ message: WKScriptMessage, tab: BrowserTabState) {
        guard let payload = message.body as? [String: Any],
              let kind = payload["kind"] as? String,
              let newUrl = payload["newUrl"] as? String,
              let url = URL(string: newUrl) else { return }

        // `init` fires before the document is committed and carries no real
        // change; treating it as a navigation would double-count the first page.
        guard kind != "init" else { return }

        tab.url = newUrl
        // A single-page app changed the address of the document it is showing,
        // so the displayed document's URL changed with it.
        tab.committedUrl = newUrl
        tab.isHome = false
        if !tab.lastGoodUrl.isEmpty {
            tab.lastGoodUrl = newUrl
        }

        let transition: HistoryTransition = kind == "pushState" ? .link : .reload
        history.recordVisit(
            url: url,
            title: tab.title,
            tabId: tab.id,
            boundary: tab.dataBoundary,
            transition: transition
        )

        // A history-API navigation changes the back/forward list without ever
        // producing a `didFinish`, so the toolbar would keep showing whatever
        // the last full load left there — which for a single-page app is "back
        // disabled" on a page that can in fact go back.
        syncNavigationAvailability(tab: tab, webView: webView(for: tab.id))
    }

    /// Copies WebKit's back/forward availability onto the tab.
    ///
    /// The single place that answers "can this tab go back", called from every
    /// event that can change the answer. WebKit owns the list; the tab only ever
    /// mirrors it, because the toolbar has to be able to read it as plain state.
    func syncNavigationAvailability(tab: BrowserTabState, webView: WKWebView?) {
        guard let webView else {
            // No live web view means no history: a discarded tab's back/forward
            // list went with it, so leaving the old flags set would offer a
            // button that does nothing.
            tab.canGoBack = false
            tab.canGoForward = false
            return
        }
        tab.canGoBack = webView.canGoBack
        tab.canGoForward = webView.canGoForward
    }

    func handleScrollMessage(_ message: WKScriptMessage, tab: BrowserTabState, webView: WKWebView) {
        // The reporter is attached to the top document only, and this guard is
        // what keeps a page that reports from a frame anyway — an older build's
        // injected script, a frame the host did not build — from overwriting
        // the position the tab is supposed to restore: a scrolling iframe's
        // `window.scrollY` has nothing to do with the tab's document.
        guard message.frameInfo.isMainFrame else { return }
        guard let payload = message.body as? [String: Any],
              let offset = payload["offsetY"] as? Double,
              offset.isFinite, tab.scrollOffsetY != offset else { return }
        tab.scrollOffsetY = offset
    }

    func handlePageMetricsMessage(_ message: WKScriptMessage, tab: BrowserTabState) {
        guard let payload = message.body as? [String: Any] else { return }
        if let find = payload["findResult"] as? [String: Any] {
            overlays.findResult = FindResult(
                count: find["count"] as? Int ?? 0,
                index: find["index"] as? Int ?? -1
            )
        }
        // The page's own background, sampled at the bottom edge of its
        // viewport. The value stays a string here — the model has no business
        // importing SwiftUI — and the shell falls back to the palette when it
        // cannot parse one.
        if let background = payload["pageBackground"] as? String,
           !background.isEmpty,
           tab.pageBackground != background {
            tab.pageBackground = background
        }
    }

    /// A page reported that a video entered or left a full-screen presentation.
    ///
    /// Two presentations reach this: the system player, which covers the page,
    /// and the page's own element fullscreen, which keeps the page on screen.
    /// The keyboard has no place over either one at the moment it opens — a
    /// text field the page focused before the film started, or one focused in
    /// another frame of the same page, can have its keyboard restored the first
    /// time the player's own controls take and release the first responder,
    /// which is what a tap on 倍速 looked like. The page's bridge blurs its own
    /// editors and refuses unasked focus; this side ends the editing the page
    /// cannot see, including a field in another frame.
    ///
    /// Only the system player is held for the life of the film: its page is
    /// invisible, so a keyboard raised then belongs to nothing. Element
    /// fullscreen draws the page, and a field the viewer taps there — a
    /// fullscreen player's comment box — keeps its keyboard.
    func handleMediaFullscreenMessage(_ message: WKScriptMessage, webView: WKWebView) {
        guard let payload = message.body as? [String: Any],
              let active = payload["active"] as? Bool else { return }
        if active {
            // The system player is what the page cannot be shown to be under.
            let native = payload["native"] as? Bool ?? true
            if payload["started"] as? Bool ?? true {
                webView.endEditing(true)
            }
            if native {
                fullscreenMediaWebViews.add(webView)
            } else {
                fullscreenMediaWebViews.remove(webView)
            }
        } else {
            fullscreenMediaWebViews.remove(webView)
        }
    }

    /// Keeps the keyboard off a full-screen film, whoever asked for it.
    func dismissKeyboardOverFullscreenMedia() {
        guard !fullscreenMediaWebViews.allObjects.isEmpty else { return }
        for webView in fullscreenMediaWebViews.allObjects {
            webView.endEditing(true)
        }
    }

    func handleElementPickMessage(_ message: WKScriptMessage, tab: BrowserTabState) {
        guard overlays.isElementPickerArmed,
              let payload = message.body as? [String: Any],
              let selector = payload["selector"] as? String,
              !selector.isEmpty else { return }

        overlays.isElementPickerArmed = false
        guard let host = URL(string: tab.url)?.host else { return }
        let count = payload["elementCount"] as? Int ?? 0
        overlays.elementPick = ElementPickResult(
            selector: selector,
            host: host,
            matchedElementCount: count,
            tagName: payload["tag"] as? String ?? "",
            textPreview: payload["text"] as? String ?? ""
        )
    }

    /// Writes from a script come back as messages. The store is the authority, so
    /// an inbound write is applied and the page's own copy is already up to date.


    func handleConsoleMessage(_ message: WKScriptMessage, tab: BrowserTabState) {
        // Console output is intentionally dropped. There is no element inspector
        // to read it, and buffering every console line of every page is a memory
        // cost with no reader.
    }

    // MARK: - External navigation

    /// Schemes whose only job is to leave the browser.
    ///
    /// A `tel:` or `mailto:` link that quietly did nothing would itself be a
    /// broken link, so these keep whatever policy the user configured.
    static let handoffSchemes: Set<String> = [
        "tel", "mailto", "sms", "facetime", "itms-apps", "maps", "applemaps"
    ]

    /// Decides whether a non-`http(s)` navigation should leave the browser.
    ///
    /// Called only for a scheme Vela does not load itself, so there is no
    /// internal scheme to filter out here.
    ///
    /// The prompt is only shown when the policy is `ask`; `block` silently drops
    /// and `allow` opens directly.
    func handleExternalScheme(_ url: URL, from webView: WKWebView, tab: BrowserTabState) {
        guard let scheme = url.scheme?.lowercased() else { return }

        let sourceURL = webView.url?.absoluteString ?? tab.url
        let host = URL(string: sourceURL)?.host ?? URL(string: tab.url)?.host ?? ""

        switch resolvedExternalPolicy(scheme: scheme, host: host) {
        case .allow:
            openExternalURL(
                url,
                sourceHost: host,
                sourceURL: sourceURL,
                isUniversalLink: false,
                isPrivate: tab.privacyMode == .private
            )
        case .block:
            if tab.privacyMode != .private {
                externalNavigationAudit.record(
                    sourceHost: host,
                    sourceURL: sourceURL,
                    targetURL: url,
                    isUniversalLink: false,
                    outcome: .blocked
                )
            }
        case .ask:
            overlays.presentOrEnqueue(.externalNavigation(ExternalNavigationRequest(
                url: url,
                sourceHost: host,
                sourceURL: sourceURL,
                isUniversalLink: false,
                tabId: tab.id
            )))
        }
    }

    /// Resolves the external-navigation policy for custom URL schemes.
    /// Explicit per-site exceptions always override the global three-mode default
    /// (`阻止` / `询问` / `允许`).
    func resolvedExternalPolicy(scheme: String, host: String) -> ExternalNavigationAppOpenPolicy {
        settings.externalNavigationPolicy(for: host)
    }

    /// Resolves the external-navigation policy for a Universal Link navigation.
    /// Checks an explicit rule on either the destination host or the current
    /// page host before falling back to the global default.
    func resolvedUniversalLinkPolicy(destinationHost: String?, sourceHost: String?) -> ExternalNavigationAppOpenPolicy {
        if let destinationHost, !destinationHost.isEmpty,
           settings.hasExplicitExternalNavigationRule(for: destinationHost) {
            return settings.externalNavigationPolicy(for: destinationHost)
        }
        if let sourceHost, !sourceHost.isEmpty,
           settings.hasExplicitExternalNavigationRule(for: sourceHost) {
            return settings.externalNavigationPolicy(for: sourceHost)
        }
        return settings.preferences.externalNavigationDefault
    }

    func openExternalURL(
        _ url: URL,
        sourceHost: String,
        sourceURL: String,
        isUniversalLink: Bool,
        isPrivate: Bool,
        onFallbackInBrowser: (@MainActor () -> Void)? = nil
    ) {
        let options: [UIApplication.OpenExternalURLOptionsKey: Any] = isUniversalLink
            ? [.universalLinksOnly: true]
            : [:]

        UIApplication.shared.open(url, options: options) { [weak self] success in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if success {
                    if !isPrivate {
                        self.externalNavigationAudit.record(
                            sourceHost: sourceHost,
                            sourceURL: sourceURL,
                            targetURL: url,
                            isUniversalLink: isUniversalLink,
                            outcome: .opened
                        )
                    }
                    return
                }

                if let onFallbackInBrowser {
                    if !isPrivate {
                        self.externalNavigationAudit.record(
                            sourceHost: sourceHost,
                            sourceURL: sourceURL,
                            targetURL: url,
                            isUniversalLink: isUniversalLink,
                            outcome: .stayedInBrowser
                        )
                    }
                    onFallbackInBrowser()
                } else {
                    if !isPrivate {
                        self.externalNavigationAudit.record(
                            sourceHost: sourceHost,
                            sourceURL: sourceURL,
                            targetURL: url,
                            isUniversalLink: isUniversalLink,
                            outcome: .failedNotInstalled
                        )
                    }
                    let appName = ExternalAppDirectory.appName(for: url)
                    self.overlays.externalNavigationNotice = "未能打开「\(appName)」，设备上可能未安装该应用或系统拒绝了跳转。"
                }
            }
        }
    }

    // MARK: - Universal links

    /// Hosts whose page URLs double as another app's universal links.
    ///
    /// These are the sites where tapping any link makes WebKit hand the
    /// navigation to an installed app instead of loading the web page: the
    /// domains register their own page URLs in the system's app-site
    /// association, and WebKit follows a user-tapped link to them straight
    /// into the app — 抖音, 哔哩哔哩, 微博 and the rest of the majors whose
    /// web version the user is asking to stay on. The custom-scheme deep
    /// links such pages also fire are already blocked by
    /// `resolvedExternalPolicy`; this list closes the universal-link road,
    /// which has no policy prompt of its own to decline.
    ///
    /// Matching is domain-or-subdomain: `douyin.com` covers `www.douyin.com`
    /// and `v.douyin.com`. A host not on the list keeps WebKit's own
    /// behaviour, which is the correct one for sites nobody has complained
    /// about — the association check needs a server round trip the app
    /// cannot make for the whole web, so a curated list is what "the sites
    /// where this happens" can honestly mean.
    static let registeredAppLinkDomains: [String] = [
        // 抖音 / 头条 / 西瓜
        "douyin.com", "iesdouyin.com", "snssdk.com", "toutiao.com", "ixigua.com",
        // 哔哩哔哩（b23.tv 是它的短链域）
        "bilibili.com", "b23.tv",
        // 微博 / 知乎 / 小红书
        "weibo.com", "weibo.cn", "t.cn", "zhihu.com", "xiaohongshu.com", "xhslink.com",
        // 淘宝 / 京东 / 拼多多
        "taobao.com", "tmall.com", "tb.cn", "jd.com", "3.cn",
        "pinduoduo.com", "yangkeduo.com",
        // 快手 / 美团 / 大众点评 / 网易
        "kuaishou.com", "chenzhongtech.com", "meituan.com", "dianping.com", "163.com",
    ]

    /// True when the host is, or belongs to, a registered app-link domain.
    ///
    /// Pure on a string, so it carries no isolation: the policy callback runs
    /// on the main actor and the tests run off it, and neither should have to
    /// care about the other.
    nonisolated static func isRegisteredAppLinkHost(_ host: String?) -> Bool {
        guard let host, !host.isEmpty else { return false }
        let lowered = host.lowercased()
        return registeredAppLinkDomains.contains { domain in
            lowered == domain || lowered.hasSuffix(".\(domain)")
        }
    }

    /// Rewrites a navigation so it lands on the web page instead of in an app.
    ///
    /// WebKit opens an app for a user-tapped universal link only when the
    /// navigation it was allowed to make may open app links — a load the web
    /// view starts itself carries no such permission. So the tap's navigation
    /// is cancelled before WebKit consults the association and the same URL is
    /// requested again through `load`, which arrives as the plain web page.
    /// The cancellation happens before any request goes out, so the rewrite
    /// costs no second fetch.
    func rewriteAppLink(_ url: URL, in webView: WKWebView, tab: BrowserTabState, type: String) {
        pendingAppLinkReloads[tab.id] = url.absoluteString
        log(
            tab: tab,
            event: .appLink,
            url: url.absoluteString,
            type: type,
            outcome: .cancelled
        )
        let request = URLRequest(url: url)
        // Off the policy callback's own turn: the decision to cancel has to be
        // delivered before a new load starts on the same web view.
        Task { @MainActor in
            webView.load(request)
        }
    }

    /// Opens an external URL, stays in browser, and optionally remembers the decision.
    public func confirmExternalNavigation(allow: Bool, remember: Bool) {
        guard let request = overlays.externalNavigation else { return }
        overlays.externalNavigation = nil
        defer { overlays.schedulePromotion() }

        let isPrivate = tabManager?.tab(id: request.tabId)?.privacyMode == .private
        let rememberHost = request.sourceHost.isEmpty ? (request.url.host ?? "") : request.sourceHost
        if remember, !isPrivate, !rememberHost.isEmpty {
            settings.setExternalNavigationRule(
                host: rememberHost,
                policy: allow ? .allow : .block
            )
        }
        if allow {
            openExternalURL(
                request.url,
                sourceHost: request.sourceHost,
                sourceURL: request.sourceURL,
                isUniversalLink: request.isUniversalLink,
                isPrivate: isPrivate,
                onFallbackInBrowser: request.onStayInBrowser
            )
        } else {
            if !isPrivate {
                externalNavigationAudit.record(
                    sourceHost: request.sourceHost,
                    sourceURL: request.sourceURL,
                    targetURL: request.url,
                    isUniversalLink: request.isUniversalLink,
                    outcome: request.isUniversalLink ? .stayedInBrowser : .blocked
                )
            }
            request.onStayInBrowser?()
        }
    }

    public func dismissExternalNavigation() {
        confirmExternalNavigation(allow: false, remember: false)
    }

    // MARK: - Find in page

    /// Highlights `query` in the active page and steps through its matches.
    ///
    /// The match list and the position live on the page; this only carries the
    /// query and the direction, so a step cannot disagree with the count the
    /// find bar is showing. `reset` is what a changed query passes: start at
    /// its first match instead of continuing from the previous query's
    /// position.
    public func findInPage(_ query: String, forward: Bool = true, reset: Bool = false) {
        guard let tab = tabManager?.activeTab,
              let webView = tabManager?.webView(for: tab.id) else { return }
        webView.evaluateJavaScript(
            WebPageScripts.findInPageScript(query: query, forward: forward, reset: reset)
        )
    }

    public func clearFindInPage() {
        guard let tab = tabManager?.activeTab,
              let webView = tabManager?.webView(for: tab.id) else { return }
        webView.evaluateJavaScript(WebPageScripts.clearFindInPageScript)
        overlays.findResult = FindResult(count: 0, index: -1)
    }

    /// Recomputes the user scripts attached to a web view for the page it is
    /// about to load.
    ///
    /// WebKit copies the content controller's scripts when the document starts
    /// loading, and the navigation policy callback runs before that, so this is
    /// the last point at which the set can be corrected for the page being
    /// visited. It runs for every main-frame navigation — including a reload —
    /// which is what lets a script installed a moment ago take effect without
    /// rebuilding the web view.
    @MainActor
    func refreshUserScripts(webView: WKWebView, tab: BrowserTabState, url: URL) {
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        attachPageScripts(to: controller, tab: tab, url: url)
    }

}

// MARK: - Configuration providing

extension BrowserWebCoordinator: BrowserWebViewConfigurationProviding {
    private static let documentStartBridges = [
        WKUserScript(source: WebPageScripts.permissionBridge, injectionTime: .atDocumentStart, forMainFrameOnly: true),
        WKUserScript(source: WebPageScripts.historyApiBridge, injectionTime: .atDocumentStart, forMainFrameOnly: true),
        WKUserScript(source: WebPageScripts.fullscreenBridge, injectionTime: .atDocumentStart, forMainFrameOnly: false)
    ]
    private static let dntUserScript = WKUserScript(
        source: """
        (function () {
          try {
            Object.defineProperty(navigator, 'doNotTrack', {
              get: function () { return '1'; },
              configurable: true
            });
          } catch (_e) {}
        })();
        """,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: false
    )
    private static let forcedZoomScripts = [
        WKUserScript(source: WebPageScripts.gestureZoomViewportScript(enabled: true), injectionTime: .atDocumentStart, forMainFrameOnly: true),
        WKUserScript(source: WebPageScripts.gestureZoomViewportScript(enabled: true), injectionTime: .atDocumentEnd, forMainFrameOnly: true)
    ]
    private static let desktopViewportUserScript = WKUserScript(
        source: WebPageScripts.desktopViewportScript,
        injectionTime: .atDocumentEnd,
        forMainFrameOnly: true
    )
    private static let scrollReporterUserScript = WKUserScript(
        source: WebPageScripts.scrollReporter,
        injectionTime: .atDocumentEnd,
        forMainFrameOnly: true
    )
    private static let pageBackgroundReporterUserScript = WKUserScript(
        source: WebPageScripts.pageBackgroundReporter,
        injectionTime: .atDocumentEnd,
        forMainFrameOnly: true
    )
    private static let elementPickerUserScript = WKUserScript(
        source: WebPageScripts.elementPickerScript,
        injectionTime: .atDocumentEnd,
        forMainFrameOnly: true
    )
    private static let manualHideBootstrapSource = """
    (function(){
      window.__velaManualDocument = typeof crypto.randomUUID === 'function' ? crypto.randomUUID() : '10000000-1000-4000-8000-100000000000'.replace(/[018]/g,function(c){return (Number(c)^crypto.getRandomValues(new Uint8Array(1))[0]&15>>Number(c)/4).toString(16);});
      window.__velaApplyManualCSS = function(selectors) {
        var css=(selectors||[]).filter(function(selector){try{document.querySelector(selector);return true;}catch(_){return false;}}).map(function(selector){return selector+' {display:none!important;}';}).join('\\n');
        var apply=function(){
          if(!document.documentElement) return false;
          var style=document.getElementById('\(BrowserWebCoordinator.manualHideStyleIdentifier)');
          if(!style){style=document.createElement('style');style.id='\(BrowserWebCoordinator.manualHideStyleIdentifier)';document.documentElement.appendChild(style);}
          style.textContent=css;return true;
        };
        if(!apply()){var observer=new MutationObserver(function(){if(apply())observer.disconnect();});observer.observe(document,{childList:true,subtree:true});}
      };
      window.webkit.messageHandlers.velaManualStyle.postMessage({token:window.__velaManualDocument});
    })();
    """
    private static let manualHideMainFrameScript = WKUserScript(
        source: manualHideBootstrapSource,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: true,
        in: .defaultClient
    )
    private static let manualHideAllFramesScript = WKUserScript(
        source: manualHideBootstrapSource,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: false,
        in: .defaultClient
    )

    /// Attaches every page script a navigation needs: the browser's own
    /// bridges, the cosmetic filter for this host, and the user scripts that
    /// match this URL.
    ///
    /// The whole set is rebuilt per navigation because WebKit has no way to
    /// remove one user script — `removeAllUserScripts` is the only removal —
    /// and because the cosmetic filter and the user-script match belong to the
    /// page being loaded, not to the URL the web view happened to have when it
    /// was built.
    @MainActor
    private func attachPageScripts(
        to controller: WKUserContentController,
        tab: BrowserTabState,
        url: URL?
    ) {
        // Document-start scripts. Order matters: the history bridge has to be in
        // place before the page's own scripts can call pushState.
        //
        // The WebRTC guard goes first and into every frame. A page can open a
        // peer connection from an iframe, so a main-frame-only guard would
        // leave exactly the case an ad or tracking frame exploits covered.
        if let rtcGuard = WebRTCGuard.script(for: settings.webRTCProtection) {
            controller.addUserScript(
                WKUserScript(
                    source: rtcGuard,
                    injectionTime: .atDocumentStart,
                    forMainFrameOnly: false
                )
            )
        }

        if settings.preferences.webSecurity.sendDoNotTrack {
            controller.addUserScript(Self.dntUserScript)
        }

        // Limit each bridge to the frames where its work is needed.
        //
        // * Permissions belong to the top document.
        // * The history bridge writes the tab's address, and a frame's own
        //   `pushState` is not the page's address: the top document only.
        for script in Self.documentStartBridges {
            controller.addUserScript(script)
        }

        if settings.preferences.allowsPinchZoom {
            // Remove the page's own zoom lock before and after its markup is
            // parsed: the viewport meta usually arrives with the document.
            for script in Self.forcedZoomScripts {
                controller.addUserScript(script)
            }
        }
        // The layout this page is about to be given. The desktop viewport
        // rewrite below has to agree with it, and the identity is now decided
        // by WebKit's content mode rather than by a string this file writes.
        let pageIdentity = webIdentity(for: tab, url: url)

        // 桌面版: a `width=device-width` page is laid out at 1200 CSS pixels
        // and scaled to fit, so a 768–1024-wide iPad enters the site's desktop
        // breakpoints instead of its tablet ones. Added after the forced-zoom
        // rewrite so it runs last at each injection time; it keeps
        // `user-scalable=yes`, so the two features agree.
        if pageIdentity.contentMode == .desktop,
           settings.preferences.desktopViewportEnabled ?? false {
            // Document end, once the site's own viewport declaration has been
            // parsed. The script re-checks on DOMContentLoaded and load for a
            // meta a site adds later.
            controller.addUserScript(Self.desktopViewportUserScript)
        }
        // Main frame only: the toolbar reacts to the page scrolling, and a
        // frame scrolling inside the page is not the page scrolling. The
        // report also crosses the bridge, so a frame's report was both wrong
        // and a message the host had to reject.
        controller.addUserScript(Self.scrollReporterUserScript)
        // The page ends above the command bar, so the strip the bar sits in is
        // painted by the shell. This is what tells it which colour the page
        // itself uses there.
        controller.addUserScript(Self.pageBackgroundReporterUserScript)
        // The top document keeps the bridge so a newly picked element can be
        // hidden immediately. Frames only need it when manual rules exist at
        // all. The default empty rule set otherwise causes a native round trip
        // and a JavaScript evaluation for every iframe on every page.
        manualHideFrames = manualHideFrames.filter { !$0.key.hasPrefix(tab.id + "|") }
        let manualMainFrameOnly = settings.manualElementHide.sites.allSatisfy { $0.rules.isEmpty }
        controller.addUserScript(
            manualMainFrameOnly ? Self.manualHideMainFrameScript : Self.manualHideAllFramesScript
        )

        if overlays.isElementPickerArmed {
            controller.addUserScript(Self.elementPickerUserScript)
        }

        for (key, world) in userScriptWorlds where key.hasPrefix(tab.id + "|") {
            controller.removeScriptMessageHandler(forName: UserScriptInjector.messageHandlerName,
                                                   contentWorld: .world(name: world))
            userScriptWorlds.removeValue(forKey: key)
            userScriptVersions.removeValue(forKey: key)
        }
        for (key, task) in userScriptXHRTasks where key.hasPrefix(tab.id + "|") {
            task.cancel()
            userScriptXHRTasks.removeValue(forKey: key)
        }
        overlays.userScriptRuntimeErrors = overlays.userScriptRuntimeErrors.filter { !$0.key.hasPrefix(tab.id + "|") }
        userScriptCommandFrames = userScriptCommandFrames.filter { !$0.key.hasPrefix(tab.id + "|") }
        userScriptFrames = userScriptFrames.filter { !$0.key.hasPrefix(tab.id + "|") }
        // User scripts belong to this page, so the match is recomputed here,
        // for this URL, on every navigation. The one absolute exception is a
        // sign-in page: a user script that reads the DOM there reads a
        // password, and an installed script is the one piece of third-party
        // code the browser runs.
        if settings.preferences.allowsUserScripts(for: tab.privacyMode),
           let pageURL = url,
           !WebAccountProvider.isProtectedSignInHost(pageURL.host ?? "") {
            let installed: [InstalledUserScriptState]
            if let cached = cachedEnabledScripts {
                installed = cached
            } else {
                let loaded = (try? userScripts.enabledScripts()) ?? []
                cachedEnabledScripts = loaded
                installed = loaded
            }
            let injectable = installed.filter(UserScriptInjector.hasCompleteDependencies).sorted { lhs, rhs in
                if lhs.createdAt == rhs.createdAt { return lhs.id < rhs.id }
                return lhs.createdAt < rhs.createdAt
            }
            if !injectable.isEmpty {
                var worlds: [String: String] = [:]
                for script in injectable {
                    let key = tab.id + "|" + script.id
                    let name = "org.vela.script." + UUID().uuidString
                    worlds[script.id] = name
                    userScriptWorlds[key] = name
                    userScriptVersions[key] = script.updatedAt
                    controller.add(MessageBridge(coordinator: self), contentWorld: .world(name: name),
                                   name: UserScriptInjector.messageHandlerName)
                }
                let built = UserScriptInjector.makeUserScripts(
                    for: injectable,
                    url: pageURL,
                    valuesByScriptId: [:],
                    tabId: tab.id,
                    worldsByScriptId: worlds,
                    revisionsByScriptId: [:],
                    requiresNativeAuthorization: true
                )
                for script in built.scripts {
                    controller.addUserScript(script)
                }
            }
        }
    }

    // MARK: - Private browsing data

    /// The store private tabs in this window share, created on first use.
    ///
    /// The store belongs to one private session: `takePrivateWebsiteDataStoreForCleanup`
    /// removes it when that session ends or the next one begins, so the next
    /// private page creates a fresh instance. A web view from the ended session
    /// keeps its own reference to the old store, which is why the cleanup
    /// targets the taken instance rather than whatever the property points at
    /// next.
    func privateWebsiteDataStore() -> WKWebsiteDataStore {
        if let sharedPrivateDataStore { return sharedPrivateDataStore }
        let store = WKWebsiteDataStore.nonPersistent()
        store.proxyConfigurations = AppProxyRuntime.shared.webConfigurations
        sharedPrivateDataStore = store
        return store
    }

    private func syncProxyToPrivateDataStore() {
        let version = AppProxyRuntime.shared.configurationVersion
        if lastAppliedProxyConfigVersion == version { return }
        lastAppliedProxyConfigVersion = version
        let configs = AppProxyRuntime.shared.webConfigurations
        WKWebsiteDataStore.default().proxyConfigurations = configs
        sharedPrivateDataStore?.proxyConfigurations = configs
        if let tabManager {
            for webView in tabManager.allWebViews() {
                webView.configuration.websiteDataStore.proxyConfigurations = configs
            }
        }
    }

    /// Removes the current private store from service and returns it.
    ///
    /// Rotation happens before the store is emptied, not after: a private tab
    /// created while the old store is still being cleared must never be handed
    /// the store that is being emptied. The returned instance is the exact
    /// object the previous session's web views used, so the caller clears the
    /// right one even though `sharedPrivateDataStore` is already nil.
    ///
    /// A nil answer means no private web view was materialised in this window,
    /// or a concurrent end has already taken the store; in both cases there is
    /// nothing for this caller to clear.
    func takePrivateWebsiteDataStoreForCleanup() -> WKWebsiteDataStore? {
        clearPrivateUserScriptStorage()
        let store = sharedPrivateDataStore
        sharedPrivateDataStore = nil
        return store
    }

    /// Removes every kind of data from a store taken by
    /// `takePrivateWebsiteDataStoreForCleanup`.
    ///
    /// The private tabs must already be closed (`TabManager.endPrivateSession`)
    /// before this runs: this is the store those web views used, and clearing it
    /// while they were still loading would cancel their requests.
    func clearPrivateWebsiteData(_ store: WKWebsiteDataStore) async {
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            var resumed = false
            let finish: @MainActor () -> Void = {
                guard !resumed else { return }
                resumed = true
                continuation.resume()
            }
            store.removeData(
                ofTypes: types,
                modifiedSince: Date(timeIntervalSince1970: 0)
            ) {
                Task { @MainActor in finish() }
            }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(15))
                finish()
            }
        }
    }

    /// Ends the current private session's storage: the store is taken out of
    /// service first, then emptied.
    ///
    /// Lifecycle constraint: the retired store is unreachable from new sessions
    /// but its `removeData` may still be in flight when this returns to the
    /// caller's Task. If the process is suspended or killed before WebKit calls
    /// the completion handler, the retired store's memory is released with the
    /// process and no new session can read it. A strict wipe before process
    /// death would need a background task or a cleanup gate, which this method
    /// deliberately does not add.
    func clearPrivateWebsiteData() async {
        guard let store = takePrivateWebsiteDataStoreForCleanup() else { return }
        await clearPrivateWebsiteData(store)
    }

    /// Starts a new private session's storage.
    ///
    /// The current store, if any, is taken out of service and emptied; the next
    /// private web view creates a fresh one. The old store is unreachable from
    /// the new session even while its clear is still running.
    func beginNewPrivateSession() {
        clearPrivateUserScriptStorage()
        guard let store = takePrivateWebsiteDataStoreForCleanup() else { return }
        Task { await clearPrivateWebsiteData(store) }
    }

    /// Builds the configuration for a tab.
    ///
    /// Re-attaches the compiled rule list to every open web view.
    ///
    /// A web view copies its rule lists when it is built, so a list that
    /// finishes compiling after a page exists — the common case on a fresh
    /// launch, where the session can restore before the compile returns — has
    /// to be applied to the live controller. Editing it is what makes the next
    /// navigation, including a reload, filtered by the current list.
    public func reloadContentBlockerIntoOpenWebViews() {
        guard let tabManager else { return }
        for webView in tabManager.allWebViews() {
            guard let tab = tab(for: webView) else { continue }
            syncContentBlocker(forHost: URL(string: tab.url)?.host, in: webView)
        }
    }

    func updateContentRules(forHost host: String?, in controller: WKUserContentController) {
        Self.swapRuleList(
            contentBlocker.ruleList(forHost: host),
            in: controller,
            ledger: attachedContentRules
        )
        Self.swapRuleList(
            contentBlocker.trackingRuleList(forHost: host),
            in: controller,
            ledger: attachedTrackingRules
        )
    }

    /// Replaces the one list a ledger tracks on a controller, touching the
    /// controller only when the list actually changes.
    private static func swapRuleList(
        _ desired: WKContentRuleList?,
        in controller: WKUserContentController,
        ledger: NSMapTable<WKUserContentController, WKContentRuleList>
    ) {
        let current = ledger.object(forKey: controller)
        guard current !== desired else { return }

        if let current { controller.remove(current) }
        if let desired {
            controller.add(desired)
            ledger.setObject(desired, forKey: controller)
        } else {
            ledger.removeObject(forKey: controller)
        }
    }

    /// The two decisions that matter:
    ///
    /// * Data store. Private tabs share this window's non-persistent store,
    ///   which is what makes private mode real on iOS: cookies, cache and local
    ///   storage live in a store that is emptied when the session ends. An
    ///   ordinary tab keeps the default store.
    /// * Content rules. The compiled `WKContentRuleList` is attached here, per
    ///   navigation, because a list compiled after a web view existed is not
    ///   picked up retroactively.
    public func makeConfiguration(for tab: BrowserTabState) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()

        let dataStore = tab.privacyMode == .private
            ? privateWebsiteDataStore()
            : WKWebsiteDataStore.default()
        dataStore.proxyConfigurations = AppProxyRuntime.shared.webConfigurations
        configuration.websiteDataStore = dataStore

        let controller = WKUserContentController()
        configuration.userContentController = controller
        // 广告拦截. Attached before the first request, from the list compiled
        // at launch; a page whose host is whitelisted gets nothing.
        updateContentRules(forHost: URL(string: tab.url)?.host, in: controller)

        // Message handlers. The coordinator is the handler for all of them; the
        // name on the message decides the branch.
        for handler in WebPageScripts.Handler.allCases {
            guard handler.rawValue != UserScriptInjector.messageHandlerName else { continue }
            controller.add(MessageBridge(coordinator: self), name: handler.rawValue)
        }

        controller.add(MessageBridge(coordinator: self), contentWorld: .defaultClient, name: "velaManualStyle")

        attachPageScripts(to: controller, tab: tab, url: URL(string: tab.url))

        // Preferences. `javaScriptCanOpenWindowsAutomatically` stays false: a
        // page that opens a window without a user gesture is a popup, and popups
        // are routed through the new-tab path instead.
        let preferences = configuration.preferences
        preferences.javaScriptCanOpenWindowsAutomatically = false
        preferences.isFraudulentWebsiteWarningEnabled = true
        // `allowsAirPlayForMediaPlayback` is a macOS-only member of
        // `WKPreferences`; on iOS media playback is routed through the system
        // player, so there is no equivalent to set here.

        // Keep element fullscreen available for non-video requests and as a
        // fallback when the native media player cannot enter fullscreen.
        if #available(iOS 15.4, *) {
            preferences.isElementFullscreenEnabled = true
        }

        let identity = webIdentity(for: tab)
        // Only a compatibility identifier names an application suffix. A
        // system identity leaves the property alone, so WebKit's own suffix
        // survives; assigning nil here takes it away.
        if let applicationName = identity.applicationNameForUserAgent {
            configuration.applicationNameForUserAgent = applicationName
        }
        // The rendering half of the identity, set before the first request so a
        // tab's first page is laid out correctly rather than only after a
        // policy callback has run. The per-navigation callback in
        // `BrowserWebCoordinator+Navigation.swift` keeps it right when the
        // identity changes site by site.
        configuration.defaultWebpagePreferences.preferredContentMode =
            identity.contentMode

        configuration.allowsInlineMediaPlayback = true
        configuration.allowsPictureInPictureMediaPlayback = true
        // Audible playback requires a gesture. Silent media may autoplay.
        configuration.mediaTypesRequiringUserActionForPlayback = .audio

        // A description is what a `target="_blank"` popup inherits; without it
        // WebKit refuses to create the configuration at all.
        return configuration
    }

    /// How this tab identifies itself to sites.
    ///
    /// Read through the protocol rather than from the settings service at the
    /// web-view site, so there is exactly one place that answers "what does a tab
    /// look like to a site" and the per-tab and global paths cannot disagree.
    public func webIdentity(for tab: BrowserTabState) -> BrowserWebIdentity {
        webIdentity(for: tab, url: URL(string: tab.url))
    }

    /// The identity for a specific destination.
    ///
    /// A navigation in flight passes its own URL: the tab still names the page
    /// it is leaving when the policy callback runs, and a site that branches on
    /// the identifier has to be read from where the request is going.
    public func webIdentity(for tab: BrowserTabState, url: URL?) -> BrowserWebIdentity {
        let host = url?.host
        return BrowserUserAgent.identity(
            custom: settings.preferences.customUserAgent,
            // 桌面网站 is no longer a separate layout input: the string the
            // tab presents decides the layout, so this is only the fallback
            // for the automatic identity.
            prefersDesktop: false,
            // The host the tab is on or heading to — `load` writes the URL
            // before the web view exists, and `didCommit` keeps it current, so
            // a site that branches on the identifier is read from here.
            host: host,
            // The site's own 桌面/手机 choice, when it has one. Read on every
            // request, so clearing it takes effect on the next navigation.
            siteMode: host.flatMap { settings.siteDisplayMode(forPageHost: $0) }
        )
    }

    /// Applies 强制网页缩放 to a page that has just loaded or is on screen.
    ///
    /// The switch has no fixed factor: it removes the page's `user-scalable`
    /// and `maximum-scale` lock so the standard pinch gesture works. The
    /// scroll view's limits are configured by the host when the page is
    /// displayed; this only updates the document, for a live toggle.
    public func applyForcedZoom(to webView: WKWebView) {
        // The document side only: the host owns the scroll view's limits and
        // re-establishes them when the page changes.
        webView.evaluateJavaScript(
            WebPageScripts.gestureZoomViewportScript(
                enabled: settings.preferences.allowsPinchZoom
            ),
            completionHandler: nil
        )
    }

    /// The coordinator is both of these; WebKit holds them weakly, and the app
    /// environment is what keeps it alive.
    public var navigationDelegate: WKNavigationDelegate? { self }
    public var uiDelegate: WKUIDelegate? { self }

    /// A JSON literal for embedding a Swift string inside injected JavaScript.
    func jsonLiteral(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value]),
              let array = String(data: data, encoding: .utf8), array.count >= 2 else {
            return "\"\""
        }
        // JSON leaves the JavaScript line separators unescaped; inside a JS
        // string literal they would end the line and break the script, so they
        // are written as escapes here.
        return String(array.dropFirst().dropLast())
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }
}

// MARK: - History navigation

@MainActor
extension BrowserWebCoordinator {
    /// Goes back in the active tab's history.
    ///
    /// Returns false when there is nothing to go back to, which is the signal
    /// the shell uses to fall back to the home surface. Asking WebKit and then
    /// acting — rather than reading a flag the toolbar also reads — keeps the
    /// two from disagreeing: the button's enabled state is a hint, and this is
    /// the authority.
    ///
    /// A load still in flight is stopped first. WebKit's own step can be
    /// dropped while the navigation machinery is busy with a provisional
    /// request — the exact condition a slow, ad-heavy page is in when the user
    /// gives up on it and taps back — and a step that is silently swallowed
    /// reads as a dead button. The page being left is one the user asked to
    /// leave.
    @discardableResult
    public func goBack() -> Bool {
        guard let tab = tabManager?.activeTab,
              let webView = tabManager?.webView(for: tab.id),
              webView.canGoBack else { return false }
        if webView.isLoading { webView.stopLoading() }
        webView.goBack()
        return true
    }

    /// Goes forward in the active tab's history, under the same rule.
    @discardableResult
    public func goForward() -> Bool {
        guard let tab = tabManager?.activeTab,
              let webView = tabManager?.webView(for: tab.id),
              webView.canGoForward else { return false }
        if webView.isLoading { webView.stopLoading() }
        webView.goForward()
        return true
    }

    /// Re-reads the active tab's back/forward availability from WebKit.
    ///
    /// Called by the shell when the visible tab changes: the flags on a
    /// background tab were written whenever it last finished loading, and a tab
    /// whose web view was rebuilt in between would otherwise show the state of
    /// the web view that no longer exists.
    public func refreshNavigationAvailability() {
        guard let tab = tabManager?.activeTab else { return }
        syncNavigationAvailability(tab: tab, webView: tabManager?.webView(for: tab.id))
    }
}

// MARK: - Script message bridge

/// Holds a `NotificationCenter` observer token and removes it when the object
/// owning the box goes away.
final class NotificationObserverToken: @unchecked Sendable {
    var token: NSObjectProtocol?
    deinit { if let token { NotificationCenter.default.removeObserver(token) } }
}

/// Bridges a `WKScriptMessageHandler` back to the coordinator.
///
/// A separate object because `WKUserContentController` retains its handlers and
/// the coordinator is the one retained by the environment; routing through a
/// weak proxy would drop messages during startup.
private final class MessageBridge: NSObject, WKScriptMessageHandler {
    private weak var coordinator: BrowserWebCoordinator?

    init(coordinator: BrowserWebCoordinator) {
        self.coordinator = coordinator
        super.init()
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let webView = message.webView else { return }
        // Script delivery is documented main-thread, and `assumeIsolated`
        // exploits that for strict-concurrency correctness — but it traps the
        // process the moment the assumption breaks. Routing the off-main case
        // through a hop instead costs one Task on a path that never happens,
        // and turns a would-be crash into a slightly late message.
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                coordinator?.handle(message: message, from: webView)
            }
        } else {
            let webView = webView
            Task { @MainActor in
                coordinator?.handle(message: message, from: webView)
            }
        }
    }
}
