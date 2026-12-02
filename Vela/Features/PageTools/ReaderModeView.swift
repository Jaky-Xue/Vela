//
//  ReaderModeView.swift
//  Vela
//
//  阅读模式: the article of the page on screen, rebuilt as a quiet document.
//
//  The article is extracted from the live tab (`ReaderModeScript`) and shown
//  in a separate web view that runs no page JavaScript and keeps nothing on
//  disk. A link tapped in the reader leaves the reader and opens in the tab,
//  because the reader is a way of looking at one page, not a second browser.
//

import SwiftUI
import UIKit
import WebKit

struct ReaderModeView: View {
    let sourceWebView: WKWebView
    let pageURL: URL?
    let onOpenURL: (URL) -> Void

    @Environment(\.dismiss) private var dismiss

    @AppStorage("org.vela.reader.font-size") private var fontSize: Double = 18
    @AppStorage("org.vela.reader.theme") private var themeRaw: String = ReaderStyle.Theme.auto.rawValue
    @AppStorage("org.vela.reader.serif") private var serif = false

    @State private var article: ReaderArticle?
    @State private var failure: String?

    private var style: ReaderStyle {
        ReaderStyle(
            fontSize: fontSize,
            theme: ReaderStyle.Theme(rawValue: themeRaw) ?? .auto,
            serif: serif
        )
    }

    private var backgroundColor: Color {
        switch style.theme {
        case .auto: return Color(uiColor: .systemBackground)
        case .light: return .white
        case .sepia: return Color(red: 0.965, green: 0.937, blue: 0.878)
        case .dark: return Color(red: 0.11, green: 0.11, blue: 0.118)
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                backgroundColor.ignoresSafeArea()
                if let article {
                    ReaderWebView(
                        html: ReaderDocument.html(for: article, style: style),
                        baseURL: pageURL,
                        style: style,
                        onOpenLink: onOpenURL
                    )
                    .ignoresSafeArea(edges: .bottom)
                } else if let failure {
                    ContentUnavailableView(
                        "无法进入阅读模式",
                        systemImage: "doc.text.magnifyingglass",
                        description: Text(failure)
                    )
                } else {
                    ProgressView("正在提取正文…")
                }
            }
            .navigationTitle("阅读模式")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if let pageURL {
                        ShareLink(item: pageURL) {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .accessibilityLabel("分享")
                    }
                    appearanceMenu
                }
            }
        }
        .preferredColorScheme(style.theme == .dark ? .dark : (style.theme == .auto ? nil : .light))
        .task { await extract() }
    }

    private var appearanceMenu: some View {
        Menu {
            Section("字号") {
                Button {
                    fontSize = max(ReaderStyle.fontSizeRange.lowerBound, fontSize - 1)
                } label: {
                    Label("缩小", systemImage: "textformat.size.smaller")
                }
                .disabled(fontSize <= ReaderStyle.fontSizeRange.lowerBound)
                Button {
                    fontSize = min(ReaderStyle.fontSizeRange.upperBound, fontSize + 1)
                } label: {
                    Label("放大", systemImage: "textformat.size.larger")
                }
                .disabled(fontSize >= ReaderStyle.fontSizeRange.upperBound)
            }
            Section("底色") {
                Picker("底色", selection: $themeRaw) {
                    ForEach(ReaderStyle.Theme.allCases) { theme in
                        Text(theme.title).tag(theme.rawValue)
                    }
                }
            }
            Section {
                Toggle("衬线字体", isOn: $serif)
            }
        } label: {
            Image(systemName: "textformat.size")
        }
        .accessibilityLabel("阅读外观")
    }

    @MainActor
    private func extract() async {
        guard article == nil else { return }
        let raw: Any? = await withCheckedContinuation { continuation in
            sourceWebView.evaluateJavaScript(
                ReaderModeScript.extraction,
                in: nil,
                in: .defaultClient
            ) { result in
                switch result {
                case let .success(value): continuation.resume(returning: value)
                case .failure: continuation.resume(returning: nil)
                }
            }
        }
        guard let json = raw as? String,
              let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(ReaderArticle.self, from: data) else {
            failure = "这个网页没有返回可读取的内容。"
            return
        }
        guard decoded.isReadable else {
            failure = "没有在这个网页上找到成段的正文。阅读模式适合文章、新闻和博客页面。"
            return
        }
        article = decoded
    }
}

/// The reader's own web view: no page scripts, nothing kept on disk.
struct ReaderWebView: UIViewRepresentable {
    let html: String
    let baseURL: URL?
    let style: ReaderStyle
    let onOpenLink: (URL) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onOpenLink: onOpenLink)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.dataDetectorTypes = []
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.allowsLinkPreview = false
        webView.loadHTMLString(html, baseURL: baseURL)
        context.coordinator.loadedHTML = html
        context.coordinator.appliedStyle = style
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.onOpenLink = onOpenLink
        let coordinator = context.coordinator
        if coordinator.appliedStyle != style {
            // A style change keeps the reading position: only the variables
            // sheet is swapped.
            coordinator.appliedStyle = style
            coordinator.loadedHTML = html
            webView.evaluateJavaScript(ReaderDocument.styleScript(for: style), completionHandler: nil)
        } else if coordinator.loadedHTML != html {
            coordinator.loadedHTML = html
            webView.loadHTMLString(html, baseURL: baseURL)
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var onOpenLink: (URL) -> Void
        var loadedHTML = ""
        var appliedStyle: ReaderStyle?

        init(onOpenLink: @escaping (URL) -> Void) {
            self.onOpenLink = onOpenLink
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            switch navigationAction.navigationType {
            case .linkActivated:
                decisionHandler(.cancel)
                if let url = navigationAction.request.url,
                   let scheme = url.scheme?.lowercased(),
                   scheme == "http" || scheme == "https" {
                    onOpenLink(url)
                }
            case .other where navigationAction.targetFrame?.isMainFrame == true:
                // The reader document itself (`loadHTMLString`).
                decisionHandler(.allow)
            default:
                decisionHandler(.cancel)
            }
        }
    }
}
