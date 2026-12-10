//
//  LoginWebSheet.swift
//  Vela
//
//  Native UIKit sign-in browser sheet for Google and Apple accounts.
//
//  Layout contract:
//  - Presented as a native UIKit/SwiftUI sheet (`.page` sizing on iPad,
//    large sheet on iPhone) rather than a stacked `.fullScreenCover` with a
//    hand-lifted SwiftUI card.
//  - The top bar is pinned strictly to `view.safeAreaLayoutGuide.topAnchor`
//    so it never drifts under the status bar or top layer.
//  - The `WKWebView` bottom is pinned to `view.keyboardLayoutGuide.topAnchor`
//    with `followsUndockedKeyboard = false`, so docked keyboards never cover
//    focused inputs or fixed-bottom buttons while floating iPad keyboards
//    never disturb the viewport.
//  - Shares `WKWebsiteDataStore.default()` and injects zero scripts.
//

import SwiftUI
import UIKit
import WebKit

struct LoginWebSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    let provider: WebAccountProvider
    var onFinish: () -> Void

    var body: some View {
        LoginWebSheetRepresentable(
            provider: provider,
            style: colorScheme == .dark ? .dark : .light,
            onCheckSignedIn: {
                await env.services.webAccounts.refreshSessions()
                return env.services.webAccounts.session(for: provider) == .signedIn
            },
            onDismiss: {
                onFinish()
                dismiss()
            }
        )
        .ignoresSafeArea()
    }
}

/// The configuration the sign-in page runs in.
///
/// Deliberately bare: no content blocker, no message bridge, and no userscripts.
/// Shares `WKWebsiteDataStore.default()` so signing in here signs in for the
/// entire browser.
enum LoginWebConfiguration {
    static func make() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.applicationNameForUserAgent = BrowserUserAgent.safariTail
        configuration.websiteDataStore = .default()
        return configuration
    }
}

private struct LoginWebSheetRepresentable: UIViewControllerRepresentable {
    let provider: WebAccountProvider
    let style: UIUserInterfaceStyle
    let onCheckSignedIn: () async -> Bool
    let onDismiss: () -> Void

    func makeUIViewController(context: Context) -> LoginWebViewController {
        let controller = LoginWebViewController(
            provider: provider,
            onCheckSignedIn: onCheckSignedIn,
            onDismiss: onDismiss
        )
        controller.overrideUserInterfaceStyle = style
        return controller
    }

    func updateUIViewController(_ controller: LoginWebViewController, context: Context) {
        if controller.overrideUserInterfaceStyle != style {
            controller.overrideUserInterfaceStyle = style
        }
        controller.onCheckSignedIn = onCheckSignedIn
        controller.onDismiss = onDismiss
    }
}

@MainActor
final class LoginWebViewController: UIViewController, WKNavigationDelegate, WKUIDelegate {
    let provider: WebAccountProvider
    var onCheckSignedIn: () async -> Bool
    var onDismiss: () -> Void

    let webView: WKWebView

    private let topBar = UIView()
    private let separator = UIView()
    private let progressView = UIProgressView(progressViewStyle: .bar)
    private let backButton = UIButton(type: .system)
    private let forwardButton = UIButton(type: .system)
    private let reloadButton = UIButton(type: .system)
    private let doneButton = UIButton(type: .system)
    private let hostStack = UIStackView()
    private let lockIcon = UIImageView()
    private let hostLabel = UILabel()
    private let signedInBadge = UILabel()

    private var progressObservation: NSKeyValueObservation?
    private var backObservation: NSKeyValueObservation?
    private var forwardObservation: NSKeyValueObservation?
    private var urlObservation: NSKeyValueObservation?
    private var loadingObservation: NSKeyValueObservation?
    private var sessionCheckTask: Task<Void, Never>?

    init(
        provider: WebAccountProvider,
        onCheckSignedIn: @escaping () async -> Bool = { false },
        onDismiss: @escaping () -> Void = {}
    ) {
        self.provider = provider
        self.onCheckSignedIn = onCheckSignedIn
        self.onDismiss = onDismiss
        self.webView = WKWebView(frame: .zero, configuration: LoginWebConfiguration.make())
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        return nil
    }

    deinit {
        sessionCheckTask?.cancel()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        // Floating iPad keyboards must never shrink the viewport; docked
        // keyboards smoothly raise the bottom edge so inputs stay visible.
        view.keyboardLayoutGuide.followsUndockedKeyboard = false
        view.keyboardLayoutGuide.usesBottomSafeArea = false

        configureTopBar()
        configureWebView()
        observeWebView()

        if let url = provider.signInURL {
            updateHostDisplay(for: url)
            webView.load(URLRequest(url: url))
        } else {
            hostLabel.text = provider.displayName
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        sessionCheckTask?.cancel()
    }

    private func configureTopBar() {
        topBar.translatesAutoresizingMaskIntoConstraints = false
        topBar.backgroundColor = .systemBackground
        view.addSubview(topBar)

        separator.translatesAutoresizingMaskIntoConstraints = false
        separator.backgroundColor = .separator
        topBar.addSubview(separator)

        let symbolConfig = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)

        backButton.setImage(UIImage(systemName: "chevron.left", withConfiguration: symbolConfig), for: .normal)
        backButton.tintColor = .label
        backButton.isEnabled = false
        backButton.accessibilityLabel = "后退"
        backButton.addTarget(self, action: #selector(goBack), for: .touchUpInside)

        forwardButton.setImage(UIImage(systemName: "chevron.right", withConfiguration: symbolConfig), for: .normal)
        forwardButton.tintColor = .label
        forwardButton.isEnabled = false
        forwardButton.accessibilityLabel = "前进"
        forwardButton.addTarget(self, action: #selector(goForward), for: .touchUpInside)

        reloadButton.setImage(UIImage(systemName: "arrow.clockwise", withConfiguration: symbolConfig), for: .normal)
        reloadButton.tintColor = .secondaryLabel
        reloadButton.accessibilityLabel = "刷新"
        reloadButton.addTarget(self, action: #selector(reloadOrStop), for: .touchUpInside)

        var doneConfig = UIButton.Configuration.plain()
        doneConfig.title = "完成"
        doneConfig.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 4)
        doneConfig.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 16, weight: .semibold)
            return out
        }
        doneButton.configuration = doneConfig
        doneButton.addTarget(self, action: #selector(finishSignIn), for: .touchUpInside)

        let navButtons = UIStackView(arrangedSubviews: [backButton, forwardButton])
        navButtons.axis = .horizontal
        navButtons.spacing = 4
        navButtons.alignment = .center
        navButtons.translatesAutoresizingMaskIntoConstraints = false
        topBar.addSubview(navButtons)

        let trailingStack = UIStackView(arrangedSubviews: [reloadButton, doneButton])
        trailingStack.axis = .horizontal
        trailingStack.spacing = 4
        trailingStack.alignment = .center
        trailingStack.translatesAutoresizingMaskIntoConstraints = false
        topBar.addSubview(trailingStack)

        lockIcon.image = UIImage(
            systemName: "lock.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        )
        lockIcon.tintColor = .secondaryLabel
        lockIcon.setContentHuggingPriority(.required, for: .horizontal)
        lockIcon.setContentCompressionResistancePriority(.required, for: .horizontal)

        hostLabel.font = .systemFont(ofSize: 14, weight: .medium)
        hostLabel.textColor = .label
        hostLabel.lineBreakMode = .byTruncatingMiddle
        hostLabel.textAlignment = .center

        signedInBadge.text = "已登录"
        signedInBadge.font = .systemFont(ofSize: 11, weight: .semibold)
        signedInBadge.textColor = .systemGreen
        signedInBadge.isHidden = true
        signedInBadge.setContentHuggingPriority(.required, for: .horizontal)
        signedInBadge.setContentCompressionResistancePriority(.required, for: .horizontal)

        hostStack.axis = .horizontal
        hostStack.spacing = 5
        hostStack.alignment = .center
        hostStack.translatesAutoresizingMaskIntoConstraints = false
        hostStack.addArrangedSubview(lockIcon)
        hostStack.addArrangedSubview(hostLabel)
        hostStack.addArrangedSubview(signedInBadge)
        topBar.addSubview(hostStack)

        progressView.translatesAutoresizingMaskIntoConstraints = false
        progressView.trackTintColor = .clear
        progressView.progressTintColor = view.tintColor
        progressView.isHidden = true
        view.addSubview(progressView)

        let centerConstraint = hostStack.centerXAnchor.constraint(equalTo: topBar.centerXAnchor)
        centerConstraint.priority = .defaultHigh

        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            topBar.heightAnchor.constraint(equalToConstant: 52),

            navButtons.leadingAnchor.constraint(equalTo: topBar.leadingAnchor, constant: 10),
            navButtons.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            backButton.widthAnchor.constraint(equalToConstant: 34),
            backButton.heightAnchor.constraint(equalToConstant: 36),
            forwardButton.widthAnchor.constraint(equalToConstant: 34),
            forwardButton.heightAnchor.constraint(equalToConstant: 36),

            trailingStack.trailingAnchor.constraint(equalTo: topBar.trailingAnchor, constant: -10),
            trailingStack.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            reloadButton.widthAnchor.constraint(equalToConstant: 34),
            reloadButton.heightAnchor.constraint(equalToConstant: 36),

            centerConstraint,
            hostStack.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            hostStack.leadingAnchor.constraint(greaterThanOrEqualTo: navButtons.trailingAnchor, constant: 8),
            hostStack.trailingAnchor.constraint(lessThanOrEqualTo: trailingStack.leadingAnchor, constant: -8),

            separator.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: topBar.trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: topBar.bottomAnchor),
            separator.heightAnchor.constraint(equalToConstant: 0.5),

            progressView.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            progressView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            progressView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            progressView.heightAnchor.constraint(equalToConstant: 2)
        ])
    }

    private func configureWebView() {
        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.backgroundColor = .systemBackground
        webView.isOpaque = true
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.keyboardDismissMode = .interactive
        webView.scrollView.contentInsetAdjustmentBehavior = .automatic

        view.insertSubview(webView, belowSubview: progressView)

        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor)
        ])
    }

    private func observeWebView() {
        progressObservation = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] webView, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let progress = Float(webView.estimatedProgress)
                self.progressView.setProgress(progress, animated: true)
                self.progressView.isHidden = progress >= 1.0 || !webView.isLoading
            }
        }

        loadingObservation = webView.observe(\.isLoading, options: [.new]) { [weak self] webView, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let symbol = webView.isLoading ? "xmark" : "arrow.clockwise"
                let config = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
                self.reloadButton.setImage(UIImage(systemName: symbol, withConfiguration: config), for: .normal)
                self.progressView.isHidden = !webView.isLoading
            }
        }

        backObservation = webView.observe(\.canGoBack, options: [.new]) { [weak self] webView, _ in
            Task { @MainActor [weak self] in
                self?.backButton.isEnabled = webView.canGoBack
            }
        }

        forwardObservation = webView.observe(\.canGoForward, options: [.new]) { [weak self] webView, _ in
            Task { @MainActor [weak self] in
                self?.forwardButton.isEnabled = webView.canGoForward
            }
        }

        urlObservation = webView.observe(\.url, options: [.new]) { [weak self] webView, _ in
            Task { @MainActor [weak self] in
                self?.updateHostDisplay(for: webView.url)
            }
        }
    }

    private func updateHostDisplay(for url: URL?) {
        let host = url?.host ?? provider.displayName
        hostLabel.text = host
        lockIcon.isHidden = (url?.scheme?.lowercased() != "https")
    }

    private func scheduleSessionCheck() {
        sessionCheckTask?.cancel()
        sessionCheckTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let signedIn = await self.onCheckSignedIn()
            guard !Task.isCancelled else { return }
            if self.signedInBadge.isHidden == signedIn {
                UIView.animate(withDuration: 0.2) {
                    self.signedInBadge.isHidden = !signedIn
                }
            }
        }
    }

    // MARK: - Actions

    @objc private func goBack() {
        if webView.canGoBack {
            webView.goBack()
        }
    }

    @objc private func goForward() {
        if webView.canGoForward {
            webView.goForward()
        }
    }

    @objc private func reloadOrStop() {
        if webView.isLoading {
            webView.stopLoading()
        } else {
            webView.reload()
        }
    }

    @objc private func finishSignIn() {
        view.endEditing(true)
        onDismiss()
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        updateHostDisplay(for: webView.url)
        scheduleSessionCheck()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        progressView.isHidden = true
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) {
        progressView.isHidden = true
    }

    // MARK: - WKUIDelegate

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.request.url != nil {
            webView.load(navigationAction.request)
        }
        return nil
    }
}
