//
//  BrowserShellView+Presentations.swift
//  Vela
//
//  The shell’s sheets, overlays and alerts, split out of the root view file so
//  neither the state machine nor the presentation chain has to be read through
//  the other.
//
import SwiftUI
import UIKit
import WebKit
import QuickLook

extension BrowserShellView {
    func presentations() -> some View {
        modalSyncPresentation(
            webOverlayPresentations(
                dialogPresentations(
                    secondarySheetPresentations(
                        primarySheetPresentations(
                            pageToolsPresentation(bookmarksPresentations())
                        )
                    )
                )
            )
        )
    }

    private func primarySheetPresentations<Content: View>(_ content: Content) -> some View {
        let activeLocale = env.settings.resolvedLocale
        let activeDirection = env.settings.appLanguage.resolvedLayoutDirection()
        return content
        .sheet(isPresented: shell.binding(forKind: .siteCapabilities)) {
            if let tab = activeTab {
                NavigationStack { SiteCapabilitiesView(tab: tab) }
                    .environment(env)
                    .environment(\.locale, activeLocale)
                    .environment(\.layoutDirection, activeDirection)
                    .browserAmbientSheet()
                    .presentationSizing(.page)
            }
        }
        .sheet(isPresented: shell.binding(forKind: .history)) {
            NavigationStack { HistoryView() }
                .environment(env)
                .environment(\.locale, activeLocale)
                .environment(\.layoutDirection, activeDirection)
                .browserListSurface()
                .browserAmbientSheet()
                .presentationSizing(.page)
        }
        .sheet(isPresented: shell.binding(forKind: .downloads)) {
            NavigationStack {
                DownloadsView(
                    initialShowPrivate: env.currentPrivacyMode == .private,
                    onOpenInBrowserTab: { url in
                        showDownloads = false
                        tabManager.openTab(
                            url: url,
                            privacyMode: env.currentPrivacyMode,
                            openSource: .user
                        )
                    }
                )
            }
            .environment(env)
            .environment(\.locale, activeLocale)
            .environment(\.layoutDirection, activeDirection)
            .browserListSurface()
            .browserAmbientSheet()
            .presentationSizing(.page)
        }
        .quickLookPreview(Binding(
            get: { shell.quickLookDownloadURL },
            set: { shell.quickLookDownloadURL = $0 }
        ))
        .sheet(isPresented: shell.binding(forKind: .settings)) {
            NavigationStack {
                SettingsView(initialDestination: shell.settingsDestination)
            }
            .environment(env)
            .environment(\.locale, env.settings.resolvedLocale)
            .environment(\.layoutDirection, env.settings.appLanguage.resolvedLayoutDirection())
            .browserListSurface()
            .browserAmbientSheet()
            .presentationSizing(.page)
        }
        .sheet(isPresented: shell.binding(forKind: .passwords)) {
            NavigationStack {
                PasswordVaultView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { showPasswords = false }
                        }
                    }
            }
            .environment(env)
            .environment(\.locale, activeLocale)
            .environment(\.layoutDirection, activeDirection)
            .browserAmbientSheet()
            .presentationSizing(.page)
        }
    }

    private func secondarySheetPresentations<Content: View>(_ content: Content) -> some View {
        let activeLocale = env.settings.resolvedLocale
        let activeDirection = env.settings.appLanguage.resolvedLayoutDirection()
        return content
        .sheet(isPresented: shell.binding(forKind: .bookshelf)) {
            if let context = shell.bookshelfContext {
                NovelBookshelfView(library: context.library) { book in
                    shell.dismiss(kind: .bookshelf)
                    // A resumed book that still has its chapter cached opens
                    // instantly; otherwise the reader loads it itself.
                    openNovel(
                        book,
                        chapter: context.library.cachedChapter(book: book),
                        sourceTabId: context.sourceTabId,
                        library: context.library,
                        isPrivateSession: context.isPrivate,
                        sessionGeneration: context.generation
                    )
                }
                .environment(env)
                .environment(\.locale, activeLocale)
                .environment(\.layoutDirection, activeDirection)
            } else {
                Text("无法打开书架。")
                    .padding()
                    .environment(\.locale, activeLocale)
                    .environment(\.layoutDirection, activeDirection)
            }
        }
        .sheet(isPresented: shell.binding(forKind: .share)) {
            if let tab = activeTab, let url = URL(string: tab.url) {
                ShareSheet(items: [url])
            }
        }
        .sheet(isPresented: shell.binding(forKind: .offlinePages)) {
            NavigationStack {
                OfflinePagesView(onOpen: openOfflinePage)
            }
            .environment(env)
            .environment(\.locale, activeLocale)
            .environment(\.layoutDirection, activeDirection)
            .browserListSurface()
            .browserAmbientSheet()
            .presentationSizing(.page)
        }
        // The menu is a sheet, and 添加书签/书签/etc. are second sheets. The
        // destination waits for this dismissal to finish rather than asking
        // UIKit to dismiss and present in the same update.
        .sheet(isPresented: shell.menuBinding, onDismiss: { shell.performPendingMenuPresentation() }) {
            MenuPanelView(
                settings: env.settings,
                canActOnPage: canActOnPage,
                isPrivateMode: activeTab?.privacyMode == .private,
                isPrivateBrowsingOn: env.settings.preferences.privateBrowsingMode ?? false,
                // Only an explicit per-site choice lights the tile. The
                // automatic identity on an iPad is desktop without the user
                // asking, and drawing that as an active switch is what made
                // the tile look like a default that had been turned on.
                isDesktopSiteOn: activeTab.flatMap { tab -> Bool? in
                    guard let host = URL(string: tab.url)?.host else { return nil }
                    return env.settings.siteDisplayMode(forPageHost: host) == .desktop
                } ?? false,
                onResetSiteDisplay: {
                    guard let tab = activeTab else { return }
                    shell.dismiss(.menu)
                    resetSiteDisplayMode(for: tab)
                },
                pageTitle: menuPanelTitle,
                onPerform: handleMenuAction,
                onOpenShortcut: handleMenuShortcut,
                onOpenSettings: handleMenuSettingsDestination,
                onTogglePrivateUserScripts: { next in
                    env.settings.update { $0.allowUserScriptsInPrivateMode = next }
                    if let tab = activeTab, tab.privacyMode == .private, !tab.isHome {
                        _ = tabManager.reload(tab: tab)
                    }
                },
                activeDownloadCount: activeWindowDownloads.count,
                downloadProgress: activeDownloadAggregateProgress
            )
            .environment(env)
            .environment(\.locale, activeLocale)
            .environment(\.layoutDirection, activeDirection)
        }
        .sheet(isPresented: shell.binding(forKind: .addBookmarkChoice)) {
            AddBookmarkChoiceSheet(
                url: activeTab?.url ?? "",
                title: activeTab?.title ?? "",
                isPrivate: env.currentPrivacyMode == .private
            )
            .environment(env)
            .environment(\.locale, activeLocale)
            .environment(\.layoutDirection, activeDirection)
            .browserAmbientSheet()
            .presentationSizing(.form)
        }
    }

    private func dialogPresentations<Content: View>(_ content: Content) -> some View {
        content
        .alert(
            String(localized: "离线页面", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
            isPresented: Binding(
                get: { offlineNotice != nil },
                set: { if !$0 { offlineNotice = nil } }
            ),
            presenting: offlineNotice
        ) { _ in
            Button("好") { offlineNotice = nil }
        } message: { message in
            Text(message)
        }
        .alert(
            String(localized: "无法打开该地址", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
            isPresented: Binding(
                get: { addressNotice != nil },
                set: { if !$0 { addressNotice = nil } }
            ),
            presenting: addressNotice
        ) { _ in
            Button("搜索「\(rejectedInput)」") {
                let input = rejectedInput
                addressNotice = nil
                searchRefusedInput(input)
            }
            Button("好", role: .cancel) { addressNotice = nil }
        } message: { notice in
            Text(notice)
        }
        .alert(
            env.overlays.javascriptDialog?.message ?? "",
            isPresented: Binding(
                get: { env.overlays.javascriptDialog != nil },
                set: { if !$0 { env.webCoordinator.resolveJavaScriptDialog(confirmed: false, text: nil) } }
            ),
            presenting: env.overlays.javascriptDialog
        ) { dialog in
            switch dialog.kind {
            case .alert:
                Button("好") { env.webCoordinator.resolveJavaScriptDialog(confirmed: true, text: nil) }
            case .confirm:
                Button("取消", role: .cancel) {
                    env.webCoordinator.resolveJavaScriptDialog(confirmed: false, text: nil)
                }
                Button("确定") { env.webCoordinator.resolveJavaScriptDialog(confirmed: true, text: nil) }
            case .prompt:
                TextField("请输入内容", text: $shell.javascriptPromptText)
                Button("取消", role: .cancel) {
                    env.webCoordinator.resolveJavaScriptDialog(confirmed: false, text: nil)
                }
                Button("确定") {
                    env.webCoordinator.resolveJavaScriptDialog(confirmed: true, text: shell.javascriptPromptText)
                }
            }
        } message: { dialog in
            if dialog.fromUserScript {
                Text("来自用户脚本")
            }
        }
        .alert(
            env.overlays.externalNavigation.map {
                $0.isUniversalLink
                    ? "要用「\($0.targetAppName)」打开此链接吗？"
                    : "要跳转到「\($0.targetAppName)」吗？"
            } ?? "要用其他应用打开吗？",
            isPresented: Binding(
                get: { env.overlays.externalNavigation != nil },
                set: { if !$0 { env.webCoordinator.dismissExternalNavigation() } }
            ),
            presenting: env.overlays.externalNavigation
        ) { _ in
            Button("打开应用") { env.webCoordinator.confirmExternalNavigation(allow: true, remember: false) }
            Button("留在浏览器") { env.webCoordinator.confirmExternalNavigation(allow: false, remember: false) }
            Button("总是允许此网站") {
                env.webCoordinator.confirmExternalNavigation(allow: true, remember: true)
            }
            Button("总是阻止此网站", role: .destructive) {
                env.webCoordinator.confirmExternalNavigation(allow: false, remember: true)
            }
        } message: { request in
            let source = request.sourceHost.isEmpty ? "当前网页" : request.sourceHost
            let kind = request.isUniversalLink ? "通用链接" : "外部协议 (\(request.displayScheme))"
            Text("来自 \(source) · \(kind)\n\(request.url.absoluteString)")
        }
        .alert(
            String(localized: "外部应用跳转", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
            isPresented: Binding(
                get: { env.overlays.externalNavigationNotice != nil },
                set: { if !$0 { env.overlays.externalNavigationNotice = nil } }
            ),
            presenting: env.overlays.externalNavigationNotice
        ) { _ in
            Button("好", role: .cancel) { env.overlays.externalNavigationNotice = nil }
        } message: { message in
            Text(message)
        }
    }

    private func webOverlayPresentations<Content: View>(_ content: Content) -> some View {
        content
        .sheet(item: Binding(
            get: { env.overlays.elementPick },
            set: { value in
                if value == nil {
                    env.webCoordinator.disarmElementPicker(in: activeWebView)
                    env.overlays.elementPick = nil
                    env.overlays.promoteNextQueuedPromptIfPossible()
                }
            }
        )) { pick in
            ElementHideConfirmSheet(
                pick: pick,
                onHide: { applyElementHide(pick) },
                onCancel: {
                    env.webCoordinator.disarmElementPicker(in: activeWebView)
                    env.overlays.elementPick = nil
                    env.overlays.promoteNextQueuedPromptIfPossible()
                }
            )
            .environment(env)
            .browserAmbientSheet()
            .presentationSizing(.form)
        }
        .sheet(item: Binding(
            get: { env.overlays.pendingUserScriptInstall },
            set: { value in
                if value == nil {
                    env.overlays.pendingUserScriptInstall = nil
                    env.overlays.promoteNextQueuedPromptIfPossible()
                }
            }
        )) { request in
            UserScriptInstallPromptView(request: request) {
                env.overlays.pendingUserScriptInstall = nil
                env.overlays.promoteNextQueuedPromptIfPossible()
            }
            .environment(env)
            .browserAmbientSheet()
            .presentationSizing(.form)
        }
        .onReceive(NotificationCenter.default.publisher(for: .velaDismissSettingsSheet)) { _ in
            shell.dismiss(kind: .settings)
        }
        .onChange(of: env.overlays.javascriptDialog?.id) { _, _ in
            if let dialog = env.overlays.javascriptDialog, dialog.kind == .prompt {
                shell.javascriptPromptText = dialog.defaultText
            } else {
                shell.javascriptPromptText = ""
            }
        }
        .sheet(
            isPresented: Binding(
                get: { env.overlays.permissionRequest != nil },
                // Dismissing the sheet by any route other than the two buttons
                // is a refusal. Leaving the request set would make the sheet
                // re-present forever, and never calling WebKit's handler would
                // block the page on a question nobody can answer.
                set: { if !$0 { env.webCoordinator.resolvePermissionRequest(allow: false, remember: false) } }
            )
        ) {
            if let request = env.overlays.permissionRequest {
                PermissionPromptView(request: request) { allow, remember in
                    env.webCoordinator.resolvePermissionRequest(allow: allow, remember: remember)
                }
                .browserAmbientSheet()
                .presentationSizing(.form)
            }
        }
        .fileImporter(
            isPresented: Binding(
                get: { env.overlays.fileUpload != nil },
                set: { if !$0 { env.webCoordinator.resolveFileUpload(nil) } }
            ),
            allowedContentTypes: [.item],
            allowsMultipleSelection: env.overlays.fileUpload?.allowsMultipleSelection ?? false
        ) { result in
            switch result {
            case .success(let urls):
                // A picked file is readable only inside its security scope, and
                // WebKit copies the contents when the handler runs, so access
                // is opened here and left open for WebKit to read through.
                for url in urls {
                    _ = url.startAccessingSecurityScopedResource()
                }
                env.webCoordinator.resolveFileUpload(urls)
            case .failure:
                env.webCoordinator.resolveFileUpload(nil)
            }
        }
    }

    private func modalSyncPresentation<Content: View>(_ content: Content) -> some View {
        content
            .onAppear {
                env.overlays.setShellModalPresented(hasBlockingShellModal)
            }
            .onChange(of: hasBlockingShellModal) { _, presented in
                env.overlays.setShellModalPresented(presented)
            }
    }

    private var hasBlockingShellModal: Bool {
        if shell.hasPresentedSheet { return true }
        if shell.quickLookDownloadURL != nil { return true }
        if offlineNotice != nil { return true }
        if addressNotice != nil { return true }
        if novelNotice != nil { return true }
        if qrCopyNotice != nil { return true }
        if env.privateAccessNotice != nil { return true }
        if env.persistenceNotice != nil { return true }
        if env.downloads.pendingPrompt(windowId: env.windowId) != nil { return true }
        if env.overlays.externalNavigationNotice != nil { return true }
        return false
    }

    /// The bookmarks surface — presented as a consistent sheet on both iPhone
    /// and iPad so it matches History, Downloads, Offline Pages and Settings.
    ///
    /// Split out of `presentations()` because extra modifiers on the main chain
    /// push it past the Swift type checker's budget.
    private func bookmarksPresentations() -> some View {
        shellRoot
            .sheet(isPresented: shell.binding(forKind: .bookmarks)) {
                NavigationStack { BookmarksView(onClose: { showBookmarks = false }) }
                    .environment(env)
                    .environment(\.locale, env.settings.resolvedLocale)
                    .environment(\.layoutDirection, env.settings.appLanguage.resolvedLayoutDirection())
                    .browserListSurface()
                    .browserAmbientSheet()
                    .presentationSizing(.page)
            }
    }

    /// 网页工具: reader, print, PDF, screenshot, source and connection details
    /// for the page on screen.
    ///
    /// Wrapped around the chain rather than added to it for the same reason
    /// the bookmarks layer is: the chain is at the type checker's budget.
    private func pageToolsPresentation<Content: View>(_ content: Content) -> some View {
        content.sheet(isPresented: shell.binding(forKind: .pageTools)) {
            if let tab = activeTab, let webView = tabManager.webView(for: tab.id) {
                PageToolsView(
                    webView: webView,
                    pageTitle: tab.title,
                    pageURL: URL(string: tab.url),
                    isPrivate: tab.privacyMode == .private,
                    onOpenURL: { url in
                        shell.dismiss(kind: .pageTools)
                        navigate(to: url, in: tab)
                    }
                )
                .environment(env)
                .environment(\.locale, env.settings.resolvedLocale)
                .environment(\.layoutDirection, env.settings.appLanguage.resolvedLayoutDirection())
                .browserAmbientSheet()
                .presentationSizing(.page)
            } else {
                Text("当前没有可以操作的网页。")
                    .padding()
                    .environment(\.locale, env.settings.resolvedLocale)
                    .environment(\.layoutDirection, env.settings.appLanguage.resolvedLayoutDirection())
            }
        }
    }

}
