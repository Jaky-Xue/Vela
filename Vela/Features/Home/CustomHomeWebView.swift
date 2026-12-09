//
//  CustomHomeWebView.swift
//  Vela
//
//  Renders the user's custom HTML (`vela-home://local/index.html`) or custom
//  homepage URL inside an isolated WKWebView, routing external navigations and
//  bridge calls back into the browser shell.
//

import SwiftUI
import UIKit
import WebKit

struct CustomHomeWebView: View {
    var settings: SettingsService
    var isPrivate: Bool
    var onNavigate: (URL) -> Void
    var onOpenInNewTab: (URL) -> Void
    var onSearch: (String) -> Void
    var onChromeSwipe: ((CGFloat) -> Void)?
    var onOpenSettings: () -> Void
    var onSwitchToNative: () -> Void

    @Environment(\.browserPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @State private var loadError: String?

    private var customHome: CustomHomeSettings {
        settings.customHome
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            CustomHomeWebViewRepresentable(
                mode: customHome.mode,
                customURL: customHome.normalizedCustomURL,
                transparentBackground: customHome.transparentBackground,
                contentStamp: customHome.contentStamp,
                isPrivate: isPrivate,
                accentHex: cssHex(palette.accent),
                foregroundHex: cssHex(palette.primaryText),
                surfaceColor: UIColor(palette.surface),
                isDark: colorScheme == .dark,
                onNavigate: onNavigate,
                onOpenInNewTab: onOpenInNewTab,
                onSearch: onSearch,
                onChromeSwipe: onChromeSwipe,
                onOpenSettings: onOpenSettings,
                onLoadError: { message in loadError = message }
            )
            .ignoresSafeArea(edges: .bottom)

            if let loadError {
                VStack(spacing: 10) {
                    Text(loadError)
                        .font(.footnote)
                        .foregroundStyle(palette.primaryText)
                        .multilineTextAlignment(.center)
                    HStack(spacing: 10) {
                        Button("主页设置") { onOpenSettings() }
                            .buttonStyle(.borderedProminent)
                            .tint(palette.accent)
                        Button("恢复原生主页") { onSwitchToNative() }
                            .buttonStyle(.bordered)
                    }
                    .font(.footnote.weight(.semibold))
                }
                .padding(14)
                .frame(maxWidth: 360)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
        }
    }

    private func cssHex(_ color: Color) -> String {
        let uiColor = UIColor(color)
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        if uiColor.getRed(&r, green: &g, blue: &b, alpha: &a) {
            return String(
                format: "#%02x%02x%02x",
                Int(max(0, min(1, r)) * 255),
                Int(max(0, min(1, g)) * 255),
                Int(max(0, min(1, b)) * 255)
            )
        }
        return "#2563eb"
    }
}

private struct CustomHomeWebViewRepresentable: UIViewRepresentable {
    let mode: HomePageMode
    let customURL: URL?
    let transparentBackground: Bool
    let contentStamp: Double
    let isPrivate: Bool
    let accentHex: String
    let foregroundHex: String
    let surfaceColor: UIColor
    let isDark: Bool
    let onNavigate: (URL) -> Void
    let onOpenInNewTab: (URL) -> Void
    let onSearch: (String) -> Void
    let onChromeSwipe: ((CGFloat) -> Void)?
    let onOpenSettings: () -> Void
    let onLoadError: (String?) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> CustomHomeWebContainer {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = isPrivate ? .nonPersistent() : .default()
        if isPrivate {
            configuration.websiteDataStore.proxyConfigurations = AppProxyRuntime.shared.webConfigurations
        }
        configuration.setURLSchemeHandler(CustomHomeSchemeHandler(), forURLScheme: CustomHomeStore.scheme)

        let controller = WKUserContentController()
        controller.add(WeakCustomHomeBridge(target: context.coordinator), name: Coordinator.bridgeName)
        controller.addUserScript(
            WKUserScript(
                source: Self.bridgeScript(accentHex: accentHex, foregroundHex: foregroundHex, isDark: isDark),
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true
            )
        )
        configuration.userContentController = controller

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.scrollView.delegate = context.coordinator
        webView.scrollView.contentInsetAdjustmentBehavior = .automatic
        webView.scrollView.keyboardDismissMode = .interactive
        webView.allowsBackForwardNavigationGestures = false
        applyAppearance(to: webView)

        context.coordinator.loadIfNeeded(in: webView, force: true)
        return CustomHomeWebContainer(webView: webView)
    }

    func updateUIView(_ container: CustomHomeWebContainer, context: Context) {
        let webView = container.webView
        let previous = context.coordinator.parent
        context.coordinator.parent = self
        applyAppearance(to: webView)

        let needsReload = previous.mode != mode
            || previous.customURL != customURL
            || previous.contentStamp != contentStamp
        if needsReload {
            context.coordinator.loadIfNeeded(in: webView, force: true)
        } else if previous.accentHex != accentHex || previous.foregroundHex != foregroundHex || previous.isDark != isDark {
            let js = """
            (function(){
              var r = document.documentElement;
              if (!r) return;
              r.style.setProperty('--vela-accent', '\(accentHex)');
              r.style.setProperty('--vela-fg', '\(foregroundHex)');
              r.style.colorScheme = '\(isDark ? "dark" : "light")';
            })();
            """
            webView.evaluateJavaScript(js, completionHandler: nil)
        }
    }

    private func applyAppearance(to webView: WKWebView) {
        webView.isOpaque = !transparentBackground
        webView.backgroundColor = transparentBackground ? .clear : surfaceColor
        webView.scrollView.backgroundColor = transparentBackground ? .clear : surfaceColor
    }

    private static func bridgeScript(accentHex: String, foregroundHex: String, isDark: Bool) -> String {
        """
        (function() {
          try {
            var root = document.documentElement;
            if (root) {
              root.style.setProperty('--vela-accent', '\(accentHex)');
              root.style.setProperty('--vela-fg', '\(foregroundHex)');
              root.style.colorScheme = '\(isDark ? "dark" : "light")';
            }
          } catch (_) {}
          Object.defineProperty(window, 'velaHome', {
            value: Object.freeze({
              theme: '\(isDark ? "dark" : "light")',
              search: function(query) {
                if (typeof query !== 'string') return;
                window.webkit.messageHandlers.velaHome.postMessage({ action: 'search', query: query });
              },
              open: function(url, newTab) {
                if (typeof url !== 'string') return;
                window.webkit.messageHandlers.velaHome.postMessage({ action: 'open', url: url, newTab: Boolean(newTab) });
              },
              openSettings: function() {
                window.webkit.messageHandlers.velaHome.postMessage({ action: 'settings' });
              }
            }),
            writable: false,
            configurable: false
          });
        })();
        """
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, UIScrollViewDelegate {
        static let bridgeName = "velaHome"
        var parent: CustomHomeWebViewRepresentable
        private var lastDragOffsetY: CGFloat = 0

        init(parent: CustomHomeWebViewRepresentable) {
            self.parent = parent
        }

        func loadIfNeeded(in webView: WKWebView, force: Bool) {
            guard force else { return }
            parent.onLoadError(nil)
            switch parent.mode {
            case .native:
                break
            case .customHTML:
                var request = URLRequest(url: CustomHomeStore.entryURL)
                request.cachePolicy = .reloadIgnoringLocalCacheData
                webView.load(request)
            case .customURL:
                if let url = parent.customURL {
                    webView.load(URLRequest(url: url))
                } else {
                    parent.onLoadError("自定义主页网址无效，请在主页设置中修改。")
                }
            }
        }

        // MARK: WKScriptMessageHandler

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == Self.bridgeName,
                  let payload = message.body as? [String: Any],
                  let action = payload["action"] as? String else {
                return
            }
            switch action {
            case "search":
                let query = (payload["query"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !query.isEmpty else { return }
                DispatchQueue.main.async { self.parent.onSearch(query) }
            case "open":
                guard let raw = payload["url"] as? String,
                      let url = BrowserUrlResolver.storedUrl(raw) else { return }
                let newTab = payload["newTab"] as? Bool ?? false
                DispatchQueue.main.async {
                    if newTab {
                        self.parent.onOpenInNewTab(url)
                    } else {
                        self.parent.onNavigate(url)
                    }
                }
            case "settings":
                DispatchQueue.main.async { self.parent.onOpenSettings() }
            default:
                break
            }
        }

        // MARK: WKNavigationDelegate

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.cancel)
                return
            }
            let scheme = url.scheme?.lowercased() ?? ""

            if parent.mode == .customHTML {
                if scheme == CustomHomeStore.scheme || scheme == "about" {
                    decisionHandler(.allow)
                    return
                }
                if scheme == "http" || scheme == "https" {
                    if navigationAction.targetFrame == nil {
                        DispatchQueue.main.async { self.parent.onOpenInNewTab(url) }
                    } else {
                        DispatchQueue.main.async { self.parent.onNavigate(url) }
                    }
                    decisionHandler(.cancel)
                    return
                }
                decisionHandler(.cancel)
                return
            }

            if parent.mode == .customURL {
                if navigationAction.targetFrame == nil, scheme == "http" || scheme == "https" {
                    DispatchQueue.main.async { self.parent.onOpenInNewTab(url) }
                    decisionHandler(.cancel)
                    return
                }
                if navigationAction.navigationType == .linkActivated,
                   scheme == "http" || scheme == "https",
                   url.host?.lowercased() != parent.customURL?.host?.lowercased() {
                    DispatchQueue.main.async { self.parent.onNavigate(url) }
                    decisionHandler(.cancel)
                    return
                }
                decisionHandler(scheme == "http" || scheme == "https" || scheme == "about" ? .allow : .cancel)
                return
            }

            decisionHandler(.cancel)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            reportLoadError(error)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            reportLoadError(error)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            DispatchQueue.main.async { self.parent.onLoadError(nil) }
        }

        private func reportLoadError(_ error: Error) {
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled { return }
            if nsError.domain == "WebKitErrorDomain" && nsError.code == 102 { return }
            DispatchQueue.main.async {
                self.parent.onLoadError("自定义主页加载失败：\(error.localizedDescription)")
            }
        }

        // MARK: WKUIDelegate

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if let url = navigationAction.request.url,
               let scheme = url.scheme?.lowercased(),
               scheme == "http" || scheme == "https" {
                DispatchQueue.main.async { self.parent.onOpenInNewTab(url) }
            }
            return nil
        }

        // MARK: UIScrollViewDelegate

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            lastDragOffsetY = scrollView.contentOffset.y
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            let delta = lastDragOffsetY - scrollView.contentOffset.y
            if abs(delta) >= 48 {
                DispatchQueue.main.async { self.parent.onChromeSwipe?(delta) }
            }
        }
    }
}

/// Prevents `WKUserContentController` from retaining the coordinator.
private final class WeakCustomHomeBridge: NSObject, WKScriptMessageHandler {
    weak var target: (any WKScriptMessageHandler)?

    init(target: any WKScriptMessageHandler) {
        self.target = target
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

/// Hosts the custom homepage `WKWebView` so docked keyboards add bottom scroll
/// insets without shrinking or reflowing the page viewport.
private final class CustomHomeWebContainer: UIView {
    let webView: WKWebView
    private nonisolated(unsafe) var keyboardChangeObserver: NSObjectProtocol?
    private nonisolated(unsafe) var keyboardHideObserver: NSObjectProtocol?
    private var lastKeyboardFrameOnScreen: CGRect?

    init(webView: WKWebView) {
        self.webView = webView
        super.init(frame: .zero)
        backgroundColor = .clear

        addSubview(webView)
        webView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: topAnchor),
            webView.leadingAnchor.constraint(equalTo: leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        keyboardChangeObserver = NotificationCenter.default.addObserver(
            forName: UIResponder.keyboardWillChangeFrameNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                let value = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue
                self?.lastKeyboardFrameOnScreen = value?.cgRectValue
                self?.applyKeyboardBottomInset()
            }
        }
        keyboardHideObserver = NotificationCenter.default.addObserver(
            forName: UIResponder.keyboardWillHideNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.lastKeyboardFrameOnScreen = nil
                self?.applyKeyboardBottomInset()
            }
        }
    }

    required init?(coder: NSCoder) {
        return nil
    }

    deinit {
        if let keyboardChangeObserver {
            NotificationCenter.default.removeObserver(keyboardChangeObserver)
        }
        if let keyboardHideObserver {
            NotificationCenter.default.removeObserver(keyboardHideObserver)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        applyKeyboardBottomInset()
    }

    private func applyKeyboardBottomInset() {
        let inset: CGFloat
        if let window,
           !KeyboardGeometry.hasPresentedModal(in: window),
           let keyboardFrameOnScreen = lastKeyboardFrameOnScreen {
            let windowOnScreen = window.convert(window.bounds, to: window.screen.coordinateSpace)
            let viewOnScreen = convert(bounds, to: window.screen.coordinateSpace)
            inset = KeyboardGeometry.scrollBottomInset(
                keyboardFrameOnScreen: keyboardFrameOnScreen,
                windowFrameOnScreen: windowOnScreen,
                viewFrameOnScreen: viewOnScreen,
                viewSafeAreaBottom: safeAreaInsets.bottom
            )
        } else {
            inset = 0
        }

        let scrollView = webView.scrollView
        guard abs(scrollView.contentInset.bottom - inset) > 0.5
                || abs(scrollView.verticalScrollIndicatorInsets.bottom - inset) > 0.5 else {
            return
        }
        scrollView.contentInset.bottom = inset
        scrollView.verticalScrollIndicatorInsets.bottom = inset
    }
}
