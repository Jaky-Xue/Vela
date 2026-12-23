//
//  SettingsService.swift
//  Vela
//
//  Device-local settings.
//
//  `UserDefaults` holds one JSON document per settings domain, decoded as a whole
//  and republished as a single observable value. Keeping a domain in one document
//  is why a new field is only safe to add when it is optional: a required key
//  would make every existing install's document fail to decode, and the settings
//  would silently reset to defaults on the next launch.
//
//  Nothing here is synced by default. User scripts and ad-block subscriptions are
//  local-only, and that extends to the whole settings document — a user who wants
//  settings on their other devices opts into WebDAV explicitly.
//

import Foundation
import Observation

@MainActor
@Observable
public final class SettingsService {
    private enum Key {
        static let preferences = "org.vela.browser.preferences"
        static let userScripts = "org.vela.browser.userscripts"
        static let manualElementHide = "org.vela.browser.manual-element-hide"
        static let appearanceMode = "org.vela.browser.appearance-mode"
        static let appLanguage = "org.vela.browser.app-language"
        static let siteDisplay = "org.vela.browser.site-display"
        static let contentBlocker = "org.vela.browser.content-blocker"
        static let proxySettings = "org.vela.browser.proxy-settings"
        static let customHome = "org.vela.browser.custom-home"
        static let webdavSync = "org.vela.browser.webdav.sync-settings"
    }

    public private(set) var preferences: BrowserPreferences {
        didSet {
            persistPreferences()
            if oldValue.userScriptsEnabled != preferences.userScriptsEnabled
                || oldValue.allowsUserScriptsInPrivateMode != preferences.allowsUserScriptsInPrivateMode {
                NotificationCenter.default.post(name: .velaScriptPolicyChanged, object: self)
            }
        }
    }

    /// Light, dark, or whatever the system says.
    ///
    /// A user-chosen appearance override, which is what makes "follow the system"
    /// something that can be departed from. It lives here rather than inside
    /// `BrowserPreferences` because that document is decoded as a whole: a new
    /// non-optional key would make every existing install's document fail to
    /// decode, and the settings would silently reset to defaults on the next
    /// launch.
    public private(set) var appearanceMode: AppearanceMode {
        didSet { defaults.set(appearanceMode.rawValue, forKey: Key.appearanceMode) }
    }

    /// In-app language override (`.system` or one of the 16 bundled languages).
    /// Stored in its own UserDefaults key for the same decode-safety reason as
    /// `appearanceMode`, and mirrored to `AppleLanguages` on every change.
    public private(set) var appLanguage: AppLanguage {
        didSet {
            defaults.set(appLanguage.rawValue, forKey: Key.appLanguage)
            AppLocalization.apply(appLanguage, to: defaults)
        }
    }

    public private(set) var downloadSettings: DownloadSettings {
        didSet { persist(downloadSettings, key: "org.vela.browser.download-settings") }
    }

    public private(set) var manualElementHide: ManualElementHideSettings {
        didSet { persist(manualElementHide, key: Key.manualElementHide) }
    }

    /// Per-site 桌面/手机 choices. A document of its own for the same decode
    /// reason, and because the list grows without re-encoding the preferences
    /// document on every change.
    public private(set) var siteDisplay: SiteDisplaySettings {
        didSet { persist(siteDisplay, key: Key.siteDisplay) }
    }

    /// 广告拦截: the switch and the sites it leaves alone.
    public private(set) var contentBlocker: ContentBlockerSettings {
        didSet { persist(contentBlocker, key: Key.contentBlocker) }
    }

    /// The user-script manager's own document: automatic update checks and
    /// the time the last full pass ran.
    public private(set) var userScriptSettings: UserScriptSettings {
        didSet { persist(userScriptSettings, key: Key.userScripts) }
    }

    /// In-app proxy configuration (HTTP CONNECT / HTTPS / SOCKS5).
    public private(set) var proxySettings: AppProxySettings {
        didSet { persist(proxySettings, key: Key.proxySettings) }
    }

    /// Custom new-tab homepage (native shelf, custom HTML, or custom URL).
    public private(set) var customHome: CustomHomeSettings {
        didSet { persist(customHome, key: Key.customHome) }
    }

    /// Automatic bidirectional WebDAV sync configuration.
    public private(set) var webdavSyncSettings: WebDAVSyncSettings {
        didSet { persist(webdavSyncSettings, key: Key.webdavSync) }
    }

    private let defaults: UserDefaults
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.preferences = Self.load(BrowserPreferences.self, key: Key.preferences, from: defaults)
            ?? .default
        self.downloadSettings = Self.load(DownloadSettings.self, key: "org.vela.browser.download-settings", from: defaults)
            ?? .default
        self.manualElementHide = Self.load(ManualElementHideSettings.self, key: Key.manualElementHide, from: defaults)
            ?? .default
        self.siteDisplay = Self.load(
            SiteDisplaySettings.self,
            key: Key.siteDisplay,
            from: defaults
        ) ?? .default
        self.contentBlocker = Self.load(
            ContentBlockerSettings.self,
            key: Key.contentBlocker,
            from: defaults
        ) ?? .default
        self.userScriptSettings = Self.load(
            UserScriptSettings.self,
            key: Key.userScripts,
            from: defaults
        ) ?? .default
        self.proxySettings = Self.load(
            AppProxySettings.self,
            key: Key.proxySettings,
            from: defaults
        ) ?? .default
        self.customHome = Self.load(
            CustomHomeSettings.self,
            key: Key.customHome,
            from: defaults
        ) ?? .default
        self.webdavSyncSettings = Self.load(
            WebDAVSyncSettings.self,
            key: Key.webdavSync,
            from: defaults
        ) ?? .default
        // An unknown or absent value follows the system, which is the only
        // default that cannot surprise someone who never opens the setting.
        self.appearanceMode = defaults.string(forKey: Key.appearanceMode)
            .flatMap(AppearanceMode.init(rawValue:)) ?? .system
        self.appLanguage = defaults.string(forKey: Key.appLanguage)
            .flatMap(AppLanguage.init(rawValue:)) ?? .system
        // Apply immediately at boot (without mutating `AppleLanguages` during
        // isolated test suites that pass an ephemeral UserDefaults).
        AppLocalization.apply(
            self.appLanguage,
            to: defaults,
            syncAppleLanguages: defaults === UserDefaults.standard
        )

        // 联网搜索推荐 had no switch before 3.9.9, so a stored `false` can only
        // be the old shipped default. Turn it on once; from then on the switch
        // in 设置 ▸ 搜索引擎 is the user's own choice.
        let remoteKey = "org.vela.browser.remote-suggestions-defaulted"
        if !defaults.bool(forKey: remoteKey) {
            defaults.set(true, forKey: remoteKey)
            if !preferences.searchEngine.searchSuggestions.remoteEnabled {
                var migrated = preferences
                migrated.searchEngine.searchSuggestions.remoteEnabled = true
                preferences = migrated
                // Property observers do not run for an assignment made in an
                // initializer, so the migration writes its result explicitly.
                persistPreferences()
            }
        }

        // 4.0.65's shipped defaults. Each stored value that still equals the
        // old shipped default moves over once; anything the user has since
        // chosen is left alone. One marker covers all three, so a later launch
        // cannot undo a deliberate change back to an old value.
        let shippedDefaultsKey = "org.vela.browser.shipped-defaults-4.0.65"
        if !defaults.bool(forKey: shippedDefaultsKey) {
            defaults.set(true, forKey: shippedDefaultsKey)

            var migrated = preferences
            // Bing was the engine selected on first launch before 4.0.65.
            if migrated.searchEngine.defaultSearchEngineId == "bing" {
                migrated.searchEngine.defaultSearchEngineId = SearchEngineSettings.defaultEngineId
                migrated.searchEngine.updatedAt = Date()
            }
            // 允许双指缩放 shipped off; it is on from 4.0.65.
            if migrated.forcedZoomEnabled != true {
                migrated.forcedZoomEnabled = true
            }
            if migrated != preferences {
                preferences = migrated
                // Property observers do not run for an assignment made in an
                // initializer, so the migration writes its result explicitly.
                persistPreferences()
            }

            // 自动检查脚本更新 shipped off; it is on from 4.0.65.
            if !userScriptSettings.autoUpdateEnabled {
                var updatedScripts = userScriptSettings
                updatedScripts.autoUpdateEnabled = true
                userScriptSettings = updatedScripts
                persist(updatedScripts, key: Key.userScripts)
            }
        }

        // 4.0.71's shipped defaults: the browser starts on a fresh tab, keeps
        // no recently-closed list and draws no names under home icons. Same
        // rule as above — a stored value that still equals the old shipped
        // default moves over once, and a value chosen since is left alone.
        let tabDefaultsKey = "org.vela.browser.shipped-defaults-4.0.71"
        if !defaults.bool(forKey: tabDefaultsKey) {
            defaults.set(true, forKey: tabDefaultsKey)

            var migrated = preferences
            if migrated.restoreTabsOnLaunch {
                migrated.restoreTabsOnLaunch = false
            }
            if migrated.recentlyClosedKept {
                migrated.keepsRecentlyClosedTabs = false
            }
            if migrated.homeTileShowsTitle != false {
                migrated.homeTileShowsTitle = false
            }
            if migrated != preferences {
                preferences = migrated
                // Property observers do not run for an assignment made in an
                // initializer, so the migration writes its result explicitly.
                persistPreferences()
            }
        }

        // Local navigation suggestions now require an explicit opt-in.
        // Persist the transition once so subsequent launches preserve choices.
        if !preferences.searchEngine.searchSuggestions.navigationSuggestionsChosen {
            var migrated = preferences
            migrated.searchEngine.searchSuggestions.openTabsEnabled = false
            migrated.searchEngine.searchSuggestions.bookmarksEnabled = false
            migrated.searchEngine.searchSuggestions.historyEnabled = false
            migrated.searchEngine.searchSuggestions.browsingHistoryEnabled = false
            migrated.searchEngine.searchSuggestions.navigationSuggestionsChosen = true
            preferences = migrated
            persistPreferences()
        }

        // The history repository reads this key directly during its prune pass,
        // so the retention window is mirrored where the write path can see it.
        defaults.set(preferences.historyRetentionDays, forKey: "org.vela.browser.history-retention-days")
    }

    private static func load<T: Decodable>(_ type: T.Type, key: String, from defaults: UserDefaults) -> T? {
        if let data = defaults.data(forKey: key),
           let value = try? JSONDecoder().decode(type, from: data) {
            return value
        }
        // A document written by a newer build, or one damaged by a partial
        // write, must not reset every setting with it. The backup is the last
        // successfully encoded document for this key.
        guard let backup = defaults.data(forKey: key + ".backup") else { return nil }
        return try? JSONDecoder().decode(type, from: backup)
    }

    private func persist<T: Encodable>(_ value: T, key: String) {
        guard let data = try? encoder.encode(value) else { return }
        if let existing = defaults.data(forKey: key) {
            defaults.set(existing, forKey: key + ".backup")
        }
        defaults.set(data, forKey: key)
    }

    private func persistPreferences() {
        persist(preferences, key: Key.preferences)
        defaults.set(preferences.historyRetentionDays, forKey: "org.vela.browser.history-retention-days")
    }

    // MARK: - Mutation

    /// Applies a change and persists in one step.
    ///
    /// A single `update` entry point rather than a setter per field, so that
    /// every settings screen goes through the same persist path and no screen
    /// can forget to write.
    public func update(_ mutate: (inout BrowserPreferences) -> Void) {
        var copy = preferences
        mutate(&copy)
        preferences = copy
    }

    public func updateDownloadSettings(_ mutate: (inout DownloadSettings) -> Void) {
        var copy = downloadSettings
        mutate(&copy)
        downloadSettings = copy
    }

    public func updateProxySettings(_ mutate: (inout AppProxySettings) -> Void) {
        var copy = proxySettings
        mutate(&copy)
        proxySettings = copy
    }

    public func updateCustomHome(_ mutate: (inout CustomHomeSettings) -> Void) {
        var copy = customHome
        mutate(&copy)
        customHome = copy
    }

    public func updateWebDAVSyncSettings(_ mutate: (inout WebDAVSyncSettings) -> Void) {
        var copy = webdavSyncSettings
        mutate(&copy)
        webdavSyncSettings = copy
    }

    public func updateManualElementHide(_ mutate: (inout ManualElementHideSettings) -> Void) {
        var copy = manualElementHide
        mutate(&copy)
        manualElementHide = copy
    }

    // MARK: - Per-site display

    /// The site's own 桌面/手机 choice, if it has one.
    public func siteDisplayMode(forPageHost host: String) -> BrowserSiteDisplayMode? {
        siteDisplay.mode(forPageHost: host)
    }

    /// Sets or clears a site's choice. The automatic identity is the absence
    /// of an entry, not a third stored value.
    public func setSiteDisplayMode(
        _ mode: BrowserSiteDisplayMode?,
        forPageHost host: String
    ) {
        var copy = siteDisplay
        copy.set(mode, forPageHost: host)
        guard copy != siteDisplay else { return }
        siteDisplay = copy
    }

    public func clearSiteDisplayModes() {
        guard !siteDisplay.modes.isEmpty else { return }
        siteDisplay = .default
    }

    // MARK: - Content blocking

    public func updateContentBlocker(_ mutate: (inout ContentBlockerSettings) -> Void) {
        var copy = contentBlocker
        mutate(&copy)
        contentBlocker = copy
    }

    public func updateUserScriptSettings(_ mutate: (inout UserScriptSettings) -> Void) {
        var copy = userScriptSettings
        mutate(&copy)
        copy.updatedAt = Date()
        userScriptSettings = copy
    }

    // MARK: - Appearance

    public func setAppearanceMode(_ mode: AppearanceMode) {
        guard mode != appearanceMode else { return }
        appearanceMode = mode
    }

    public func setAppLanguage(_ language: AppLanguage) {
        guard language != appLanguage else { return }
        appLanguage = language
    }

    public var resolvedLocale: Locale {
        appLanguage.resolvedLocale(using: defaults)
    }

    /// The global background style, resolved from its stored raw value.
    public var backgroundStyle: BrowserBackgroundStyle {
        get { BrowserBackgroundStyle.resolve(preferences.backgroundStyle) }
        set { update { $0.backgroundStyle = newValue.rawValue } }
    }

    // MARK: - Bottom toolbar

    /// The order of the two clusters around the omnibox.
    var toolbarLayout: ToolbarLayout {
        get {
            ToolbarLayout(
                storedLeading: preferences.toolbarLeadingItems,
                storedTrailing: preferences.toolbarTrailingItems
            )
        }
        set {
            update { preferences in
                preferences.toolbarLeadingItems = newValue.leading.map(\.rawValue)
                preferences.toolbarTrailingItems = newValue.trailing.map(\.rawValue)
            }
        }
    }

    // MARK: - Interface

    /// Which chrome the shell draws. `跟随设备` is the default.
    public var interfaceLayout: InterfaceLayoutMode {
        get { InterfaceLayoutMode.resolve(preferences.interfaceLayout) }
        set { update { $0.interfaceLayout = newValue.rawValue } }
    }

    /// The iPad top bar's user-controlled clusters.
    var padToolbarLayout: ToolbarLayout {
        get {
            var value = ToolbarLayout(
                storedLeading: preferences.padToolbarLeadingItems,
                storedTrailing: preferences.padToolbarTrailingItems,
                defaultLeading: ToolbarLayout.defaultPadLeading,
                defaultTrailing: ToolbarLayout.defaultPadTrailing
            )
            // The top bar draws the menu button itself; a stored copy would
            // appear twice.
            value.leading.removeAll { $0 == .menu }
            value.trailing.removeAll { $0 == .menu }
            return value
        }
        set {
            update { preferences in
                preferences.padToolbarLeadingItems = newValue.leading.map(\.rawValue)
                preferences.padToolbarTrailingItems = newValue.trailing.map(\.rawValue)
            }
        }
    }

    // MARK: - Menu panel

    /// The panel's order, hidden built-ins and custom shortcuts.
    var menuLayout: MenuLayout {
        get {
            MenuLayout(
                orderRaw: preferences.menuOrder,
                hiddenRaw: preferences.menuHiddenItems,
                shortcutsRaw: preferences.menuShortcuts
            )
        }
        set {
            update { preferences in
                preferences.menuOrder = newValue.order
                preferences.menuHiddenItems = newValue.hidden.sorted()
                preferences.menuShortcuts = newValue.shortcuts
            }
        }
    }

    // MARK: - WebRTC

    /// Whether the WebRTC guard runs at all. Defaults to on.
    public var webRTCProtectionEnabled: Bool {
        get { preferences.webRTCProtectionEnabled ?? true }
        set { update { $0.webRTCProtectionEnabled = newValue } }
    }

    /// The protection mode the user picked, regardless of the on/off switch.
    /// Selecting a mode also turns protection on.
    public var webRTCProtectionSelection: WebRTCProtectionMode {
        get { WebRTCProtectionMode.resolve(preferences.webRTCProtection) }
        set {
            update { preferences in
                preferences.webRTCProtection = newValue.rawValue
                preferences.webRTCProtectionEnabled = true
            }
        }
    }

    /// The mode in force for the page scripts: `允许` when the switch is off.
    public var webRTCProtection: WebRTCProtectionMode {
        get { webRTCProtectionEnabled ? webRTCProtectionSelection : .allow }
        set {
            update { preferences in
                preferences.webRTCProtection = newValue.rawValue
                preferences.webRTCProtectionEnabled = newValue != .allow
            }
        }
    }

    // MARK: - Reading

    /// The font size shared by reader mode and novel mode, in points.
    public var readingFontSize: Double {
        get {
            guard let stored = preferences.readerFontSize, stored >= 12, stored <= 40 else {
                return 19
            }
            return stored
        }
        set { update { $0.readerFontSize = newValue } }
    }

    // MARK: - Search

    public var searchEngineSettings: SearchEngineSettings {
        get { preferences.searchEngine }
        set { update { $0.searchEngine = newValue } }
    }

    public func setDefaultSearchEngine(id: SearchEngineId) {
        update { $0.searchEngine.defaultSearchEngineId = id }
    }

    public func setSearchEngineEnabled(_ enabled: Bool, id: BuiltInSearchEngineId) {
        update { preferences in
            var ids = preferences.searchEngine.enabledBuiltInEngineIds
            if enabled {
                guard !ids.contains(id.rawValue) else { return }
                ids.append(id.rawValue)
            } else {
                ids.removeAll { $0 == id.rawValue }
            }
            // The last enabled engine cannot be turned off, or the omnibox has
            // nothing to search with.
            guard !ids.isEmpty else { return }
            preferences.searchEngine.enabledBuiltInEngineIds = ids
            if !ids.contains(preferences.searchEngine.defaultSearchEngineId) {
                preferences.searchEngine.defaultSearchEngineId = ids[0]
            }
        }
    }

    public func addCustomSearchEngine(_ engine: SearchEngineRecord) {
        update { preferences in
            var record = engine
            record.position = preferences.searchEngine.customEngines.count
            preferences.searchEngine.customEngines.append(record)
        }
    }

    public func removeCustomSearchEngine(id: SearchEngineId) {
        update { preferences in
            preferences.searchEngine.customEngines.removeAll { $0.id == id }
            // Deleting the engine currently in use falls back to the shipped
            // default rather than leaving a dangling id.
            if preferences.searchEngine.defaultSearchEngineId == id {
                preferences.searchEngine.defaultSearchEngineId = defaultSearchEngineId
            }
        }
    }

    // MARK: - Manual element hide

    public func addManualElementHide(selector: String, host: String) {
        updateManualElementHide { settings in
            let normalized = host.lowercased()
            if let index = settings.sites.firstIndex(where: { $0.host == normalized }) {
                guard !settings.sites[index].rules.contains(where: { $0.selector == selector }) else { return }
                settings.sites[index].rules.append(ManualElementHideRule(selector: selector))
            } else {
                settings.sites.append(
                    ManualElementHideSiteRules(
                        host: normalized,
                        rules: [ManualElementHideRule(selector: selector)]
                    )
                )
            }
        }
    }

    public func removeManualElementHide(ruleId: String, host: String) {
        updateManualElementHide { settings in
            guard let index = settings.sites.firstIndex(where: { $0.host == host.lowercased() }) else { return }
            settings.sites[index].rules.removeAll { $0.id == ruleId }
            if settings.sites[index].rules.isEmpty {
                settings.sites.remove(at: index)
            }
        }
    }

    // MARK: - Web security

    public var webSecurity: BrowserWebSecuritySettings {
        get { preferences.webSecurity }
        set { update { $0.webSecurity = newValue } }
    }

    public var secureDns: SecureDnsSettings {
        get { preferences.secureDns }
        set { update { $0.secureDns = newValue } }
    }

    // MARK: - Site permissions

    public func setSitePermissionDefault(_ rule: SitePermissionRule, kind: SitePermissionKind) {
        update { preferences in
            preferences.sitePermissions[kind] = rule
        }
    }

    /// Stores or replaces a site's answer for one permission kind.
    ///
    /// `nil` removes the entry, which returns the site to its session decision
    /// and then to the kind's default. A site and host are matched by the
    /// suffix rule in `BrowserPreferences.sitePermissionRule(host:kind:)`, so
    /// `example.com` also covers `www.example.com`.
    public func setSitePermissionRule(
        _ rule: SitePermissionRule?,
        host: String,
        kind: SitePermissionKind
    ) {
        let normalized = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return }
        update { preferences in
            var rules = preferences.sitePermissionRules ?? []
            rules.removeAll { $0.host == normalized && $0.kind == kind }
            if let rule {
                rules.append(
                    SitePermissionSiteRule(host: normalized, kind: kind, rule: rule)
                )
            }
            preferences.sitePermissionRules = rules.isEmpty ? nil : rules
        }
    }

    public func removeSitePermissionRule(id: String) {
        update { preferences in
            preferences.sitePermissionRules?.removeAll { $0.id == id }
            if preferences.sitePermissionRules?.isEmpty == true {
                preferences.sitePermissionRules = nil
            }
        }
    }

    // MARK: - External navigation

    public func setExternalNavigationDefault(_ policy: ExternalNavigationAppOpenPolicy) {
        update { $0.externalNavigationDefault = policy }
    }

    public func setExternalNavigationRule(host: String, policy: ExternalNavigationAppOpenPolicy) {
        update { preferences in
            let normalized = host.lowercased()
            if let index = preferences.externalNavigationRules.firstIndex(where: { $0.host == normalized }) {
                preferences.externalNavigationRules[index].policy = policy
                preferences.externalNavigationRules[index].updatedAt = Date()
            } else {
                preferences.externalNavigationRules.append(
                    ExternalNavigationSiteRule(host: normalized, policy: policy)
                )
            }
        }
    }

    /// Resolves the policy for a host: an explicit rule wins, otherwise the
    /// default applies.
    public func externalNavigationPolicy(for host: String) -> ExternalNavigationAppOpenPolicy {
        explicitExternalNavigationRule(for: host)?.policy ?? preferences.externalNavigationDefault
    }

    /// Whether the user has decided this host's policy themselves.
    ///
    /// The distinction matters for app deep links. A scheme like `bilibili://`
    /// asks to leave the browser, and the app refuses that unless the user has
    /// said otherwise *for that site* — a global default set once is not consent
    /// for every site on the web to pull the user out of the browser.
    public func hasExplicitExternalNavigationRule(for host: String) -> Bool {
        explicitExternalNavigationRule(for: host) != nil
    }

    /// The most specific rule for a host, or `nil` when none applies.
    private func explicitExternalNavigationRule(for host: String) -> ExternalNavigationSiteRule? {
        let normalized = host.lowercased()
        if let rule = preferences.externalNavigationRules.first(where: { $0.host == normalized }) {
            return rule
        }
        return preferences.externalNavigationRules.first(where: {
            normalized.hasSuffix("." + $0.host)
        })
    }

    // MARK: - Reset

    /// Clears every settings domain. The database is cleared separately by
    /// `BrowserDatabase.eraseAllData`.
    public func resetAll() {
        for key in defaults.dictionaryRepresentation().keys
        where key.hasPrefix("org.vela.browser.") {
            // The device id and the download destination bookmark survive a
            // reset: the first is identity rather than a preference, and losing
            // the second would silently strand the user's download folder.
            if key == "org.vela.browser.device-id" { continue }
            if key == "org.vela.browser.download-destination-bookmark" { continue }
            defaults.removeObject(forKey: key)
        }
        preferences = .default
        downloadSettings = .default
        manualElementHide = .default
        appearanceMode = .system
        appLanguage = .system
    }
}
