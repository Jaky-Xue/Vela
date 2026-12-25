//
//  WebPageOverlays.swift
//  Vela
//
//  The transient chrome the shell draws over a page: the native stand-ins for a
//  page's own dialogs, the external-navigation prompt, the media-capture prompt,
//  the file picker, the find bar and the element picker.
//
//  These live apart from the web engine deliberately. Each one is a value the
//  shell renders and the user answers, so a view that shows a dialog should
//  observe the dialog state and nothing else. Holding them on the engine made
//  every view that read one of them depend on the whole WebKit surface, and made
//  the engine the busiest observable in the app for no reason beyond convenience.
//
//  The split follows the same line WebKit does: `WKNavigationDelegate` and
//  `WKUIDelegate` hand a question to the app, and the answer is a value the UI
//  owns. The delegate methods stay on the engine; the values land here.
//

import Foundation
import WebKit
import Observation

/// Guarantees that a WebKit completion/decision handler is invoked exactly once,
/// even if the owning overlay request is dropped, replaced, or deallocated.
public final class WebKitCompletionBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var handler: ((Value) -> Void)?
    private let fallbackValue: Value

    public init(fallback: Value, _ handler: @escaping (Value) -> Void) {
        self.fallbackValue = fallback
        self.handler = handler
    }

    public func resolve(_ value: Value) {
        lock.lock()
        let callback = handler
        handler = nil
        lock.unlock()
        guard let callback else { return }
        if Thread.isMainThread {
            callback(value)
        } else {
            DispatchQueue.main.async {
                callback(value)
            }
        }
    }

    deinit {
        lock.lock()
        let callback = handler
        handler = nil
        lock.unlock()
        guard let callback else { return }
        let fallback = fallbackValue
        if Thread.isMainThread {
            callback(fallback)
        } else {
            DispatchQueue.main.async {
                callback(fallback)
            }
        }
    }
}

@MainActor
@Observable
public final class WebPageOverlays {
    /// Maximum time a queued WebKit prompt waits behind another modal before
    /// being auto-cancelled so the web content process is never stranded.
    public static let queuedPromptTimeoutNanoseconds: UInt64 = 60_000_000_000

    /// An `alert` / `confirm` / `prompt` a page raised, held until the user
    /// answers the shell's dialog.
    public var javascriptDialog: JavaScriptDialog?

    /// A non-`http(s)` URL or Universal Link the page asked to open, held while
    /// the policy is `ask`. A policy of `allow` or `block` never reaches here.
    public var externalNavigation: ExternalNavigationRequest?
    /// Transient error notice when launching an external app failed (e.g. not installed).
    public var externalNavigationNotice: String?

    /// A camera or microphone request waiting on the user.
    public var permissionRequest: SitePermissionRequest?

    /// The element the user picked while the picker was armed.
    public var elementPick: ElementPickResult?

    /// A `*.user.js` link the page tried to open, held while the shell offers
    /// to install it.
    ///
    /// A userscript manager's job at a `.user.js` link is to install the
    /// script, not to print its source as a text page. The navigation is
    /// cancelled at the policy stage and the URL is handed here; the install
    /// sheet fetches, parses and shows it before anything is stored.
    public var pendingUserScriptInstall: UserScriptInstallRequest?

    /// A file upload the page is blocked on. The shell presents the picker and
    /// then calls the stored handler.
    public var fileUpload: FileUploadRequest?

    /// Find-in-page state, read by the find bar.
    public var findResult = FindResult(count: 0, index: -1)

    /// Element picker mode. Armed by the shell, consumed on the next pick.
    public var isElementPickerArmed = false

    /// Commands the active page's user scripts registered with
    /// `GM_registerMenuCommand`. The menu panel lists them; they are cleared
    /// when the page navigates, because the functions live in that document.
    public var userScriptMenuCommands: [UserScriptMenuCommand] = []
    public var userScriptRuntimeErrors: [String: String] = [:]

    /// `alert` / `confirm` / `prompt` completion handlers.
    ///
    /// WebKit blocks the page on these, so the handler is held until the user
    /// answers. They sit next to the dialog they belong to rather than on the
    /// engine, so there is one place that owns the lifetime of a prompt.
    var javascriptAlertCompletion: (() -> Void)?
    var javascriptConfirmCompletion: ((Bool) -> Void)?
    var javascriptPromptCompletion: ((String?) -> Void)?

    // MARK: - Modal presentation coordination queue

    enum QueuedPromptKind {
        case javascriptAlert(JavaScriptDialog, WebKitCompletionBox<Void>)
        case javascriptConfirm(JavaScriptDialog, WebKitCompletionBox<Bool>)
        case javascriptPrompt(JavaScriptDialog, WebKitCompletionBox<String?>)
        case permission(SitePermissionRequest)
        case fileUpload(FileUploadRequest)
        case externalNavigation(ExternalNavigationRequest)

        var tabId: String {
            switch self {
            case let .javascriptAlert(dialog, _),
                 let .javascriptConfirm(dialog, _),
                 let .javascriptPrompt(dialog, _):
                return dialog.tabId
            case let .permission(request):
                return request.tabId
            case let .fileUpload(request):
                return request.tabId
            case let .externalNavigation(request):
                return request.tabId
            }
        }

        @MainActor
        func cancelSafely() {
            switch self {
            case let .javascriptAlert(_, box):
                box.resolve(())
            case let .javascriptConfirm(_, box):
                box.resolve(false)
            case let .javascriptPrompt(_, box):
                box.resolve(nil)
            case let .permission(request):
                request.respond(false)
            case let .fileUpload(request):
                request.completionHandler(nil)
            case let .externalNavigation(request):
                request.onStayInBrowser?()
            }
        }
    }

    private struct QueuedPromptEntry {
        let id: UUID
        let kind: QueuedPromptKind
        let timeoutTask: Task<Void, Never>
    }

    /// True while the browser shell is presenting a native modal sheet or alert.
    /// WebKit prompts wait in `queuedPrompts` until this clears so UIKit never
    /// drops a blocking WebKit dialog during a concurrent presentation.
    @ObservationIgnored public private(set) var isShellModalPresented = false
    @ObservationIgnored private var queuedPrompts: [QueuedPromptEntry] = []
    @ObservationIgnored private var promoteTask: Task<Void, Never>?

    public var queuedPromptCount: Int { queuedPrompts.count }

    public var hasActiveWebModal: Bool {
        javascriptDialog != nil
            || permissionRequest != nil
            || fileUpload != nil
            || externalNavigation != nil
            || elementPick != nil
            || pendingUserScriptInstall != nil
    }

    public var canPresentWebModalNow: Bool {
        !isShellModalPresented && !hasActiveWebModal
    }

    public init() {}

    public func setShellModalPresented(_ presented: Bool) {
        guard isShellModalPresented != presented else { return }
        isShellModalPresented = presented
        if !presented {
            schedulePromotion()
        }
    }

    func presentOrEnqueue(
        _ kind: QueuedPromptKind,
        timeoutNanoseconds: UInt64 = WebPageOverlays.queuedPromptTimeoutNanoseconds
    ) {
        if canPresentWebModalNow {
            installImmediately(kind)
            return
        }
        // Cap queue depth to prevent runaway scripts from piling up unbounded prompts.
        guard queuedPrompts.count < 16 else {
            kind.cancelSafely()
            return
        }
        let id = UUID()
        let timeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: timeoutNanoseconds)
            guard !Task.isCancelled, let self else { return }
            self.expireQueuedPrompt(id: id)
        }
        queuedPrompts.append(QueuedPromptEntry(id: id, kind: kind, timeoutTask: timeoutTask))
    }

    private func expireQueuedPrompt(id: UUID) {
        guard let index = queuedPrompts.firstIndex(where: { $0.id == id }) else { return }
        let removed = queuedPrompts.remove(at: index)
        removed.timeoutTask.cancel()
        removed.kind.cancelSafely()
    }

    func schedulePromotion() {
        guard !queuedPrompts.isEmpty else { return }
        promoteTask?.cancel()
        promoteTask = Task { @MainActor [weak self] in
            // Yield one turn so UIKit finishes dismissing the outgoing sheet/alert.
            await Task.yield()
            guard !Task.isCancelled, let self else { return }
            self.promoteTask = nil
            self.promoteNextQueuedPromptIfPossible()
        }
    }

    public func promoteNextQueuedPromptIfPossible() {
        guard canPresentWebModalNow, !queuedPrompts.isEmpty else { return }
        let next = queuedPrompts.removeFirst()
        next.timeoutTask.cancel()
        installImmediately(next.kind)
    }

    public func cancelQueuedPrompts(forTabId tabId: String) {
        guard !tabId.isEmpty else { return }
        var remaining: [QueuedPromptEntry] = []
        remaining.reserveCapacity(queuedPrompts.count)
        for entry in queuedPrompts {
            if entry.kind.tabId == tabId {
                entry.timeoutTask.cancel()
                entry.kind.cancelSafely()
            } else {
                remaining.append(entry)
            }
        }
        queuedPrompts = remaining
    }

    public func cancelAllQueuedPrompts() {
        promoteTask?.cancel()
        promoteTask = nil
        let pending = queuedPrompts
        queuedPrompts.removeAll()
        for entry in pending {
            entry.timeoutTask.cancel()
            entry.kind.cancelSafely()
        }
    }

    private func installImmediately(_ kind: QueuedPromptKind) {
        switch kind {
        case let .javascriptAlert(dialog, box):
            javascriptDialog = dialog
            javascriptAlertCompletion = { box.resolve(()) }
        case let .javascriptConfirm(dialog, box):
            javascriptDialog = dialog
            javascriptConfirmCompletion = { box.resolve($0) }
        case let .javascriptPrompt(dialog, box):
            javascriptDialog = dialog
            javascriptPromptCompletion = { box.resolve($0) }
        case let .permission(request):
            permissionRequest = request
        case let .fileUpload(request):
            fileUpload = request
        case let .externalNavigation(request):
            externalNavigation = request
        }
    }
}

// MARK: - Overlay values

/// A page-originated dialog waiting for the shell to render it.
public struct JavaScriptDialog: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable {
        case alert
        case confirm
        case prompt
    }

    public let id = UUID()
    public var kind: Kind
    public var message: String
    public var defaultText: String
    /// True when a user script raised it, which the shell labels differently so
    /// the user knows the page is not the source.
    public var fromUserScript: Bool
    public var tabId: String
}

/// A `*.user.js` navigation waiting for the install prompt.
public struct UserScriptInstallRequest: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public var url: URL
    public var tabId: String
    /// The host of the page that offered the link, so the prompt can say where
    /// the install request came from.
    public var sourceHost: String
}

/// A navigation the page asked for that would leave the browser.
public struct ExternalNavigationRequest: Identifiable, Sendable {
    public let id = UUID()
    public var url: URL
    public var sourceHost: String
    public var sourceURL: String = ""
    public var targetAppName: String
    public var isUniversalLink: Bool = false
    public var tabId: String
    public var onStayInBrowser: (@MainActor @Sendable () -> Void)? = nil

    public init(
        url: URL,
        sourceHost: String,
        sourceURL: String = "",
        targetAppName: String? = nil,
        isUniversalLink: Bool = false,
        tabId: String,
        onStayInBrowser: (@MainActor @Sendable () -> Void)? = nil
    ) {
        self.url = url
        self.sourceHost = sourceHost
        self.sourceURL = sourceURL
        self.targetAppName = targetAppName ?? ExternalAppDirectory.appName(for: url)
        self.isUniversalLink = isUniversalLink
        self.tabId = tabId
        self.onStayInBrowser = onStayInBrowser
    }

    /// The scheme's human name, used by the prompt copy.
    public var displayScheme: String {
        url.scheme?.lowercased() ?? "unknown"
    }
}

/// One site-permission question waiting on the user.
///
/// `respond` is the one path back to whatever asked: WebKit's decision
/// handler for camera, microphone and motion, or the page bridge's JavaScript
/// resolver for location, clipboard and notifications. The prompt does not
/// know which, which is what lets one sheet answer every kind.
public struct SitePermissionRequest: Identifiable {
    public let id = UUID()
    /// The tab that asked. A navigation in that tab retires the request.
    public var tabId: String
    public var host: String
    public var pageURL: String = ""
    public var pageTitle: String = ""
    /// The kind shown in the prompt.
    public var kind: SitePermissionKind
    /// Every kind the answer applies to. A media request for camera and
    /// microphone at once carries two; every other request carries one.
    public var coveredKinds: [SitePermissionKind]
    /// Whether the tab is private. A private tab's answer is never written to
    /// the site rules: 无痕 promises that nothing about the session outlives it.
    public var isPrivate: Bool
    public var systemStatus: SystemPermissionStatus = .authorized
    public var respond: (Bool) -> Void

    /// The kinds named in the prompt, e.g. 相机与麦克风.
    public var coveredDisplayName: String {
        coveredKinds.map(\.displayName).joined(separator: "与")
    }
}

/// A file upload holding the completion handler the page is blocked on.
public struct FileUploadRequest: Identifiable {
    public let id = UUID()
    public var tabId: String = ""
    public var allowsMultipleSelection: Bool
    public var completionHandler: ([URL]?) -> Void

    public init(
        tabId: String = "",
        allowsMultipleSelection: Bool,
        completionHandler: @escaping ([URL]?) -> Void
    ) {
        self.tabId = tabId
        self.allowsMultipleSelection = allowsMultipleSelection
        self.completionHandler = completionHandler
    }
}

/// What the element picker reported for a tap.
public struct ElementPickResult: Identifiable, Sendable {
    public let id = UUID()
    public var selector: String
    public var host: String
    public var matchedElementCount: Int
    /// The tag of the element the user actually tapped, so the confirmation
    /// can name it instead of showing a bare selector.
    public var tagName: String = ""
    /// A short text preview from the element, for the same reason.
    public var textPreview: String = ""
}

/// The find bar's position in the page's matches.
public struct FindResult: Equatable, Sendable {
    public var count: Int
    public var index: Int

    public var displayText: String {
        guard count > 0, index >= 0 else { return "无结果" }
        return "\(index + 1)/\(count)"
    }
}
