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

//  The appearance panel edits the live article with the same saved controls.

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
    @State private var showsAppearance = false
    @Environment(\.browserPalette) private var palette

    private var style: ReaderStyle {
        ReaderStyle(
            fontSize: fontSize,
            theme: ReaderStyle.Theme(rawValue: themeRaw) ?? .auto,
            serif: serif
        )
    }

    private var backgroundColor: Color {
        BrowserReaderStyle.background(for: style.theme)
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
                    LoadingState(label: String(localized: "正在提取正文…", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale))
                        .padding(BrowserSpacing.loose)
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
        Button("阅读外观", systemImage: "textformat.size") { showsAppearance.toggle() }
            .labelStyle(.iconOnly)
            .popover(isPresented: $showsAppearance, arrowEdge: .top) {
                ScrollView {
                    VStack(alignment: .leading, spacing: BrowserSpacing.group) {
                        Text("阅读外观")
                            .font(BrowserTypography.headline)
                            .accessibilityAddTraits(.isHeader)
                        fontControls
                        VStack(alignment: .leading, spacing: BrowserSpacing.inline) {
                            Text("底色").font(BrowserTypography.footnote.weight(.semibold))
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: BrowserControlSize.touchTarget))],
                                      spacing: BrowserSpacing.inline) {
                                ForEach(ReaderStyle.Theme.allCases) { theme in
                                    themeButton(theme)
                                }
                            }
                        }
                        Toggle("衬线字体", isOn: $serif)
                    }
                    .padding(BrowserSpacing.loose)
                    .frame(maxWidth: BrowserMetrics.dialogMaxWidth)
                    .frame(maxWidth: .infinity)
                }
                .frame(idealWidth: BrowserMetrics.dialogMaxWidth)
                .browserAmbientSheet()
                .presentationCompactAdaptation(.sheet)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
    }

    private var fontControls: some View {
        VStack(alignment: .leading, spacing: BrowserSpacing.inline) {
            Text("字号").font(BrowserTypography.footnote.weight(.semibold))
            HStack(spacing: BrowserSpacing.inline) {
                fontSizeButton(delta: -1, symbol: "textformat.size.smaller", label: String(localized: "缩小字号", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale))
                Slider(value: $fontSize, in: ReaderStyle.fontSizeRange, step: 1) { Text("字号") }
                    .tint(palette.accent)
                    .accessibilityValue("\(Int(fontSize))")
                fontSizeButton(delta: 1, symbol: "textformat.size.larger", label: String(localized: "放大字号", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale))
            }
        }
    }

    private func fontSizeButton(delta: Double, symbol: String, label: String) -> some View {
        let target = fontSize + delta
        return Button {
            fontSize = target
        } label: {
            Image(systemName: symbol)
                .frame(width: BrowserControlSize.touchTarget, height: BrowserControlSize.touchTarget)
                .background(palette.controlFill, in: Circle())
        }
        .buttonStyle(JellyPressButtonStyle())
        .accessibilityLabel(label)
        .disabled(!ReaderStyle.fontSizeRange.contains(target))
    }

    private func themeButton(_ theme: ReaderStyle.Theme) -> some View {
        let selected = theme == style.theme
        return Button {
            themeRaw = theme.rawValue
        } label: {
            VStack(spacing: BrowserSpacing.tight) {
                Circle()
                    .fill(BrowserReaderStyle.background(for: theme))
                    .overlay {
                        Circle().strokeBorder(selected ? palette.accent : palette.cardStroke,
                            lineWidth: selected ? BrowserControlSize.selectedStroke : BrowserControlSize.stroke)
                    }
                    .overlay {
                        if selected {
                            Image(systemName: "checkmark")
                                .font(BrowserTypography.caption.weight(.semibold))
                                .foregroundStyle(palette.accent)
                        }
                    }
                    .frame(width: BrowserControlSize.iconTile, height: BrowserControlSize.iconTile)
                Text(theme.title)
                    .font(BrowserTypography.caption)
                    .foregroundStyle(palette.primaryText)
            }
            .frame(minWidth: BrowserControlSize.touchTarget, minHeight: BrowserControlSize.touchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(JellyPressButtonStyle())
        .accessibilityLabel(theme.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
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
