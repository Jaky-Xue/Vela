//
//  BrowserWebCoordinator+UIDelegate.swift
//  Vela
//
//  The UI delegate: window.open, dialogs, permission prompts and file uploads.
//

import Foundation
import UIKit
import UserNotifications
import WebKit

// MARK: - UI delegate

extension BrowserWebCoordinator: WKUIDelegate {
    /// Handles `window.open`.
    ///
    /// WebKit's contract here is narrow: hand back a web view built from the
    /// configuration it passed, or refuse the window. Only the first answer
    /// keeps `window.opener` alive between the page and the window it opened
    /// — answering nil is the browser telling the page its popup was blocked,
    /// whatever the app does next. Vela used to answer nil and open a tab of
    /// its own instead: a sign-in window then had no handle to come back
    /// through, and its page sat on a spinner or fell back to drawing a
    /// half-painted dialog inside itself.
    ///
    /// So the window WebKit asks for is what the page gets, and it is shown
    /// the way a browser shows one — as a tab. There is no separate window
    /// chrome: the page's popup is a page, and it belongs in the strip with
    /// everything else.
    public nonisolated func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        // WebKit asks on the main thread, and the page needs the answer inside
        // this call rather than after a hop, so the main actor is asserted
        // instead of awaited — the same bargain the message bridge makes. The
        // view is written to a local so the asserted block carries no value
        // across the boundary, and a call that ever arrives off the main
        // thread is refused rather than trapped.
        guard Thread.isMainThread else { return nil }
        var window: WKWebView?
        MainActor.assumeIsolated {
            window = self.adoptPopupWindow(
                for: webView,
                configuration: configuration,
                navigationAction: navigationAction
            )
        }
        return window
    }

    /// Puts the window WebKit built into a tab and hands it back.
    ///
    /// The view is created from the configuration WebKit passed — the store
    /// and the scripts are already the opener page's, and the opener link only
    /// exists inside it — so nothing here rebuilds it. The identifier is the
    /// one thing that does not travel in the configuration (its override is a
    /// property of the view), so it is carried across explicitly. The tab is
    /// what makes the window visible.
    @MainActor
    private func adoptPopupWindow(
        for opener: WKWebView,
        configuration: WKWebViewConfiguration,
        navigationAction: WKNavigationAction
    ) -> WKWebView {
        let openerTab = tab(for: opener)
        // The window inherits the page's identity. `customUserAgent` belongs to
        // the view, not to the configuration WebKit cloned for us, so without
        // this a popup presents WebKit's own tablet identifier while the page
        // that opened it claims a desktop one. The windows that matter here are
        // sign-in windows — the OAuth hop ChatGPT takes and X for Grok — and a
        // client whose identifier changes between the page and the window it
        // opened is exactly what a bot check reads as a swapped or automated
        // browser: the challenge then never clears and the flow hangs. The tail
        // and the content mode are set on the configuration before the view is
        // built, because WebKit copies the configuration at that point; the
        // override string is a property of the view, set just after.
        let identity = openerTab.map { webIdentity(for: $0, url: navigationAction.request.url) }
        if let identity {
            if let applicationName = identity.applicationNameForUserAgent {
                configuration.applicationNameForUserAgent = applicationName
            }
            configuration.defaultWebpagePreferences.preferredContentMode =
                identity.contentMode
        }

        let popup = WKWebView(frame: .zero, configuration: configuration)
        // Same rule as the tab's own view: a nil override is not written, so a
        // system identity keeps the suffix WebKit appends.
        if let customIdentifier = identity?.customUserAgent {
            popup.customUserAgent = customIdentifier
        }
        popup.navigationDelegate = self
        popup.uiDelegate = self
        // A private page's popups stay private, and a regular page's follow
        // 无痕模式's routing like every other new page.
        let privacyMode: BrowserSessionPrivacyMode
        if openerTab?.privacyMode == .private {
            privacyMode = .private
        } else {
            privacyMode = tabManager?.newPagePrivacyMode ?? openerTab?.privacyMode ?? .regular
        }

        tabManager?.openTab(
            adopting: popup,
            url: navigationAction.request.url,
            privacyMode: privacyMode,
            openerTabId: openerTab?.id ?? "",
            activate: !settings.preferences.openNewTabsInBackground
        )
        return popup
    }

    public nonisolated func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping () -> Void
    ) {
        let box = WebKitCompletionBox(fallback: (), completionHandler)
        Task { @MainActor in
            let tabId = self.tab(for: webView)?.id ?? ""
            if !tabId.isEmpty, let activeId = self.tabManager?.activeTabId, !activeId.isEmpty, tabId != activeId {
                box.resolve(())
                return
            }
            let dialog = JavaScriptDialog(
                kind: .alert,
                message: message,
                defaultText: "",
                fromUserScript: false,
                tabId: tabId
            )
            if self.overlays.javascriptDialog != nil {
                self.retirePendingDialog()
            }
            self.overlays.presentOrEnqueue(.javascriptAlert(dialog, box))
        }
    }

    public nonisolated func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (Bool) -> Void
    ) {
        let box = WebKitCompletionBox(fallback: false, completionHandler)
        Task { @MainActor in
            let tabId = self.tab(for: webView)?.id ?? ""
            if !tabId.isEmpty, let activeId = self.tabManager?.activeTabId, !activeId.isEmpty, tabId != activeId {
                box.resolve(false)
                return
            }
            let dialog = JavaScriptDialog(
                kind: .confirm,
                message: message,
                defaultText: "",
                fromUserScript: false,
                tabId: tabId
            )
            if self.overlays.javascriptDialog != nil {
                self.retirePendingDialog()
            }
            self.overlays.presentOrEnqueue(.javascriptConfirm(dialog, box))
        }
    }

    public nonisolated func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (String?) -> Void
    ) {
        let box = WebKitCompletionBox<String?>(fallback: nil, completionHandler)
        Task { @MainActor in
            let tabId = self.tab(for: webView)?.id ?? ""
            if !tabId.isEmpty, let activeId = self.tabManager?.activeTabId, !activeId.isEmpty, tabId != activeId {
                box.resolve(nil)
                return
            }
            let dialog = JavaScriptDialog(
                kind: .prompt,
                message: prompt,
                defaultText: defaultText ?? "",
                fromUserScript: false,
                tabId: tabId
            )
            if self.overlays.javascriptDialog != nil {
                self.retirePendingDialog()
            }
            self.overlays.presentOrEnqueue(.javascriptPrompt(dialog, box))
        }
    }

    /// Answers any dialog already showing before a new one takes its place.
    ///
    /// WebKit blocks the page on these completion handlers, and one that is
    /// silently dropped never unblocks it. A page that raises a second dialog
    /// while the first is still on screen — a script firing `alert()` in a
    /// loop, say — would otherwise strand the first handler forever; resolving
    /// it as a cancellation is the only outcome that keeps the page moving.
    @MainActor
    func retirePendingDialog() {
        guard overlays.javascriptDialog != nil else { return }
        resolveJavaScriptDialog(confirmed: false, text: nil)
    }

    /// Media capture permission.
    ///
    /// A request for camera and microphone at once carries both kinds, so a
    /// global default that blocks either one refuses the pair. The prompt
    /// names both, and 「以后对这个网站都这样」 stores both rules.
    public nonisolated func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping (WKPermissionDecision) -> Void
    ) {
        let box = WebKitCompletionBox(fallback: WKPermissionDecision.deny, decisionHandler)
        Task { @MainActor in
            let kinds: [SitePermissionKind]
            switch type {
            case .camera: kinds = [.camera]
            case .microphone: kinds = [.microphone]
            case .cameraAndMicrophone: kinds = [.camera, .microphone]
            @unknown default: kinds = [.camera]
            }
            let tab = self.tab(for: webView)
            self.requestPermission(
                kinds: kinds,
                host: origin.host,
                pageURL: webView.url?.absoluteString ?? tab?.url ?? "",
                pageTitle: tab?.title ?? "",
                tabId: tab?.id ?? ""
            ) { allowed in
                box.resolve(allowed ? .grant : .deny)
            }
        }
    }

    /// Motion and orientation permission.
    public nonisolated func webView(
        _ webView: WKWebView,
        requestDeviceOrientationAndMotionPermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        decisionHandler: @escaping (WKPermissionDecision) -> Void
    ) {
        let box = WebKitCompletionBox(fallback: WKPermissionDecision.deny, decisionHandler)
        Task { @MainActor in
            let tab = self.tab(for: webView)
            self.requestPermission(
                kinds: [.sensor],
                host: origin.host,
                pageURL: webView.url?.absoluteString ?? tab?.url ?? "",
                pageTitle: tab?.title ?? "",
                tabId: tab?.id ?? ""
            ) { allowed in
                box.resolve(allowed ? .grant : .deny)
            }
        }
    }

    /// Resolves the prompt on screen.
    ///
    /// `remember` writes a per-site rule; otherwise the answer is held for the
    /// rest of the session. Either way every covered kind is recorded, so the
    /// access log says what actually happened rather than only what the sheet
    /// asked about.
    public func resolvePermissionRequest(allow: Bool, remember: Bool) {
        guard let request = overlays.permissionRequest else { return }
        overlays.permissionRequest = nil

        let rule: SitePermissionRule = allow ? .allow : .block
        let persistsSiteRule = remember && !request.isPrivate
        let scope: SitePermissionScope = persistsSiteRule
            ? .site
            : (request.isPrivate ? .once : .session)

        if !allow {
            for kind in request.coveredKinds {
                if persistsSiteRule {
                    settings.setSitePermissionRule(.block, host: request.host, kind: kind)
                } else if !request.isPrivate {
                    permissionSessionDecisions[Self.permissionKey(host: request.host, kind: kind)] = .block
                }
                if !request.isPrivate {
                    permissionAudit.record(
                        host: request.host,
                        kind: kind,
                        decision: .denied,
                        scope: scope,
                        pageURL: request.pageURL,
                        pageTitle: request.pageTitle,
                        eventType: .request
                    )
                }
            }
            request.respond(false)
            overlays.schedulePromotion()
            return
        }

        overlays.schedulePromotion()
        Task { @MainActor [weak self] in
            guard let self else {
                request.respond(false)
                return
            }
            var osGranted = true
            for kind in request.coveredKinds {
                let status = await self.systemPermissions.requestSystemAuthorization(for: kind)
                if !status.isUsable {
                    osGranted = false
                    if !request.isPrivate {
                        self.permissionAudit.record(
                            host: request.host,
                            kind: kind,
                            decision: .denied,
                            scope: scope,
                            pageURL: request.pageURL,
                            pageTitle: request.pageTitle,
                            eventType: .systemDenied
                        )
                    }
                } else {
                    if persistsSiteRule {
                        self.settings.setSitePermissionRule(.allow, host: request.host, kind: kind)
                    } else if !request.isPrivate {
                        self.permissionSessionDecisions[Self.permissionKey(host: request.host, kind: kind)] = .allow
                    }
                    if !request.isPrivate {
                        self.permissionAudit.record(
                            host: request.host,
                            kind: kind,
                            decision: .allowed,
                            scope: scope,
                            pageURL: request.pageURL,
                            pageTitle: request.pageTitle,
                            eventType: .request
                        )
                    }
                }
            }
            request.respond(osGranted)
        }
    }

    /// Retires a prompt whose tab navigated away.
    ///
    /// WebKit blocks the page on a media decision handler and the page bridge
    /// blocks its wrapper on the JavaScript answer; either one dropping the
    /// question leaves the caller waiting forever. Denying is the only safe
    /// close.
    public func cancelPendingPermission(tabId: String) {
        guard let request = overlays.permissionRequest, request.tabId == tabId else { return }
        overlays.permissionRequest = nil
        if !request.isPrivate {
            permissionAudit.record(
                host: request.host,
                kind: request.kind,
                decision: .denied,
                scope: .once,
                pageURL: request.pageURL,
                pageTitle: request.pageTitle,
                eventType: .request
            )
        }
        request.respond(false)
    }

    /// Answers one request from the rules, or raises the prompt.
    ///
    /// The order is deliberate: a stored site rule, then this session's answer,
    /// then the kind's default. Only `.ask` at the end of that chain reaches
    /// the user.
    @MainActor
    func requestPermission(
        kinds: [SitePermissionKind],
        host: String,
        pageURL: String = "",
        pageTitle: String = "",
        tabId: String,
        eventType: SitePermissionEventType = .request,
        respond: @escaping (Bool) -> Void
    ) {
        let ordered = SitePermissionKind.allCases.filter { kinds.contains($0) }
        guard !ordered.isEmpty else {
            respond(true)
            return
        }

        // A background tab must not raise a sheet over the page the user is
        // reading. The request is refused immediately; when the tab comes
        // forward, its next attempt is asked normally.
        if !tabId.isEmpty, tabId != tabManager?.activeTabId {
            respond(false)
            return
        }

        let isPrivate = tabManager?.tab(id: tabId)?.privacyMode == .private
        let resolved: [(kind: SitePermissionKind, rule: SitePermissionRule, scope: SitePermissionScope)] =
            ordered.map { kind in
                let match = resolvedPermission(kind: kind, host: host)
                return (kind, match.rule, match.scope)
            }

        if resolved.contains(where: { $0.rule == .block }) {
            recordAutomaticDecisions(
                resolved,
                host: host,
                pageURL: pageURL,
                pageTitle: pageTitle,
                eventType: eventType,
                shouldRecord: !isPrivate
            )
            respond(false)
            return
        }

        if resolved.allSatisfy({ $0.rule == .allow }) {
            Task { @MainActor [weak self] in
                guard let self else {
                    respond(false)
                    return
                }
                var allOSGranted = true
                for item in resolved {
                    let osStatus = await self.systemPermissions.requestSystemAuthorization(for: item.kind)
                    let granted = osStatus.isUsable
                    if !granted { allOSGranted = false }
                    if !isPrivate {
                        self.permissionAudit.record(
                            host: host,
                            kind: item.kind,
                            decision: granted ? .allowed : .denied,
                            scope: item.scope,
                            pageURL: pageURL,
                            pageTitle: pageTitle,
                            eventType: granted ? eventType : .systemDenied
                        )
                    }
                }
                respond(allOSGranted)
            }
            return
        }

        // One prompt at a time. A page that asks again while the sheet is up
        // is refused rather than stacked; leaving it unanswered would hang the
        // page just as badly.
        guard overlays.permissionRequest == nil else {
            if !isPrivate {
                permissionAudit.record(
                    host: host,
                    kind: ordered[0],
                    decision: .denied,
                    scope: .once,
                    pageURL: pageURL,
                    pageTitle: pageTitle,
                    eventType: eventType
                )
            }
            respond(false)
            return
        }

        let askKind = resolved.first(where: { $0.rule == .ask })?.kind ?? ordered[0]
        let currentOSStatus = systemPermissions.status(for: askKind)
        let guardedRespond = WebKitCompletionBox(fallback: false, respond)
        let request = SitePermissionRequest(
            tabId: tabId,
            host: host,
            pageURL: pageURL,
            pageTitle: pageTitle,
            kind: askKind,
            coveredKinds: ordered,
            isPrivate: isPrivate,
            systemStatus: currentOSStatus,
            respond: { guardedRespond.resolve($0) }
        )
        overlays.presentOrEnqueue(.permission(request))
    }

    @MainActor
    private func resolvedPermission(
        kind: SitePermissionKind,
        host: String
    ) -> (rule: SitePermissionRule, scope: SitePermissionScope) {
        if let site = settings.preferences.sitePermissionRule(host: host, kind: kind) {
            return (site, .site)
        }
        let key = Self.permissionKey(host: host, kind: kind)
        if let session = permissionSessionDecisions[key] {
            return (session, .session)
        }
        return (settings.preferences.sitePermissions[kind], .default)
    }

    @MainActor
    private func recordAutomaticDecisions(
        _ resolved: [(kind: SitePermissionKind, rule: SitePermissionRule, scope: SitePermissionScope)],
        host: String,
        pageURL: String,
        pageTitle: String,
        eventType: SitePermissionEventType,
        shouldRecord: Bool
    ) {
        guard shouldRecord else { return }
        for item in resolved {
            permissionAudit.record(
                host: host,
                kind: item.kind,
                decision: item.rule == .allow ? .allowed : .denied,
                scope: item.scope,
                pageURL: pageURL,
                pageTitle: pageTitle,
                eventType: eventType
            )
        }
    }

    static func permissionKey(host: String, kind: SitePermissionKind) -> String {
        host.lowercased() + "|" + kind.rawValue
    }

    /// Answers a question from the page-side permission bridge.
    ///
    /// The bridge posts a request id; the reply is a call back into that same
    /// document. A navigation in the meantime retires the request, and the
    /// evaluation then has no promise to resolve, which is correct.
    @MainActor
    func handlePermissionAsk(_ message: WKScriptMessage, webView: WKWebView) {
        guard message.frameInfo.isMainFrame,
              let tab = tab(for: webView),
              let payload = message.body as? [String: Any],
              let requestId = payload["id"] as? String,
              let rawKind = payload["kind"] as? String,
              let kind = SitePermissionKind(rawValue: rawKind) else { return }

        let reportedURL = (payload["url"] as? String) ?? webView.url?.absoluteString ?? tab.url
        let reportedTitle = (payload["pageTitle"] as? String) ?? tab.title
        guard let host = URL(string: reportedURL)?.host ?? URL(string: tab.url)?.host, !host.isEmpty else {
            return
        }

        let action = (payload["action"] as? String) ?? "request"
        if kind == .notification, action == "deliver" {
            let title = ((payload["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let body = (payload["body"] as? String) ?? ""
            requestPermission(
                kinds: [.notification],
                host: host,
                pageURL: reportedURL,
                pageTitle: reportedTitle,
                tabId: tab.id,
                eventType: .usage
            ) { allowed in
                if allowed, !title.isEmpty {
                    let content = UNMutableNotificationContent()
                    content.title = title
                    content.subtitle = host
                    content.body = body
                    content.sound = .default
                    let request = UNNotificationRequest(
                        identifier: "vela-web-\(UUID().uuidString)",
                        content: content,
                        trigger: nil
                    )
                    UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
                }
                let literal = self.jsonLiteral(requestId)
                let flag = allowed ? "true" : "false"
                let script = "window.__velaPermissionResolve(\(literal), \(flag));"
                webView.evaluateJavaScript(script, completionHandler: nil)
            }
            return
        }

        requestPermission(
            kinds: [kind],
            host: host,
            pageURL: reportedURL,
            pageTitle: reportedTitle,
            tabId: tab.id,
            eventType: .usage
        ) { allowed in
            let literal = self.jsonLiteral(requestId)
            let flag = allowed ? "true" : "false"
            let script = "window.__velaPermissionResolve(\(literal), \(flag));"
            webView.evaluateJavaScript(script, completionHandler: nil)
        }
    }

    /// File uploads.
    ///
    /// Returning without calling the completion handler would hang the page, so
    /// the handler is always called; cancelling means calling it with no URL,
    /// which the page sees as "user cancelled".
    ///
    /// `WKOpenPanelParameters` only exists on iOS 18.4 and later — WebKit added
    /// the hook then, and before it the app had no way into the file picker. On
    /// older systems this delegate method is absent and WebKit's own picker
    /// handles the input, so uploads still work; they just skip Vela's UI.
    @available(iOS 18.4, *)
    public nonisolated func webView(
        _ webView: WKWebView,
        runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping ([URL]?) -> Void
    ) {
        let box = WebKitCompletionBox<[URL]?>(fallback: nil, completionHandler)
        Task { @MainActor in
            let tabId = self.tab(for: webView)?.id ?? ""
            if !tabId.isEmpty, let activeId = self.tabManager?.activeTabId, !activeId.isEmpty, tabId != activeId {
                box.resolve(nil)
                return
            }
            let request = FileUploadRequest(
                tabId: tabId,
                allowsMultipleSelection: parameters.allowsMultipleSelection,
                completionHandler: { box.resolve($0) }
            )
            self.overlays.presentOrEnqueue(.fileUpload(request))
        }
    }

    /// The long-press menu for a link or image.
    ///
    /// Returning nil keeps WebKit's own menu, which already offers open, copy,
    /// share and save-image; Vela adds its own entries through the shell instead
    /// of rebuilding the system menu.
    public nonisolated func webView(
        _ webView: WKWebView,
        contextMenuConfigurationForElement elementInfo: WKContextMenuElementInfo,
        completionHandler: @escaping (UIContextMenuConfiguration?) -> Void
    ) {
        completionHandler(nil)
    }
}

// MARK: - Dialog plumbing

extension BrowserWebCoordinator {
    /// Resolves the pending JavaScript dialog.
    public func resolveJavaScriptDialog(confirmed: Bool, text: String?) {
        guard let dialog = overlays.javascriptDialog else { return }
        overlays.javascriptDialog = nil

        switch dialog.kind {
        case .alert:
            let completion = overlays.javascriptAlertCompletion
            overlays.javascriptAlertCompletion = nil
            completion?()
        case .confirm:
            let completion = overlays.javascriptConfirmCompletion
            overlays.javascriptConfirmCompletion = nil
            completion?(confirmed)
        case .prompt:
            let completion = overlays.javascriptPromptCompletion
            overlays.javascriptPromptCompletion = nil
            completion?(text)
        }
        overlays.schedulePromotion()
    }

    /// Resolves the pending file upload.
    ///
    /// WebKit blocks the page until the completion handler runs, so a dismissal
    /// by any route — the picker's cancel button, a swipe — still has to call
    /// it, with `nil` for "user cancelled". Never calling it hangs the page on
    /// a question nobody can answer.
    public func resolveFileUpload(_ urls: [URL]?) {
        guard let request = overlays.fileUpload else { return }
        overlays.fileUpload = nil
        request.completionHandler(urls)
        overlays.schedulePromotion()
    }

    /// Retires every active and queued blocking WebKit prompt belonging to `tabId`.
    /// Called on tab navigation, tab close, or tab switch so no WebKit completion
    /// handler is ever stranded.
    public func cancelPendingPrompts(forTabId tabId: String) {
        guard !tabId.isEmpty else { return }
        overlays.cancelQueuedPrompts(forTabId: tabId)
        cancelPendingPermission(tabId: tabId)
        if overlays.javascriptDialog?.tabId == tabId {
            resolveJavaScriptDialog(confirmed: false, text: nil)
        }
        if overlays.fileUpload?.tabId == tabId {
            resolveFileUpload(nil)
        }
        if overlays.externalNavigation?.tabId == tabId {
            overlays.externalNavigation = nil
            overlays.schedulePromotion()
        }
    }
}
