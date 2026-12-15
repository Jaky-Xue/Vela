//
//  UserScriptInstallPromptView.swift
//  Vela
//
//  The sheet a `*.user.js` link opens.
//
//  Download and parse first, then install the exact previewed text after confirmation.
//  The preview keeps source, grants and confirmation visually separate.

import Foundation
import SwiftUI

@MainActor
struct UserScriptInstallPromptView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette
    @Environment(\.dismiss) private var dismiss

    var request: UserScriptInstallRequest
    /// Called when the sheet closes for any reason, so the shell can clear the
    /// overlay value that presented it.
    var onFinish: () -> Void

    private enum Phase {
        case ready
        case installing
        case installed(String)
        case failed(String)

        var isInstalling: Bool {
            if case .installing = self { return true }
            return false
        }
    }

    @State private var phase: Phase = .ready
    @State private var previewText: String?
    @State private var candidate: UserScriptPackageCandidate?
    @State private var previewWarnings: [String] = []

    var body: some View {
        NavigationStack {
            content
                .task { await loadPreview() }
                .navigationTitle("安装用户脚本")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(phase.isInstalling ? String(localized: "关闭", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "取消", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)) { finish() }
                    }
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .ready:
            readyState
        case .installing:
            installingState
        case let .installed(name):
            installedState(name)
        case let .failed(message):
            failureState(message)
        }
    }

    // MARK: - States

    private var readyState: some View {
        VStack(spacing: BrowserSpacing.regular) {
            Spacer()

            AccentGlyphBadge(systemImage: "curlybraces")

            VStack(spacing: 6) {
                Text("从链接安装用户脚本")
                    .font(BrowserTypography.headline)
                    .foregroundStyle(palette.primaryText)
                Text("确认脚本的运行网站和权限后安装。脚本目前在独立运行域中仅运行于主页面；不支持访问网页全局变量、iframe 和 GM_download。")
                    .font(BrowserTypography.footnote)
                    .foregroundStyle(palette.secondaryText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            }

            VStack(spacing: 4) {
                Text(request.url.absoluteString)
                    .font(BrowserTypography.caption.monospaced())
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(3)
                    .multilineTextAlignment(.center)
                if !request.sourceHost.isEmpty {
                    Text("来自 \(request.sourceHost)")
                        .font(.caption2)
                        .foregroundStyle(palette.secondaryText)
                }
            }
            .padding(.horizontal, 20)

            if let candidate {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(candidate.name + " " + candidate.version).font(.headline)
                        Text(candidate.description).font(.body)
                        Text("运行网站：" + (candidate.matches + candidate.includes).joined(separator: "、"))
                        Text("权限：" + candidate.grants.map(\.rawValue).joined(separator: "、"))
                        Text("网络目标：" + candidate.connectRules.joined(separator: "、"))
                        ForEach(previewWarnings, id: \.self) { warning in Text(warning).foregroundStyle(.orange) }
                        Text("依赖：\(candidate.requireUrls.count)；资源：\(candidate.resourceDeclarations.count)")
                        let unsupported = candidate.grants.filter { !$0.isSupportedByVela }.map(\.rawValue)
                        if !unsupported.isEmpty { Text("不支持：" + unsupported.joined(separator: "、")).foregroundStyle(.orange) }
                    }.font(.footnote).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal)
                }
            } else {
                LoadingState(label: String(localized: "正在下载并解析预览…", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale))
            }
            Button {
                Task { await install() }
            } label: {
                Label("确认安装", systemImage: "arrow.down.circle.fill")
                    .font(BrowserTypography.callout.weight(.semibold))
                    .frame(maxWidth: BrowserMetrics.dialogMaxWidth, minHeight: BrowserControlSize.touchTarget)
            }
            .buttonStyle(.borderedProminent)
            .disabled(candidate == nil)

            Spacer()
        }
    }

    private var installingState: some View {
        VStack(spacing: BrowserSpacing.regular) {
            Spacer()
            ProgressView()
                .controlSize(.large)
            Text("正在从链接下载并解析脚本…")
                .font(.subheadline)
                .foregroundStyle(palette.secondaryText)
            Spacer()
        }
    }

    private func installedState(_ name: String) -> some View {
        VStack(spacing: BrowserSpacing.regular) {
            Spacer()
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 38))
                .foregroundStyle(.green)
            Text("已安装「\(name)」")
                .font(.headline)
                .foregroundStyle(palette.primaryText)
            Text("重新载入当前页面后，脚本会在匹配的网页上运行。")
                .font(.footnote)
                .foregroundStyle(palette.secondaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
            Button("好") { finish() }
                .buttonStyle(.borderedProminent)
            Spacer()
        }
    }

    private func failureState(_ message: String) -> some View {
        VStack(spacing: BrowserSpacing.regular) {
            Spacer()
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(.orange)
            Text("无法安装这个脚本")
                .font(.headline)
                .foregroundStyle(palette.primaryText)
            Text(message)
                .font(.footnote)
                .foregroundStyle(palette.secondaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
            HStack(spacing: BrowserSpacing.regular) {
                Button("重试") {
                    Task { await loadPreview() }
                }
                .buttonStyle(.bordered)
                Button("关闭") { finish() }
                    .buttonStyle(.borderedProminent)
            }
            Spacer()
        }
    }

    // MARK: - Install

    private func loadPreview() async {
        guard previewText == nil else { return }
        phase = .ready
        do {
            let preview = try await env.userScripts.previewFromURL(request.url)
            previewText = preview.text
            candidate = preview.candidate
            previewWarnings = UserScriptParser.parse(preview.text).warnings
        } catch { phase = .failed(error.localizedDescription) }
    }

    private func install() async {
        guard !phase.isInstalling else { return }
        phase = .installing
        guard let previewText else { phase = .failed("请先加载脚本预览"); return }
        let result = await env.userScripts.install(text: previewText, source: .url, sourceUrl: request.url.absoluteString)
        switch result {
        case let .success(outcome):
            phase = .installed(outcome.script.displayName)
        case let .failure(error):
            phase = .failed(error.localizedDescription)
        }
    }

    private func finish() {
        onFinish()
        dismiss()
    }
}
