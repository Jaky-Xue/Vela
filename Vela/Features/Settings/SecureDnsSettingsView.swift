//
//  SecureDnsSettingsView.swift
//  Vela
//
//  设置 ▸ 安全 DNS: configures application-level RFC 8484 DNS-over-HTTPS (DoH)
//  resolution, manages built-in and custom DoH servers, displays live resolver
//  metrics, and runs end-to-end DoH lookup diagnostics.
//

import SwiftUI
import UIKit

struct SecureDnsSettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette

    @State private var showingNewServer = false
    @State private var editingServer: SecureDnsProfile?
    @State private var probeResult: DoHProbeResult?
    @State private var isTesting = false
    @State private var cacheClearedNotice = false

    private static let orderedModes: [SecureDnsMode] = [.off, .automatic, .secure]

    private var dns: SecureDnsService { env.secureDns }
    private var settings: SecureDnsSettings { dns.secureDnsSettings }
    private var selectedProfile: SecureDnsProfile { dns.selectedProfile }

    var body: some View {
        List {
            // MARK: 模式选择
            Section {
                HStack(spacing: 10) {
                    ForEach(Self.orderedModes) { mode in
                        let colors = modeColors(for: mode)
                        SettingsChoiceCard(
                            title: mode.displayName,
                            symbol: mode.symbolName,
                            topHex: colors.top,
                            bottomHex: colors.bottom,
                            isSelected: settings.mode == mode
                        ) {
                            dns.setMode(mode)
                        }
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("模式")
            } footer: {
                Label(runtimeStatusText, systemImage: runtimeStatusSymbol)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(runtimeStatusColor)
                    .padding(.top, 2)
            }

            // MARK: 实时解析统计
            if settings.mode != .off {
                Section {
                    SettingsMetricStrip(items: [
                        SettingsMetricItem(
                            title: String(localized: "DoH 解析", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                            value: "\(dns.stats.queryCount)",
                            accent: palette.accent
                        ),
                        SettingsMetricItem(
                            title: String(localized: "缓存命中", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                            value: dns.stats.queryCount > 0 ? "\(dns.stats.cacheHitRatePercent)%" : "--"
                        ),
                        SettingsMetricItem(
                            title: String(localized: "最近延迟", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                            value: dns.stats.lastLatencyMs.map { "\($0) ms" } ?? "--"
                        )
                    ])
                    .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                } header: {
                    Text("解析状态")
                }
            }

            // MARK: DoH 服务器列表
            Section {
                ForEach(settings.allProfiles) { profile in
                    let isSelected = selectedProfile.id == profile.id
                    HStack(spacing: 12) {
                        Button {
                            BrowserHaptics.selection()
                            probeResult = nil
                            dns.selectProfile(id: profile.id)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 19, weight: .semibold))
                                    .foregroundStyle(isSelected ? palette.accent : Color(uiColor: .tertiaryLabel))

                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(profile.name)
                                            .font(.body.weight(isSelected ? .semibold : .regular))
                                            .foregroundStyle(palette.primaryText)
                                            .lineLimit(1)

                                        if !profile.isBuiltIn {
                                            SettingsStatusCapsule(
                                                text: "自定义",
                                                color: isSelected ? palette.accent : Color(uiColor: .secondaryLabel)
                                            )
                                        }
                                    }

                                    Text(profile.template)
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundStyle(Color(uiColor: .secondaryLabel))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }

                                Spacer(minLength: 4)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if !profile.isBuiltIn {
                            Button {
                                editingServer = profile
                            } label: {
                                Image(systemName: "slider.horizontal.3")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(palette.accent)
                                    .frame(width: 34, height: 34)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("编辑 \(profile.name)")
                        }
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        if !profile.isBuiltIn {
                            Button(role: .destructive) {
                                dns.deleteCustomProfile(id: profile.id)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }

                SettingsSolidButton(
                    title: String(localized: "添加自定义服务器", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "plus",
                    tone: .tinted,
                    compact: true
                ) {
                    showingNewServer = true
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
            } header: {
                Text("DoH 服务器")
            }

            // MARK: 连通性诊断与缓存
            Section {
                SettingsSolidButton(
                    title: isTesting ? String(localized: "正在测试…", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "测试连接", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "bolt.horizontal.circle",
                    tone: .accent,
                    isLoading: isTesting,
                    compact: true
                ) {
                    runProbe()
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))

                if let probeResult {
                    HStack(spacing: 8) {
                        Image(systemName: probeResult.isSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(probeResult.isSuccess ? Color(uiColor: .systemGreen) : Color(uiColor: .systemRed))
                        Text(probeResult.summaryText)
                            .font(.footnote)
                            .foregroundStyle(probeResult.isSuccess ? palette.primaryText : Color(uiColor: .systemRed))
                    }
                }

                if dns.stats.cachedHostCount > 0 || cacheClearedNotice {
                    Button {
                        clearDnsCache()
                    } label: {
                        HStack {
                            SettingsActionLabel(
                                title: cacheClearedNotice ? String(localized: "DNS 缓存已清空", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "清空 DNS 缓存", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                                systemImage: cacheClearedNotice ? "checkmark.circle" : "trash"
                            )
                            Spacer()
                            if dns.stats.cachedHostCount > 0 {
                                Text("\(dns.stats.cachedHostCount) 项")
                                    .font(.subheadline)
                                    .monospacedDigit()
                                    .foregroundStyle(Color(uiColor: .secondaryLabel))
                            }
                        }
                    }
                }
            } header: {
                Text("诊断与缓存")
            }
        }
        .navigationTitle("安全 DNS")
        .navigationBarTitleDisplayMode(.inline)
        .settingsList()
        .task {
            await dns.refreshStats()
        }
        .sheet(isPresented: $showingNewServer) {
            NavigationStack {
                CustomDoHServerEditorSheet(existing: nil)
            }
            .browserAmbientSheet()
            .presentationSizing(.page)
        }
        .sheet(item: $editingServer) { profile in
            NavigationStack {
                CustomDoHServerEditorSheet(existing: profile)
            }
            .browserAmbientSheet()
            .presentationSizing(.page)
        }
    }

    private var runtimeStatusText: String {
        if let error = dns.lastError {
            return "运行异常：\(error)"
        }
        switch settings.mode {
        case .off:
            return "已关闭 · 使用系统默认 DNS"
        case .automatic, .secure:
            if dns.isPausedForSystemVPN {
                return "已避让外部代理/VPN · 避免干扰分流与访问速度"
            }
            if dns.isPausedForAppProxy {
                return "已避让应用内代理 · 使用代理端远程 DNS"
            }
            if dns.isProxyRunning, let port = dns.listeningPort {
                return "应用级 DoH 运行中 · \(selectedProfile.name)（本地端口 \(port)）"
            }
            return "正在启动本地 DoH 解析通道…"
        }
    }

    private var runtimeStatusSymbol: String {
        if dns.lastError != nil { return "exclamationmark.triangle.fill" }
        if settings.mode == .off { return "shield.slash" }
        if dns.isPausedForSystemVPN || dns.isPausedForAppProxy { return "pause.circle.fill" }
        return dns.isProxyRunning ? "checkmark.shield.fill" : "clock.arrow.circlepath"
    }

    private var runtimeStatusColor: Color {
        if dns.lastError != nil { return Color(uiColor: .systemRed) }
        if settings.mode == .off { return Color(uiColor: .secondaryLabel) }
        if dns.isPausedForSystemVPN || dns.isPausedForAppProxy { return Color(uiColor: .systemOrange) }
        return dns.isProxyRunning ? Color(uiColor: .systemGreen) : palette.accent
    }

    private func modeColors(for mode: SecureDnsMode) -> (top: UInt32, bottom: UInt32) {
        switch mode {
        case .off: return (0x94A3B8, 0x64748B)
        case .automatic: return (0x0EA5E9, 0x0284C7)
        case .secure: return (0x10B981, 0x059669)
        }
    }

    private func runProbe() {
        isTesting = true
        probeResult = nil
        let target = selectedProfile
        Task { @MainActor in
            let result = await dns.testProfile(target)
            probeResult = result
            isTesting = false
            await dns.refreshStats()
        }
    }

    private func clearDnsCache() {
        BrowserHaptics.lightImpact()
        Task { @MainActor in
            await dns.clearCache()
            cacheClearedNotice = true
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            cacheClearedNotice = false
        }
    }
}

// MARK: - Custom DoH server editor

private struct CustomDoHServerEditorSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette
    @Environment(\.dismiss) private var dismiss

    let existing: SecureDnsProfile?

    @State private var name: String
    @State private var template: String
    @State private var errorMessage: String?
    @State private var testResult: DoHProbeResult?
    @State private var isTesting = false

    init(existing: SecureDnsProfile?) {
        self.existing = existing
        _name = State(initialValue: existing?.name ?? "")
        _template = State(initialValue: existing?.template ?? "https://")
    }

    var body: some View {
        List {
            Section {
                TextField("名称（如 NextDNS、AdGuard DNS）", text: $name)
                TextField("https://dns.example.com/dns-query", text: $template)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(.subheadline, design: .monospaced))
            } header: {
                Text("服务器")
            }

            Section {
                SettingsSolidButton(
                    title: isTesting ? String(localized: "正在测试解析…", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "测试 DoH 解析", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "bolt.horizontal.circle",
                    tone: .tinted,
                    isLoading: isTesting,
                    compact: true
                ) {
                    runTest()
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))

                if let testResult {
                    HStack(spacing: 8) {
                        Image(systemName: testResult.isSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(testResult.isSuccess ? Color(uiColor: .systemGreen) : Color(uiColor: .systemRed))
                        Text(testResult.summaryText)
                            .font(.footnote)
                            .foregroundStyle(testResult.isSuccess ? palette.primaryText : Color(uiColor: .systemRed))
                    }
                }

                if let errorMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(Color(uiColor: .systemRed))
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(Color(uiColor: .systemRed))
                    }
                }
            }

            if let existing {
                Section {
                    SettingsSolidButton(
                        title: String(localized: "删除此服务器", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                        symbol: "trash",
                        tone: .destructiveTinted,
                        compact: true
                    ) {
                        env.secureDns.deleteCustomProfile(id: existing.id)
                        dismiss()
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                }
            }
        }
        .navigationTitle(existing == nil ? String(localized: "添加 DoH 服务器", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "编辑 DoH 服务器", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale))
        .navigationBarTitleDisplayMode(.inline)
        .settingsList()
        .scrollDismissesKeyboard(.interactively)
        .browserKeyboardDismissToolbar()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") { save() }
            }
        }
    }

    private func runTest() {
        errorMessage = nil
        testResult = nil
        isTesting = true
        let candidate = template
        Task { @MainActor in
            let result = await env.secureDns.testTemplate(candidate)
            testResult = result
            isTesting = false
        }
    }

    private func save() {
        errorMessage = nil
        do {
            _ = try env.secureDns.saveCustomProfile(
                existingId: existing?.id,
                name: name,
                template: template
            )
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
