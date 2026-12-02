//
//  PageInspectionViews.swift
//  Vela
//
//  查看源代码 and 连接与证书: two read-only looks at how a page arrived.
//
//  The source is the document as it stands now (`outerHTML`), not the bytes
//  the server sent — WebKit does not keep those, and for a page that builds
//  itself with script the live document is the more useful answer anyway.
//  The screen says so rather than calling it the response.
//

import SwiftUI
import UIKit
import WebKit
import Security

// MARK: - Source

struct PageSourceView: View {
    let webView: WKWebView
    let pageTitle: String

    @Environment(\.browserPalette) private var palette
    @State private var source: String?
    @State private var failure: String?
    @State private var shareItem: PageToolShareItem?
    @State private var copied = false

    /// Beyond this the text view is given a prefix: a multi-megabyte single
    /// string makes UITextView's layout stall, and nobody reads that far.
    private static let displayLimit = 1_500_000

    var body: some View {
        Group {
            if let source {
                SourceTextView(text: displayed(source))
                    .ignoresSafeArea(edges: .bottom)
            } else if let failure {
                ContentUnavailableView("无法读取源代码", systemImage: "exclamationmark.triangle", description: Text(failure))
            } else {
                ProgressView()
            }
        }
        .navigationTitle("源代码")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .top, spacing: 0) {
            if let source {
                Text(summary(for: source))
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                    .background(.bar)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    guard let source else { return }
                    UIPasteboard.general.string = source
                    copied = true
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                }
                .accessibilityLabel("复制全部")
                .disabled(source == nil)

                Button {
                    guard let source,
                          let file = try? PageToolFiles.write(Data(source.utf8), name: pageTitle, extension: "html") else { return }
                    shareItem = PageToolShareItem(items: [file])
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("分享为文件")
                .disabled(source == nil)
            }
        }
        .sheet(item: $shareItem) { item in
            ShareSheet(items: item.items)
                .presentationDetents([.medium, .large])
        }
        .task { await load() }
    }

    private func displayed(_ text: String) -> String {
        guard text.utf16.count > Self.displayLimit else { return text }
        let prefix = String(text.prefix(Self.displayLimit))
        return prefix + "\n\n<!-- 以下内容过长未显示，可用「复制全部」或「分享为文件」取得完整源代码 -->"
    }

    private func summary(for text: String) -> String {
        let lines = text.reduce(into: 1) { count, character in
            if character == "\n" { count += 1 }
        }
        let size = ByteCountFormatter.string(fromByteCount: Int64(text.utf8.count), countStyle: .file)
        return "当前文档 · \(lines) 行 · \(size)"
    }

    @MainActor
    private func load() async {
        guard source == nil else { return }
        let script = "(document.doctype ? new XMLSerializer().serializeToString(document.doctype) + '\\n' : '') + document.documentElement.outerHTML"
        let value: Any? = await withCheckedContinuation { continuation in
            webView.evaluateJavaScript(script, in: nil, in: .defaultClient) { result in
                switch result {
                case let .success(value): continuation.resume(returning: value)
                case .failure: continuation.resume(returning: nil)
                }
            }
        }
        if let text = value as? String {
            source = text
        } else {
            failure = "这个网页没有可读取的文档。"
        }
    }
}

/// A read-only, selectable monospaced text view.
private struct SourceTextView: UIViewRepresentable {
    let text: String

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.alwaysBounceVertical = true
        view.font = UIFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        view.textColor = .label
        view.backgroundColor = .systemBackground
        view.textContainerInset = UIEdgeInsets(top: 12, left: 10, bottom: 40, right: 10)
        view.autocorrectionType = .no
        view.smartQuotesType = .no
        view.dataDetectorTypes = []
        view.text = text
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        if view.text != text { view.text = text }
    }
}

// MARK: - Connection and certificate

struct PageSecurityView: View {
    let webView: WKWebView
    let pageURL: URL?

    @Environment(\.browserPalette) private var palette
    @State private var certificates: [String] = []

    private var url: URL? { webView.url ?? pageURL }
    private var isEncrypted: Bool { url?.scheme?.lowercased() == "https" }

    var body: some View {
        List {
            Section {
                HStack(spacing: 12) {
                    Image(systemName: statusSymbol)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(statusColor)
                        .frame(width: 34)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(statusTitle)
                            .font(.headline)
                            .foregroundStyle(palette.primaryText)
                        Text(statusDetail)
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 4)
                if let host = url?.host {
                    LabeledContent("网站", value: host)
                }
                if let scheme = url?.scheme {
                    LabeledContent("协议", value: scheme.uppercased())
                }
            }

            if isEncrypted {
                Section {
                    if certificates.isEmpty {
                        Text("WebKit 没有提供这个页面的证书信息。")
                            .foregroundStyle(palette.secondaryText)
                    } else {
                        LabeledContent("颁发给", value: certificates[0])
                        if certificates.count > 1 {
                            LabeledContent("颁发者", value: certificates[1])
                        }
                        if certificates.count > 2, let root = certificates.last {
                            LabeledContent("根证书", value: root)
                        }
                    }
                } header: {
                    Text("证书")
                } footer: {
                    Text("证书已由系统校验通过；Vela 不会放行系统拒绝的证书。")
                }

                if certificates.count > 1 {
                    Section("证书链") {
                        ForEach(Array(certificates.enumerated()), id: \.offset) { index, name in
                            HStack(spacing: 10) {
                                Text("\(index + 1)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(palette.secondaryText)
                                    .frame(width: 18)
                                Text(name)
                                    .foregroundStyle(palette.primaryText)
                            }
                        }
                    }
                }
            }
        }
        .settingsList()
        .navigationTitle("连接与证书")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: readCertificates)
    }

    private var statusSymbol: String {
        guard isEncrypted else { return "lock.open.fill" }
        return webView.hasOnlySecureContent ? "lock.fill" : "lock.trianglebadge.exclamationmark.fill"
    }

    private var statusColor: Color {
        guard isEncrypted else { return .orange }
        return webView.hasOnlySecureContent ? .green : .orange
    }

    private var statusTitle: String {
        guard let scheme = url?.scheme?.lowercased() else { return "没有网页" }
        switch scheme {
        case "https":
            return webView.hasOnlySecureContent ? "连接已加密" : "连接已加密，部分内容未加密"
        case "http":
            return "连接未加密"
        default:
            return "本地内容"
        }
    }

    private var statusDetail: String {
        guard let scheme = url?.scheme?.lowercased() else { return "" }
        switch scheme {
        case "https":
            return webView.hasOnlySecureContent
                ? "你和这个网站之间传输的内容（包括密码）不会被他人读取或篡改。"
                : "页面本身经过加密传输，但其中有图片、脚本等资源通过未加密的连接加载，可能被他人看到或替换。"
        case "http":
            return "不要在这个网页上输入密码或付款信息：同一网络上的其他人可以看到或篡改传输的内容。"
        default:
            return "这个页面不是通过网络传输的。"
        }
    }

    private func readCertificates() {
        guard let trust = webView.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate] else {
            certificates = []
            return
        }
        certificates = chain.map { certificate in
            (SecCertificateCopySubjectSummary(certificate) as String?) ?? "未知"
        }
    }
}
