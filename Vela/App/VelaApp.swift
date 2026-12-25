//
//  VelaApp.swift
//  Vela
//
//  The application entry point.
//
//  The app owns one `AppServices` — everything that is the same in every
//  window — and one `BrowserWindowRoot` per scene. The root builds that
//  window's `AppEnvironment`, which is where the tab session lives. Before
//  this split, the environment was a property of the app and every Stage
//  Manager window shared one tab strip.
//
//  Three obligations hang off the scene phase: persist the window's session
//  when it leaves the foreground, run private-session cleanup when it is
//  backgrounded with private tabs open, and let queued downloads continue on
//  the background URLSession.
//

import SwiftUI
import WebKit

@main
struct VelaApp: App {
    /// The call iOS makes for mid-flight background downloads.
    @UIApplicationDelegateAdaptor(VelaAppDelegate.self) private var appDelegate

    /// Built once for the process and shared by every window.
    @State private var services: AppServices

    /// Boots the shared services with the app, not with the first window.
    ///
    /// A launch caused by a background `URLSession` may never show a window;
    /// if boot waited for `BrowserWindowRoot` to render, the download registry
    /// would have no reconnector and the system's completion handler would
    /// never be released. `AppEnvironment` still calls `bootOnce`, but it is
    /// idempotent and will already have run here.
    @MainActor
    init() {
        let services = AppServices()
        services.bootOnce()
        _services = State(initialValue: services)
    }

    var body: some Scene {
        WindowGroup {
            BrowserWindowRoot(services: services)
        }
        .commands {
            BrowserCommands(center: services.commands)
        }
    }
}

// MARK: - One window

/// The root of one browser window.
///
/// `@StateObject` is what gives each scene its own store, and the store's lazy
/// environment is what gives each scene its own `TabManager`. The initializer
/// is deliberately cheap: SwiftUI may build the view struct more than once for
/// the same scene, and the expensive half must not run until the scene actually
/// needs it.
private struct BrowserWindowRoot: View {
    @AppStorage(BrowserWelcomeView.completionKey) private var welcomeCompleted = false
    @State private var showsFirstLaunchTour = false
    @StateObject private var store: WindowEnvironmentStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var systemColorScheme
    /// Bumped when any window sees the system appearance change, so every
    /// window's body re-resolves its dynamic colours.
    @State private var systemAppearanceRevision = 0

    @MainActor
    init(services: AppServices) {
        _store = StateObject(wrappedValue: WindowEnvironmentStore(services: services))
    }

    private var environment: AppEnvironment { store.environment }

    var body: some View {
        windowSurface
            .background(Color.clear.id(systemAppearanceRevision))
            .onOpenURL { url in
                handleInboundUrl(url)
            }
            .onReceive(NotificationCenter.default.publisher(
                for: UIApplication.didReceiveMemoryWarningNotification
            )) { _ in
                // A memory warning is the one signal iOS gives before it
                // terminates a backgrounded app. Every open window handles it:
                // the pressure is the process's, not one scene's.
                environment.tabManager.handleMemoryPressure()
            }
            .alert(
                "无法打开数据库",
                isPresented: Binding(
                    get: { environment.startupError != nil },
                    set: { _ in }
                )
            ) {
                Button("好") {}
            } message: {
                if let error = environment.startupError {
                    Text("浏览记录和书签将不会保存。\n\n\(error)")
                }
            }
            // Two preferences have a per-window side effect even though they
            // are changed from one window: 不保留标签页 decides whether every
            // window's session is written, and 无痕模式 decides what every
            // window's next tab is. Reacting here keeps the other windows in
            // step with the one that owns the settings screen.
            .onChange(of: environment.settings.preferences.tabsNotRetained) { _, notRetained in
                let singleTab = notRetained ?? false
                environment.tabManager.persistsSession = !singleTab
                environment.tabManager.singleTabOnly = singleTab
                if singleTab {
                    try? environment.tabSessions.removeSession(windowId: environment.windowId)
                    environment.tabManager.enforceSingleTabRetention()
                }
            }
            .onChange(of: environment.settings.preferences.keepsRecentlyClosedTabs) { _, keeps in
                let records = keeps ?? true
                environment.tabManager.recordsRecentlyClosed = records
                if !records {
                    environment.tabManager.clearRecentlyClosed()
                }
            }
            .onChange(of: environment.settings.preferences.privateBrowsingMode) { _, _ in
                environment.refreshPrivateBrowsingRouting()
            }
            .onChange(of: environment.settings.appearanceMode) { _, _ in
                applyAppearance()
            }
            .onChange(of: systemColorScheme) { _, scheme in
                // 跟随系统: UIKit updates the active window first. The pages
                // in this window are re-pinned here, and every other window —
                // including a Stage Manager window that is not key — is told
                // to do the same instead of waiting for its next activation.
                guard environment.settings.appearanceMode == .system else { return }
                // Off the update pass: every window, this one included,
                // re-renders from the notification. Applying the overrides
                // here instead would lay windows out while SwiftUI is still
                // in an update pass.
                DispatchQueue.main.async {
                    NotificationCenter.default.post(
                        name: .velaSystemAppearanceChanged,
                        object: scheme
                    )
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .velaSystemAppearanceChanged)) { _ in
                systemAppearanceRevision &+= 1
                if environment.settings.appearanceMode == .system {
                    applyAppearance()
                }
            }
            .onAppear {
                BrowserActivity.record()
                applyAppearance()
                environment.hangMonitor.setForeground(scenePhase == .active)
            }
            .onChange(of: scenePhase) { _, phase in
                environment.hangMonitor.setForeground(phase == .active)
                switch phase {
                case .background:
                    // The vault does not stay open behind a backgrounded app:
                    // unlocking again is the whole point of the lock. The same
                    // rule covers 无痕 content, which is verified per foreground
                    // session rather than once per launch.
                    environment.passwords.lock()
                    environment.lockPrivateAccess()
                    if environment.settings.preferences.burnTabsOnBackground ?? false {
                        let env = environment
                        if !env.tabManager.regularTabs.isEmpty {
                            env.tabManager.closeAllTabs(privacyMode: .regular)
                        }
                        let expectedGeneration = environment.privateNovelSessionGeneration
                        if let token = env.beginEndPrivateSession(expectedGeneration: expectedGeneration) {
                            let lease = PrivateCleanupBackgroundLease()
                            Task { @MainActor in
                                defer { lease.finish() }
                                await env.finishEndPrivateSession(token)
                            }
                        }
                    }
                    environment.tabManager.persistSession()
                    // Queued transfers start now so they ride the background
                    // session instead of waiting for a foreground the user may
                    // not return to before the file is wanted.
                    environment.downloads.continueQueuedInBackground()
                    environment.webdavSync.handleAppDidEnterBackground()
                case .inactive:
                    environment.tabManager.persistSession()
                case .active:
                    BrowserActivity.record()
                    // The system can change while the app is in the background;
                    // re-pin on return so a page that missed the broadcast
                    // still matches the chrome.
                    applyAppearance()
                    environment.systemPermissions.refreshAll()
                    ExternalProxyMonitor.shared.refreshNow()
                    environment.proxy.ensureRunningIfNeeded()
                    environment.secureDns.ensureRunningIfNeeded()
                    environment.webdavSync.handleAppDidBecomeActive()
                @unknown default:
                    break
                }
            }
    }

    /// Applies the chosen appearance to this window's chrome and its pages.
    ///
    /// The windows get the user's mode (`unspecified` for 跟随系统, so UIKit
    /// follows the system natively); the web views get the *resolved* style,
    /// because WebKit only re-resolves a page's `prefers-color-scheme` when
    /// the web view's own trait changes.
    @MainActor
    private func applyAppearance() {
        let mode = environment.settings.appearanceMode
        mode.applyToAllWindows()
        environment.tabManager.applyAppearanceToAllWebViews(mode.effectiveUserInterfaceStyle)
    }

    /// The shell and the appearance it is injected with.
    ///
    /// Split off the modifier chain below for the same reason the shell splits
    /// its own presentations: one long chain is a type-checker budget, and the
    /// failure lands on an unrelated modifier at the far end.
    private var windowSurface: some View {
        Group {
            if welcomeCompleted {
                BrowserShellView(environment: environment)
            } else if showsFirstLaunchTour {
                BrowserWelcomeView(layout: environment.settings.interfaceLayout) {
                    showsFirstLaunchTour = false
                    welcomeCompleted = true
                }
            } else {
                BrowserOnboardingSetupView { completion in
                    switch completion {
                    case .startBrowsing:
                        welcomeCompleted = true
                    case .openGestureGuide:
                        withAnimation(.easeInOut(duration: 0.25)) {
                            showsFirstLaunchTour = true
                        }
                    }
                }
            }
        }
            .environment(environment)
            .environment(\.locale, environment.settings.resolvedLocale)
            .environment(\.layoutDirection, environment.settings.appLanguage.resolvedLayoutDirection())
            // The palette's accent is a dynamic colour, so it re-resolves
            // in both appearances; that is why the tint is read from the
            // palette rather than from a fixed constant.
            .tint(activePalette.accent)
            // The palette is injected here, once, rather than defaulted in
            // the environment: every chrome and list reads it, and a
            // selected 配色 has to reach all of them without a relaunch.
            .environment(\.browserPalette, activePalette)
            .environment(\.browserBackgroundStyle, environment.settings.backgroundStyle)
            // The appearance is carried by each window's
            // `overrideUserInterfaceStyle` (see `applyToAllWindows`), not by
            // `preferredColorScheme`. The modifier cannot be cleared once it
            // has been set: switching to 跟随系统 left the old forced scheme
            // pinned until something rebuilt the view tree.
    }

    /// The palette the user selected, or the shipped default when the stored
    /// id no longer resolves.
    private var activePalette: BrowserPalette {
        BrowserPalette.all.first { $0.id == environment.settings.preferences.themePaletteId }
            ?? BrowserPalette.default
    }

    /// Routes a URL the app was opened with.
    ///
    /// An `http(s)` URL opens in the active tab rather than a new one, which is
    /// what a user tapping a link in another app expects; a `vela://` URL is
    /// treated as a command.
    private func handleInboundUrl(_ url: URL) {
        // A custom-scheme URL is a command, not a destination.
        if url.scheme?.lowercased() == "vela" {
            switch url.host?.lowercased() {
            case "private":
                // A handoff from another app is still a request to see private
                // content, so it passes the same check the in-app switch does.
                let env = environment
                Task { @MainActor in
                    switch await env.requestPrivateAccess(reason: String(localized: "打开无痕标签页", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)) {
                    case .granted:
                        env.tabManager.createTab(privacyMode: .private, openSource: .user)
                    case .unavailable:
                        env.privateAccessNotice = String(localized: "此设备未设置密码或面容 ID / 触控 ID，无法验证身份并打开无痕标签页。", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
                    case .failed:
                        env.privateAccessNotice = String(localized: "验证未通过，没有打开无痕标签页。", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
                    case .cancelled:
                        break
                    }
                }
            case "newtab":
                environment.tabManager.createTab(openSource: .user)
            default:
                break
            }
            return
        }

        guard url.scheme == "http" || url.scheme == "https" else { return }

        // Opening from another app is a fresh intent, so it gets a new tab
        // rather than replacing what the user was reading.
        environment.tabManager.openTab(
            url: url,
            openSource: .externalShare
        )
    }
}

/// Holds a scene's environment.
///
/// A class rather than a `@State` value because `@StateObject` gives SwiftUI a
/// per-scene identity to hang the object on. The environment is lazy so that
/// building the view struct — which SwiftUI does on every pass — does not
/// restore a session or build a web-view manager.
@MainActor
private final class WindowEnvironmentStore: ObservableObject {
    private let services: AppServices
    private var created: AppEnvironment?

    init(services: AppServices) {
        self.services = services
    }

    var environment: AppEnvironment {
        if let created { return created }
        let environment = AppEnvironment(
            services: services,
            windowId: services.allocateWindowId()
        )
        created = environment
        return environment
    }
}

/// A bounded opportunity to clear the retired store; expiration ends the lease only.
@MainActor
private final class PrivateCleanupBackgroundLease {
    private var identifier: UIBackgroundTaskIdentifier = .invalid
    init() {
        identifier = UIApplication.shared.beginBackgroundTask(withName: "Private store cleanup") { [weak self] in
            Task { @MainActor in self?.finish() }
        }
    }
    func finish() {
        guard identifier != .invalid else { return }
        let retired = identifier
        identifier = .invalid
        UIApplication.shared.endBackgroundTask(retired)
    }
}
