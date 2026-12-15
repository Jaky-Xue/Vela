//
//  PageToolsView.swift
//  Vela
//
//  网页工具: the things one does *to* a page rather than *in* it — read it
//  without its chrome, print it, keep it as a PDF or a picture, look at its
//  source, and check how it was delivered.
//
//  Every tool works on the live web view of the tab the sheet was opened for.
//  Nothing is written anywhere the user did not ask for: exports go to a
//  scratch folder that is emptied before the next export, and from there only
//  into the system share sheet.
//

//  Export actions take priority while feedback leaves the action list in place.

import SwiftUI
import UIKit
import WebKit

struct PageToolsView: View {
    let webView: WKWebView
    let pageTitle: String
    let pageURL: URL?
    let isPrivate: Bool
    let onOpenURL: (URL) -> Void

    @Environment(AppEnvironment.self) private var env: AppEnvironment?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.browserPalette) private var palette

    @State private var shareItem: PageToolShareItem?
    @State private var busyLabel: String?
    @State private var notice: String?
    @State private var toast: String?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showsReader = false

    private var displayTitle: String {
        let trimmed = pageTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return pageURL?.host ?? "网页"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: BrowserSpacing.row),
                                              count: dynamicTypeSize.isAccessibilitySize ? 1 : 2),
                              spacing: BrowserSpacing.row) {
                        toolCard("阅读模式", symbol: "doc.plaintext", topHex: 0x6366F1, bottomHex: 0x4338CA) { showsReader = true }
                        toolCard("整页导出为 PDF", symbol: "doc.richtext", topHex: 0xE11D48, bottomHex: 0xBE123C, action: exportPDF)
                        toolCard("打印", symbol: "printer", topHex: 0x0D9488, bottomHex: 0x0F766E, action: printPage)
                        toolCard("截取可见区域", symbol: "camera.viewfinder", topHex: 0x7C3AED, bottomHex: 0x5B21B6, action: captureScreenshot)
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }

                Section {
                    toolButton("复制链接", symbol: "link", topHex: 0x2563EB, bottomHex: 0x1D4ED8) {
                        copyLink()
                    }
                } header: {
                    Text("保存与分享")
                }

                Section {
                    if let proxy = env?.proxy,
                       let host = pageURL?.host,
                       let decision = proxy.routeDecision(forHost: host),
                       let activeProxy = proxy.activeProfile,
                       !ProxyRuleMatcher.isAlwaysDirectHost(host, proxyHost: activeProxy.cleanedHost) {
                        Button {
                            BrowserHaptics.selection()
                            let next = proxy.toggleHostRule(host)
                            if next == .direct {
                                toast = "已将 \(host) 设为直连，正在刷新…"
                            } else {
                                toast = "已将 \(host) 设为经由代理，正在刷新…"
                            }
                            webView.reload()
                        } label: {
                            toolLabel(
                                decision == .proxy ? "将此网站设为直连" : "将此网站设为经由代理",
                                symbol: decision == .proxy ? "network.slash" : "network",
                                topHex: decision == .proxy ? 0x64748B : 0x4F46E5,
                                bottomHex: decision == .proxy ? 0x475569 : 0x3730A3,
                                detail: decision == .proxy ? String(localized: "当前走代理", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "当前直连", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    NavigationLink {
                        PageSecurityView(webView: webView, pageURL: pageURL)
                    } label: {
                        toolLabel("连接与证书", symbol: "lock.shield", topHex: 0x059669, bottomHex: 0x047857, detail: securitySummary)
                    }
                    NavigationLink {
                        PageSourceView(webView: webView, pageTitle: displayTitle)
                    } label: {
                        toolLabel(
                            "查看源代码",
                            symbol: "chevron.left.forwardslash.chevron.right",
                            topHex: 0xEA580C,
                            bottomHex: 0xC2410C
                        )
                    }
                } header: {
                    Text("网站")
                }
            }
            .settingsList()
            .navigationTitle(displayTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .disabled(busyLabel != nil)
            .overlay(alignment: .bottom) {
                if let busyLabel {
                    ProgressView(busyLabel)
                        .padding(BrowserSpacing.regular)
                        .browserFloatingChrome(radius: BrowserRadius.floating, interactive: false)
                        .padding(BrowserSpacing.regular)
                }
            }
            .browserToast($toast)
        }
        .sheet(item: $shareItem) { item in
            ShareSheet(items: item.items)
                .presentationDetents([.medium, .large])
        }
        .fullScreenCover(isPresented: $showsReader) {
            ReaderModeView(
                sourceWebView: webView,
                pageURL: pageURL,
                onOpenURL: { url in
                    showsReader = false
                    onOpenURL(url)
                }
            )
        }
        .alert(
            "网页工具",
            isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } }),
            presenting: notice
        ) { _ in
            Button("好") { notice = nil }
        } message: { message in
            Text(message)
        }
    }

    // MARK: - Rows

    private func toolCard(
        _ title: String,
        symbol: String,
        topHex: UInt32,
        bottomHex: UInt32,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: BrowserSpacing.compact) {
                VibrantIconBadge(
                    symbolName: symbol,
                    topHex: topHex,
                    bottomHex: bottomHex,
                    size: 38,
                    symbolSize: 18,
                    cornerRadius: 11
                )
                Text(title)
                    .font(BrowserTypography.callout.weight(.semibold))
                    .foregroundStyle(palette.primaryText)
            }
            .frame(maxWidth: .infinity, minHeight: BrowserControlSize.touchTarget, alignment: .leading)
            .padding(BrowserSpacing.row)
            .browserCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(JellyPressButtonStyle())
        .hoverEffect(.highlight)
    }

    private func toolButton(
        _ title: String,
        symbol: String,
        topHex: UInt32,
        bottomHex: UInt32,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            toolLabel(title, symbol: symbol, topHex: topHex, bottomHex: bottomHex)
        }
        .buttonStyle(.plain)
    }

    private func toolLabel(
        _ title: String,
        symbol: String,
        topHex: UInt32,
        bottomHex: UInt32,
        detail: String = ""
    ) -> some View {
        HStack(spacing: 12) {
            VibrantIconBadge(
                symbolName: symbol,
                topHex: topHex,
                bottomHex: bottomHex,
                size: 32,
                symbolSize: 15,
                cornerRadius: 9
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundStyle(palette.primaryText)
                if !detail.isEmpty {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    private var securitySummary: String {
        guard let scheme = webView.url?.scheme?.lowercased() else { return "" }
        switch scheme {
        case "https":
            return webView.hasOnlySecureContent ? "连接已加密" : "已加密，但部分内容未加密"
        case "http":
            return "连接未加密"
        default:
            return "本地内容"
        }
    }

    // MARK: - Actions

    private func printPage() {
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.outputType = .general
        info.jobName = displayTitle
        controller.printInfo = info
        controller.printFormatter = webView.viewPrintFormatter()
        let completion: UIPrintInteractionController.CompletionHandler = { _, _, error in
            guard let error else { return }
            let message = "无法打印：\(error.localizedDescription)"
            Task { @MainActor in notice = message }
        }
        if UIDevice.current.userInterfaceIdiom == .pad,
           let window = PageToolFiles.keyWindow() {
            let anchor = CGRect(x: window.bounds.midX, y: window.bounds.midY, width: 1, height: 1)
            controller.present(from: anchor, in: window, animated: true, completionHandler: completion)
        } else {
            controller.present(animated: true, completionHandler: completion)
        }
    }

    private func exportPDF() {
        guard busyLabel == nil else { return }
        busyLabel = "正在生成 PDF…"
        let webView = webView
        let name = displayTitle
        Task { @MainActor in
            defer { busyLabel = nil }
            let result: Result<Data, Error> = await withCheckedContinuation { continuation in
                webView.createPDF(configuration: WKPDFConfiguration()) { result in
                    continuation.resume(returning: result)
                }
            }
            switch result {
            case let .success(data):
                do {
                    let file = try PageToolFiles.write(data, name: name, extension: "pdf")
                    shareItem = PageToolShareItem(items: [file])
                } catch {
                    notice = "无法保存 PDF：\(error.localizedDescription)"
                }
            case let .failure(error):
                notice = "无法生成 PDF：\(error.localizedDescription)"
            }
        }
    }

    private func captureScreenshot() {
        guard busyLabel == nil else { return }
        busyLabel = "正在截图…"
        let webView = webView
        let name = displayTitle
        Task { @MainActor in
            defer { busyLabel = nil }
            let image: UIImage? = await withCheckedContinuation { continuation in
                webView.takeSnapshot(with: nil) { image, _ in
                    continuation.resume(returning: image)
                }
            }
            guard let image, let data = image.pngData() else {
                notice = "无法截图：网页没有可截取的内容。"
                return
            }
            do {
                let file = try PageToolFiles.write(data, name: name, extension: "png")
                shareItem = PageToolShareItem(items: [file])
            } catch {
                notice = "无法保存截图：\(error.localizedDescription)"
            }
        }
    }

    private func copyLink() {
        guard let pageURL else { return }
        UIPasteboard.general.url = pageURL
        toast = "链接已复制"
    }
}

/// What the share sheet is handed.
struct PageToolShareItem: Identifiable {
    let id = UUID()
    let items: [Any]
}

/// The scratch folder exports pass through on their way to the share sheet.
enum PageToolFiles {
    static var directory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("VelaPageTools", isDirectory: true)
    }

    /// Writes one export, after removing the previous one: a page exported
    /// from a private tab should not wait on disk for the next launch.
    static func write(_ data: Data, name: String, extension ext: String) throws -> URL {
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: directory)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(safeFileName(name)).appendingPathExtension(ext)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    static func clear() {
        try? FileManager.default.removeItem(at: directory)
    }

    static func safeFileName(_ raw: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:?%*|\"<>\n\r\t")
        let cleaned = raw.components(separatedBy: forbidden).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".-")))
        let limited = String(cleaned.prefix(80))
        return limited.isEmpty ? "网页" : limited
    }

    static func keyWindow() -> UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow }
    }
}
