//
//  AppEnvironment.swift
//  Vela
//
//  One browser window's composition.
//
//  `AppServices` owns everything the process shares — database, settings,
//  history, bookmarks, downloads, the offline shelf. This object owns what a
//  single window owns: its tab session, its web views, its page overlays and
//  its navigation log. A Stage Manager window therefore
//  gets its own environment, built here from the shared services, instead of
//  sharing one tab strip with every other window.
//
//  The environment is `@Observable` like every other service. A view that reads
//  `env.settings` tracks the settings service itself: the Observation framework
//  records the property each view actually reads, however many hops down it
//  sits, so nothing here forwards change notifications.
//

import Foundation
import WebKit
import Observation

@MainActor
@Observable
public final class AppEnvironment {
    /// The process-wide services every window reads from.
    public let services: AppServices
    /// The `window_id` this window's tab session is stored under.
    public private(set) var privateDownloadSessionId = UUID().uuidString
    public let windowId: String

    /// The page overlays this window renders: dialogs, prompts, the file
    /// picker, the find bar.
    public let overlays: WebPageOverlays
    public let webCoordinator: BrowserWebCoordinator
    public let tabManager: TabManager
    /// Lightweight foreground main-thread stall detector (500 ms threshold),
    /// active only when `navigationLog.settings.enabled` is true.
    @ObservationIgnored public let hangMonitor: MainThreadHangMonitor
    /// The private session's novel shelf, created on demand and dropped when
    /// the session ends. It runs on its own in-memory database, so nothing it
    /// writes can reach the regular novel tables.
    private var privateNovelService: NovelLibraryService?

    /// Called synchronously at the start of an accepted private-session end,
    /// before tabs close. The shell uses it to take the private reader off the
    /// hierarchy first, so the reader's loader tasks and library are part of
    /// the shutdown's order rather than a later SwiftUI side effect.
    public var onPrivateSessionWillEnd: (() -> Void)?

    /// Bumped when a private session begins and when it ends. A reader created
    /// in an earlier generation compares its captured value against this one
    /// before writing or closing; the value, not a bare "is private" flag,
    /// keeps a late callback from touching the session that replaced it.
    public private(set) var privateNovelSessionGeneration = 0

    public init(
        services: AppServices,
        windowId: String = TabSessionRepository.defaultWindowId
    ) {
        self.services = services
        self.windowId = windowId

        let overlays = WebPageOverlays()
        self.overlays = overlays

        // The navigation record is inert: the diagnostics screen and the
        // startup watchers that fed it are gone, but the coordinator's log
        // parameter stays for the tests that read the record directly.
        let navigationLog = NavigationLog(settings: NavigationDiagnosticsSettings(enabled: false))

        let coordinator = BrowserWebCoordinator(
            overlays: overlays,
            settings: services.settings,
            contentBlocker: services.contentBlocker,
            history: services.history,
            downloads: services.downloads,
            userScripts: services.userScriptRepository,
            permissionAudit: services.permissionAudit,
            systemPermissions: services.systemPermissions,
            externalNavigationAudit: services.externalNavigationAudit,
            navigationLog: navigationLog
        )
        self.webCoordinator = coordinator

        self.tabManager = TabManager(
            configurationProvider: coordinator,
            sessionRepository: services.tabSessions,
            windowId: windowId
        )
        let weakCoordinator = coordinator
        let weakTabManager = self.tabManager
        self.hangMonitor = MainThreadHangMonitor(
            thresholdMs: MainThreadHangMonitor.defaultThresholdMs
        ) { [weak weakCoordinator, weak weakTabManager] durationMs in
            Task { @MainActor [weak weakCoordinator, weak weakTabManager] in
                guard let coordinator = weakCoordinator else { return }
                let tab = weakTabManager?.activeTab
                coordinator.navigationLog.recordHang(
                    durationMs: durationMs,
                    tabId: tab?.id ?? "",
                    navigationSerial: tab?.navigationSerial ?? 0,
                    phase: tab?.loadState ?? .idle,
                    url: tab?.url ?? ""
                )
            }
        }
        self.hangMonitor.setEnabled(navigationLog.settings.enabled)
        coordinator.downloadWindowId = windowId
        coordinator.downloadPrivateSessionId = privateDownloadSessionId
        services.downloads.beginPrivateSession(windowId: windowId, sessionId: privateDownloadSessionId)
        coordinator.attach(tabManager: tabManager)
        // The rule list may finish compiling after the session's web views
        // exist; this is what puts it on those pages too.
        services.contentBlocker.onChange = { [weak coordinator] in
            coordinator?.reloadContentBlockerIntoOpenWebViews()
        }
        tabManager.onPrivateSessionStarted = { [weak self] in
            self?.beginPrivateSession()
        }
        tabManager.onWillCloseTab = { [weak coordinator] tab in
            coordinator?.cleanupClosedTab(tab)
        }
        coordinator.userScriptOpenTabHandler = { [weak self] url, active, privacyMode in
            self?.tabManager.openTab(
                url: url,
                privacyMode: privacyMode,
                openSource: .webWindowOpen,
                activate: active
            )
        }
        services.bootOnce()
        bootWindow()
    }

    // MARK: - Shared services, forwarded

    public var database: BrowserDatabase { services.database }
    public var settings: SettingsService { services.settings }
    public var bookmarks: BookmarkService { services.bookmarks }
    public var homeFavorites: HomeFavoritesService { services.homeFavorites }
    public var history: HistoryService { services.history }
    public var downloads: DownloadService { services.downloads }
    public var permissionAudit: PermissionAuditService { services.permissionAudit }
    public var systemPermissions: SystemPermissionService { services.systemPermissions }
    public var externalNavigationAudit: ExternalNavigationAuditService { services.externalNavigationAudit }
    public var searchHistory: SearchHistoryRepository { services.searchHistory }
    public var userScripts: UserScriptService { services.userScripts }
    public var tabSessions: TabSessionRepository { services.tabSessions }
    public var novels: NovelLibraryService { services.novels }
    public var passwords: PasswordVaultService { services.passwords }
    public var offlinePages: OfflinePageService { services.offlinePages }
    public var proxy: AppProxyService { services.proxy }
    public var secureDns: SecureDnsService { services.secureDns }
    public var webdavSync: WebDAVSyncService { services.webdavSync }
    public var commands: BrowserCommandCenter { services.commands }
    public var startupError: String? { services.startupError }

    /// Enables or disables in-memory navigation & main-thread hang diagnostics.
    public func setDiagnosticsEnabled(_ enabled: Bool) {
        webCoordinator.navigationLog.settings.enabled = enabled
        hangMonitor.setEnabled(enabled)
    }

    // MARK: - Window startup

    /// Restores this window's own tab session, or opens its first home tab.
    ///
    /// The first window of a launch owns `window-main`; windows opened beside
    /// it have an identifier with no saved rows, so they start on the home
    /// surface. That is the intended difference between "the browser I
    /// relaunched" and "another window I just opened".
    private func bootWindow() {
        // Before the first tab exists: 无痕模式's routing decides what the
        // first launch's home surface is, and a restore's records carry their
        // own modes regardless of it.
        syncPrivateBrowsingRouting()

        let notRetained = settings.preferences.tabsNotRetained ?? false
        tabManager.persistsSession = !notRetained
        tabManager.singleTabOnly = notRetained
        tabManager.recordsRecentlyClosed = settings.preferences.recentlyClosedKept
        if tabManager.persistsSession,
           settings.preferences.restoreTabsOnLaunch,
           let snapshot = try? tabSessions.loadSession(windowId: windowId) {
            tabManager.restoreSession(snapshot)
        }
        // 不保留标签页 keeps nothing about the strip, so a launch with it on
        // clears what earlier launches left behind: no recently-closed rows and
        // no page pictures. Without this, turning the switch on only stopped
        // *new* records and left the old ones to be restored on screen.
        if !tabManager.persistsSession {
            tabManager.discardRetainedTabData()
        }
        // The recently-closed list is persisted, so a relaunch offers the
        // entries it saved. Private entries are loaded only when a private
        // session is actually open (restored tabs or the routing switch);
        // otherwise they are stale private metadata and are cleared.
        // A process can die before the private-session end hook runs. Private
        // download records and files have no business surviving that, so a
        // launch with no private session clears them before any window reads
        // the shared download service.
        if tabManager.persistsSession && tabManager.recordsRecentlyClosed {
            var records = (try? tabSessions.recentlyClosed(privacyMode: .regular)) ?? []
            let privateSessionIsOpen = !tabManager.privateTabs.isEmpty
                || (settings.preferences.privateBrowsingMode ?? false)
            if privateSessionIsOpen {
                records += (try? tabSessions.recentlyClosed(privacyMode: .private)) ?? []
            } else {
                try? tabSessions.clearRecentlyClosed(privacyMode: .private)
            }
            tabManager.restoreRecentlyClosed(records)
        } else {
            // 记录最近关闭 off: earlier launches' entries are dropped rather
            // than shown, exactly like 不保留标签页's own clear below.
            tabManager.clearRecentlyClosed()
        }
        if tabManager.tabs.isEmpty {
            // First launch, or a restore that produced nothing.
            let tab = tabManager.createTab()
            tabManager.activateTab(id: tab.id)
        }

        // A private session that was open when the app was quit must not put a
        // private page on screen before the owner has verified themselves.
        // The private tabs stay in the strip; only the landing surface moves
        // to the regular side, which is also what every entry point does.
        if settings.preferences.lockPrivateTabs,
           tabManager.activeTab?.privacyMode == .private {
            if let regular = tabManager.regularTabs.first {
                tabManager.activateTab(id: regular.id)
            } else {
                tabManager.activateTab(
                    id: tabManager.createTab(privacyMode: .regular, openSource: .restore).id
                )
            }
        }
    }

    /// Mirrors 无痕模式's preference onto the manager's new-page routing.
    ///
    /// The routing lives on the tab manager because that is where every
    /// creation entry point already lands; the preference lives in settings
    /// because that is where every toggle already lands. This one write is
    /// the bridge, called at startup and on every change of the switch.
    private func syncPrivateBrowsingRouting() {
        tabManager.newPagePrivacyMode = settings.preferences.privateBrowsingMode ?? false
            ? .private
            : .regular
    }

    /// Re-reads 无痕模式's routing after another window changed the switch.
    ///
    /// The preference is app-wide, but the routing lives on each window's tab
    /// manager; a window that did not make the change would otherwise keep
    /// opening regular tabs with the mode on.
    public func refreshPrivateBrowsingRouting() {
        syncPrivateBrowsingRouting()
    }

    /// Pushes 广告拦截 changes onto the open pages and reloads the active one,
    /// because a rule list only affects requests made after it is attached.
    public func applyContentBlockerSettings() {
        services.contentBlocker.noteSettingsChanged()
        if let tab = tabManager.activeTab {
            _ = tabManager.reload(tab: tab)
        }
    }

    // MARK: - Preferences with a window side effect

    /// Turns 不保留标签页 on or off.
    ///
    /// Enabling it immediately switches the tab manager to single-tab mode:
    /// only the active page stays alive, all other tabs and their web views
    /// are destroyed, any newly opened page replaces the previous one, and
    /// retained session/preview/recently-closed traces are cleared.
    public func setTabsNotRetained(_ notRetained: Bool) {
        settings.update { $0.tabsNotRetained = notRetained }
        tabManager.persistsSession = !notRetained
        tabManager.singleTabOnly = notRetained
        if notRetained {
            try? tabSessions.removeSession(windowId: windowId)
            tabManager.enforceSingleTabRetention()
        }
    }

    /// Turns 记录最近关闭的标签页 on or off.
    ///
    /// Turning it off drops the list in memory and on disk: the entries are
    /// page titles and addresses, and the switch asks the browser not to keep
    /// them any more. Turning it back on starts recording from the next close;
    /// entries already cleared do not come back.
    public func setRecordsRecentlyClosed(_ records: Bool) {
        settings.update { $0.keepsRecentlyClosedTabs = records }
        tabManager.recordsRecentlyClosed = records
        if !records {
            tabManager.clearRecentlyClosed()
        }
    }

    /// Turns 无痕模式 on or off: the routing flips, and the browser moves to
    /// the surface the mode names — the private home on the way in, the
    /// regular home on the way out of a private page.
    public func setPrivateBrowsingMode(_ on: Bool) {
        settings.update { $0.privateBrowsingMode = on }
        syncPrivateBrowsingRouting()
        if on {
            tabManager.enterPrivateBrowsing()
        } else if tabManager.activeTab?.privacyMode == .private {
            tabManager.exitPrivateBrowsing()
        }
    }

    // MARK: - Identity check for 无痕

    /// The outcome of the device-owner check that gates private content.
    public enum PrivateAccessResult: Equatable, Sendable {
        case granted
        case cancelled
        /// The device has no passcode and no enrolled Face ID / Touch ID.
        case unavailable
        case failed
    }

    /// Whether 无痕 content is behind the device check right now.
    ///
    /// Cleared when the app leaves the foreground and when the private session
    /// ends, so "verified once" does not become "verified for the rest of the
    /// day". A Stage Manager window has its own environment and therefore its
    /// own flag.
    public private(set) var privateAccessUnlocked = false

    /// A message the shell shows when the 无痕 switch could not run the check.
    /// A cancelled prompt needs none — the system sheet is its own answer —
    /// but a device with no passcode, or a failed evaluation, would otherwise
    /// make the switch look dead.
    public var privateAccessNotice: String?
    public var persistenceNotice: String?

    /// Whether a private surface must ask for the system check before it can
    /// be shown.
    public var requiresPrivateAuthentication: Bool {
        settings.preferences.lockPrivateTabs && !privateAccessUnlocked
    }

    /// Runs the system Face ID / Touch ID / passcode prompt exactly once per
    /// foreground session.
    ///
    /// Every private surface calls this — the overview, the iPad sidebar, the
    /// 无痕 switch, a `vela://private` handoff, a restored private session — so
    /// the rule "no private content without the system check" holds at every
    /// door rather than at whichever one remembered to ask.
    @discardableResult
    public func requestPrivateAccess(
        reason: String = "查看无痕标签页"
    ) async -> PrivateAccessResult {
        guard settings.preferences.lockPrivateTabs else {
            privateAccessUnlocked = true
            return .granted
        }
        if privateAccessUnlocked { return .granted }
        let result = await verifyDeviceOwner(reason: reason)
        if result == .granted { privateAccessUnlocked = true }
        return result
    }

    /// Runs the system owner check without consulting the lock setting and
    /// without unlocking anything.
    ///
    /// Turning a protection *off* is itself a decision the device owner should
    /// make. 无痕预览模糊 is one of those protections: with it off, the tab
    /// overview exposes private page thumbnails to anyone holding the phone,
    /// even when 查看无痕标签页需要验证身份 is itself switched off. The check here
    /// is therefore independent of that lock.
    @discardableResult
    public func verifyDeviceOwner(reason: String) async -> PrivateAccessResult {
        switch await DeviceAuthentication.evaluate(reason: reason) {
        case .success:
            return .granted
        case .cancelled:
            return .cancelled
        case .unavailable:
            return .unavailable
        case .failed:
            return .failed
        }
    }

    /// Re-locks the private surfaces without ending the session.
    public func lockPrivateAccess() {
        privateAccessUnlocked = false
    }

    /// The 无痕 switch every UI entry point uses.
    ///
    /// Turning it on verifies the owner first when the lock is enabled;
    /// turning it off re-locks, so the next entry asks again. The synchronous
    /// `setPrivateBrowsingMode` remains for internal state transitions that
    /// cannot prompt (boot, session end).
    public func requestPrivateBrowsingToggle() async {
        let turningOn = currentPrivacyMode != .private
        if turningOn {
            switch await requestPrivateAccess(reason: String(localized: "进入无痕模式", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)) {
            case .granted:
                break
            case .cancelled:
                return
            case .unavailable:
                privateAccessNotice = String(localized: "此设备未设置密码或面容 ID / 触控 ID，无法验证身份并进入无痕模式。请先在系统设置中设置设备密码。", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
                return
            case .failed:
                privateAccessNotice = String(localized: "验证未通过，无痕模式没有开启。", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
                return
            }
        } else {
            privateAccessUnlocked = false
        }
        setPrivateBrowsingMode(turningOn)
    }

    /// The mode the current strip presents: the active tab's own mode, or the
    /// routing preference when no tab exists.
    public var currentPrivacyMode: BrowserSessionPrivacyMode {
        tabManager.activeTab?.privacyMode
            ?? ((settings.preferences.privateBrowsingMode ?? false) ? .private : .regular)
    }

    public func clearAllBrowsingData(includeWebKitData: Bool = true) async {
        await services.clearAllBrowsingData(includeWebKitData: includeWebKitData)
    }

    // MARK: - Novel services

    /// The shelf a reading session should use.
    ///
    /// Ordinary sessions share the process-wide service. A private session gets
    /// a service over a fresh in-memory database: the same NovelLibraryService
    /// and schema, a different SQLite file. `nil` means the in-memory database
    /// could not be created; callers must not fall back to the regular service.
    public func novelLibrary(privateMode: Bool) async -> NovelLibraryService? {
        guard privateMode else { return services.novels }
        if let privateNovelService { return privateNovelService }

        // The in-memory schema is created off-main. If the session ends while
        // it is being built, the result belongs to no session: close it rather
        // than installing a shelf into the next one.
        let generation = privateNovelSessionGeneration
        guard let service = await InMemoryNovelLibrary.makeAsync() else { return nil }
        guard generation == privateNovelSessionGeneration else {
            service.close()
            return nil
        }
        if let existing = privateNovelService {
            service.close()
            return existing
        }
        privateNovelService = service
        return service
    }

    // MARK: - Private session

    /// Starts a new private session's identity and storage.
    ///
    /// TabManager fires this when the first private tab of a session is
    /// appended. The generation bumps so readers and shelves from the previous
    /// session close; the private novel service is dropped and the old WebKit
    /// store is retired. The next private page creates a fresh store and an
    /// empty in-memory shelf.
    private func beginPrivateSession() {
        downloads.clearPrivateRecords(windowId: windowId, sessionId: privateDownloadSessionId)
        privateDownloadSessionId = UUID().uuidString
        downloads.beginPrivateSession(windowId: windowId, sessionId: privateDownloadSessionId)
        webCoordinator.downloadPrivateSessionId = privateDownloadSessionId
        privateNovelSessionGeneration &+= 1
        let retiring = privateNovelService
        privateNovelService = nil
        scheduleRetirement(of: retiring)
        webCoordinator.beginNewPrivateSession()
    }

    /// Closes a retired private shelf's database after the reader has had a
    /// short grace period to leave the hierarchy. A service that is already
    /// gone is skipped. The generation guards stop late writes before this
    /// point; the delay only avoids pulling the handle out from under a view
    /// that is still rendering its last frame.
    private func scheduleRetirement(of service: NovelLibraryService?) {
        guard let service else { return }
        Task { @MainActor [weak service] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            service?.close()
        }
    }

    /// Ends a private session: private tabs close, private records clear, and
    /// the non-persistent WebKit store those tabs shared is emptied.
    ///
    /// The profile database is deliberately untouched. Nothing private is in
    /// it to begin with — the history repository suppresses private-boundary
    /// writes, `tabManager.endPrivateSession` re-persists the session without
    /// the private tabs, and the downloads' private records are cleared below
    /// — so a whole-database erase here would not clean anything private. What
    /// it would do is take the regular profile's bookmarks, history and
    /// downloads with it, which is not a cleanup but a deletion of data the
    /// user never asked to lose.
    ///
    /// Ends the private session identified by `expectedGeneration`.
    ///
    /// The caller captures the generation when it decides to end. A delayed or
    /// duplicate request whose generation no longer matches returns without
    /// closing tabs, clearing downloads, releasing the novel service or
    /// touching the store. The generation is advanced only by the run that is
    /// allowed to end the session.
    /// The handle from the synchronous half of a private-session end.
    ///
    /// The retired store is captured before the asynchronous half starts, so a
    /// new private session cannot have its fresh store mistaken for the one
    /// being emptied.
    struct PrivateSessionEndToken {
        let generation: Int
        let retiredStore: WKWebsiteDataStore?
    }

    /// Synchronously invalidates the session, closes the reader, closes tabs,
    /// clears private download records, retires the WebKit store and releases
    /// the shelf. Only the store's `removeData` is left for the async half.
    ///
    /// Kept separate from `endPrivateSession` so a caller that needs the exact
    /// order can hold the token while it updates UI, then finish.
    @discardableResult
    func beginEndPrivateSession(expectedGeneration: Int) -> PrivateSessionEndToken? {
        var retiredStore: WKWebsiteDataStore?
        guard let nextGeneration = PrivateSessionLedger.end(
            expectedGeneration: expectedGeneration,
            currentGeneration: privateNovelSessionGeneration,
            perform: {
                privateAccessUnlocked = false
                // Cancels both novel loaders and drops the reader's weak shelf
                // reference before tabs or the store are touched.
                onPrivateSessionWillEnd?()
                tabManager.endPrivateSession()
                downloads.clearPrivateRecords(windowId: windowId, sessionId: privateDownloadSessionId)
                retiredStore = webCoordinator.takePrivateWebsiteDataStoreForCleanup()
                let retiring = privateNovelService
                privateNovelService = nil
                scheduleRetirement(of: retiring)
            }
        ) else { return nil }

        privateNovelSessionGeneration = nextGeneration
        return PrivateSessionEndToken(
            generation: nextGeneration,
            retiredStore: retiredStore
        )
    }

    /// Empties the store captured at the start of the end. Safe to call after a
    /// new private session has begun: the token names the old store, not
    /// whatever is current.
    func finishEndPrivateSession(_ token: PrivateSessionEndToken) async {
        guard let store = token.retiredStore else { return }
        await webCoordinator.clearPrivateWebsiteData(store)
    }

    /// Ends a private session. The synchronous half runs to completion before
    /// the first suspension; the asynchronous half only clears the store that
    /// was retired in that same turn.
    public func endPrivateSession(expectedGeneration: Int) async {
        guard let token = beginEndPrivateSession(expectedGeneration: expectedGeneration) else {
            return
        }
        privateAccessUnlocked = false
        await finishEndPrivateSession(token)
    }
}

/// The private-session generation rule.
///
/// A caller captures the generation when it decides to end the session. Only
/// that exact session may run the end; a delayed request from an older session
/// returns nil and touches nothing. The returned value is the next generation,
/// which the caller assigns before starting the asynchronous store cleanup.
enum PrivateSessionLedger {
    @MainActor
    static func end(
        expectedGeneration: Int,
        currentGeneration: Int,
        perform: () -> Void
    ) -> Int? {
        guard expectedGeneration == currentGeneration else { return nil }
        perform()
        return currentGeneration &+ 1
    }
}
