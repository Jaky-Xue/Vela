//
//  ProxySettingsView.swift
//  Vela
//
//  设置 ▸ 应用内代理: manages HTTP CONNECT / HTTPS / SOCKS5 proxy profiles
//  using iOS 17+ native `ProxyConfiguration` without NetworkExtension.
//

import SwiftUI
import UIKit

struct ProxySettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette

    @State private var editingProfile: ProxyProfile?
    @State private var showingNewProfile = false
    @State private var testFeedback: ProxyProbeResult?
    @State private var isTestingActive = false

    private var proxySettings: AppProxySettings {
        env.proxy.proxySettings
    }

    var body: some View {
        List {
            Section {
                SettingsToggleRow(
                    title: String(localized: "应用内代理", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    subtitle: proxySettings.isEffectivelyEnabled
                        ? proxySettings.activeProfile?.endpointSummary
                        : nil,
                    symbol: "network",
                    tint: Color(uiColor: .systemIndigo),
                    isOn: Binding(
                        get: { proxySettings.enabled },
                        set: { env.proxy.setEnabled($0) }
                    ),
                    isDisabled: proxySettings.profiles.isEmpty
                )

                SettingsToggleRow(
                    title: String(localized: "同步应用于下载与订阅", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "arrow.triangle.2.circlepath",
                    tint: Color(uiColor: .systemBlue),
                    isOn: Binding(
                        get: { proxySettings.applyToAppServices },
                        set: { env.proxy.setApplyToAppServices($0) }
                    ),
                    isDisabled: proxySettings.profiles.isEmpty
                )

                SettingsToggleRow(
                    title: String(localized: "外部代理开启时仍强制启用", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    subtitle: env.proxy.isPausedForExternalProxy
                        ? "检测到 Clash 等外部代理，当前已自动避让"
                        : "默认自动避让外部代理/VPN，避免双重代理拖慢网速",
                    symbol: "shield.lefthalf.filled",
                    tint: Color(uiColor: .systemOrange),
                    isOn: Binding(
                        get: { proxySettings.overrideExternalProxy },
                        set: { env.proxy.setOverrideExternalProxy($0) }
                    ),
                    isDisabled: proxySettings.profiles.isEmpty
                )
            }

            if proxySettings.isEffectivelyEnabled {
                relayStatusSection
            }

            Section {
                if proxySettings.profiles.isEmpty {
                    SettingsEmptyStateView(
                        symbol: "network",
                        title: String(localized: "暂无代理配置", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                        tint: Color(uiColor: .systemIndigo)
                    )
                } else {
                    ForEach(proxySettings.profiles) { profile in
                        let selected = proxySettings.activeProfile?.id == profile.id
                        let latency = env.proxy.latency(forProfileId: profile.id)
                        HStack(spacing: 12) {
                            Button {
                                BrowserHaptics.selection()
                                env.proxy.selectProfile(id: profile.id)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 19, weight: .semibold))
                                        .foregroundStyle(selected ? palette.accent : Color(uiColor: .tertiaryLabel))

                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(profile.displayName)
                                                .font(.body.weight(selected ? .semibold : .regular))
                                                .foregroundStyle(palette.primaryText)
                                                .lineLimit(1)
                                            SettingsStatusCapsule(
                                                text: profile.protocolType.displayName,
                                                color: selected ? palette.accent : Color(uiColor: .secondaryLabel)
                                            )
                                            if let latency {
                                                SettingsStatusCapsule(
                                                    text: "\(latency) ms",
                                                    color: latency < 300 ? Color(uiColor: .systemGreen) : Color(uiColor: .systemOrange)
                                                )
                                            }
                                        }
                                        Text("\(profile.cleanedHost):\(profile.port) · \(profile.routingMode.displayName)")
                                            .font(.caption)
                                            .foregroundStyle(palette.secondaryText)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 4)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Button {
                                editingProfile = profile
                            } label: {
                                Image(systemName: "slider.horizontal.3")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(palette.accent)
                                    .frame(width: 34, height: 34)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("编辑 \(profile.displayName)")
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                env.proxy.deleteProfile(id: profile.id)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }

                Button {
                    showingNewProfile = true
                } label: {
                    Label("添加配置", systemImage: "plus.circle.fill")
                        .font(.body.weight(.medium))
                        .foregroundStyle(palette.accent)
                }
            } header: {
                HStack {
                    Text("代理配置")
                    Spacer()
                    if proxySettings.profiles.count > 1 {
                        Button {
                            Task { @MainActor in
                                await env.proxy.testAllProfiles()
                            }
                        } label: {
                            HStack(spacing: 4) {
                                if env.proxy.isTestingAllProfiles {
                                    ProgressView()
                                        .controlSize(.mini)
                                }
                                Text(env.proxy.isTestingAllProfiles ? String(localized: "测速中…", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "全部测速", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale))
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(palette.accent)
                            }
                        }
                        .disabled(env.proxy.isTestingAllProfiles)
                        .textCase(nil)
                    }
                }
            }

            if let active = proxySettings.activeProfile {
                Section {
                    Button {
                        testActiveProfile(active)
                    } label: {
                        HStack(spacing: 10) {
                            if isTestingActive {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "bolt.horizontal.circle.fill")
                                    .foregroundStyle(palette.accent)
                            }
                            Text(isTestingActive ? String(localized: "正在测试…", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "测试连接", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale))
                                .font(.body.weight(.medium))
                                .foregroundStyle(isTestingActive ? palette.secondaryText : palette.accent)
                            Spacer()
                        }
                    }
                    .disabled(isTestingActive)

                    if let testFeedback {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: testFeedback.isSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                    .foregroundStyle(testFeedback.isSuccess ? Color(uiColor: .systemGreen) : Color(uiColor: .systemRed))
                                    .padding(.top, 1)
                                Text(testFeedback.summaryText)
                                    .font(.footnote)
                                    .foregroundStyle(testFeedback.isSuccess ? palette.primaryText : Color(uiColor: .systemRed))
                                    .fixedSize(horizontal: false, vertical: true)
                            }

                            if let suggested = testFeedback.suggestedProtocol {
                                Button {
                                    env.proxy.switchProtocol(forProfileId: active.id, to: suggested)
                                    if let updated = env.proxy.activeProfile {
                                        testActiveProfile(updated)
                                    }
                                } label: {
                                    Text("切换为 \(suggested.displayName) 并重测")
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(palette.accent)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    Button {
                        Task { @MainActor in
                            _ = await env.proxy.checkExitIP()
                        }
                    } label: {
                        HStack(spacing: 10) {
                            if env.proxy.isCheckingExitIP {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "globe.asia.australia.fill")
                                    .foregroundStyle(Color(uiColor: .systemTeal))
                            }
                            Text(env.proxy.isCheckingExitIP ? String(localized: "正在检测出口 IP…", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "检测当前出口 IP", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale))
                                .font(.body.weight(.medium))
                                .foregroundStyle(env.proxy.isCheckingExitIP ? palette.secondaryText : palette.primaryText)
                            Spacer()
                        }
                    }
                    .disabled(env.proxy.isCheckingExitIP)

                    if let exitInfo = env.proxy.exitIPInfo {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: exitInfo.viaProxy ? "checkmark.shield.fill" : "network")
                                .foregroundStyle(exitInfo.viaProxy ? Color(uiColor: .systemGreen) : palette.secondaryText)
                                .padding(.top, 1)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(exitInfo.ip)
                                        .font(.footnote.weight(.semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(palette.primaryText)
                                    SettingsStatusCapsule(
                                        text: exitInfo.viaProxy ? "经由代理" : "直连",
                                        color: exitInfo.viaProxy ? Color(uiColor: .systemGreen) : Color(uiColor: .secondaryLabel)
                                    )
                                }
                                if let detail = exitInfoDetail(exitInfo) {
                                    Text(detail)
                                        .font(.caption)
                                        .foregroundStyle(palette.secondaryText)
                                }
                            }
                        }
                    } else if let exitError = env.proxy.exitIPError {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(Color(uiColor: .systemRed))
                                .padding(.top, 1)
                            Text(exitError)
                                .font(.footnote)
                                .foregroundStyle(Color(uiColor: .systemRed))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } header: {
                    Text("连接诊断")
                }
            }
        }
        .navigationTitle("应用内代理")
        .navigationBarTitleDisplayMode(.inline)
        .settingsList()
        .onAppear {
            env.proxy.refreshStats()
        }
        .sheet(isPresented: $showingNewProfile) {
            NavigationStack {
                ProxyProfileEditorView(
                    initialProfile: ProxyProfile(),
                    initialPassword: "",
                    isNew: true
                )
            }
            .environment(env)
            .browserAmbientSheet()
            .presentationSizing(.page)
        }
        .sheet(item: $editingProfile) { profile in
            NavigationStack {
                ProxyProfileEditorView(
                    initialProfile: profile,
                    initialPassword: env.proxy.password(forProfileId: profile.id),
                    isNew: false
                )
            }
            .environment(env)
            .browserAmbientSheet()
            .presentationSizing(.page)
        }
    }

    private var relayStatusSection: some View {
        let stats = env.proxy.relayStats
        let isNativeDirect = env.proxy.isUsingDirectNativeProxy
        return Section {
            HStack(spacing: 10) {
                Image(systemName: (isNativeDirect || env.proxy.isRelayRunning) ? "checkmark.shield.fill" : "clock.arrow.circlepath")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle((isNativeDirect || env.proxy.isRelayRunning) ? Color(uiColor: .systemGreen) : palette.accent)

                VStack(alignment: .leading, spacing: 2) {
                    Text(
                        isNativeDirect
                            ? "系统原生代理运行中"
                            : (env.proxy.isRelayRunning ? "本地中继引擎运行中" : "正在启动本地中继…")
                    )
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.primaryText)
                    if isNativeDirect, let active = proxySettings.activeProfile {
                        Text("\(active.endpointSummary) · iOS 原生直连通道")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(palette.secondaryText)
                    } else if let port = env.proxy.listeningPort {
                        Text("127.0.0.1:\(port) · 活跃连接 \(stats.activeConnections)")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(palette.secondaryText)
                    } else if let relayError = env.proxy.relayError {
                        Text(relayError)
                            .font(.caption)
                            .foregroundStyle(Color(uiColor: .systemRed))
                    }
                }
                Spacer()
                if !isNativeDirect {
                    Button {
                        env.proxy.refreshStats()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(palette.accent)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("刷新中继统计")
                }
            }

            if !isNativeDirect {
                HStack(spacing: 12) {
                    statPill(title: String(localized: "代理", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), value: "\(stats.totalProxiedConnections)", tint: palette.accent)
                    statPill(title: String(localized: "直连", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), value: "\(stats.totalDirectConnections)", tint: Color(uiColor: .systemTeal))
                    statPill(title: String(localized: "失败", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), value: "\(stats.totalFailedConnections)", tint: stats.totalFailedConnections > 0 ? Color(uiColor: .systemRed) : Color(uiColor: .secondaryLabel))
                }

                HStack {
                    Text("累计转发")
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                    Spacer()
                    Text("↑ \(formatBytes(stats.bytesSent))  ↓ \(formatBytes(stats.bytesReceived))")
                        .font(.caption.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(palette.primaryText)
                }

                if let lastError = stats.lastError {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(Color(uiColor: .systemOrange))
                            .padding(.top, 1)
                        Text("最近错误：\(lastError)")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if !stats.recentEvents.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("最近连接")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.secondaryText)
                        ForEach(stats.recentEvents.prefix(5)) { event in
                            HStack(spacing: 6) {
                                Image(systemName: event.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .font(.caption2)
                                    .foregroundStyle(event.succeeded ? Color(uiColor: .systemGreen) : Color(uiColor: .systemRed))
                                Text(event.target)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(palette.primaryText)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer(minLength: 4)
                                SettingsStatusCapsule(
                                    text: event.route == .proxy ? "代理" : "直连",
                                    color: event.route == .proxy ? palette.accent : Color(uiColor: .systemTeal)
                                )
                            }
                        }
                    }
                }
            }
        } header: {
            Text(isNativeDirect ? String(localized: "运行状态", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "中继状态", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale))
        }
    }

    private func statPill(title: String, value: String, tint: Color) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(tint)
            Text(title)
                .font(.caption2)
                .foregroundStyle(palette.secondaryText)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func formatBytes(_ count: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(min(count, UInt64(Int64.max))), countStyle: .binary)
    }

    private func exitInfoDetail(_ info: ProxyExitIPInfo) -> String? {
        let parts = [info.location, info.isp].compactMap { value -> String? in
            guard let value, !value.isEmpty else { return nil }
            return value
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func testActiveProfile(_ profile: ProxyProfile) {
        isTestingActive = true
        testFeedback = nil
        let password = env.proxy.password(forProfileId: profile.id)
        Task { @MainActor in
            let result = await env.proxy.testProxy(profile: profile, password: password)
            testFeedback = result
            isTestingActive = false
        }
    }
}

private struct ProxyProfileEditorView: View {
    private enum Field: Hashable {
        case name
        case host
        case port
        case username
        case password
        case domains
    }

    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette
    @Environment(\.dismiss) private var dismiss

    let initialProfile: ProxyProfile
    let isNew: Bool

    @State private var name: String
    @State private var protocolType: ProxyProtocol
    @State private var host: String
    @State private var portText: String
    @State private var requiresAuth: Bool
    @State private var username: String
    @State private var password: String
    @State private var routingMode: ProxyRoutingMode
    @State private var bypassText: String
    @State private var matchText: String
    @State private var allowInsecureTLS: Bool
    @State private var errorMessage: String?
    @State private var importNotice: String?
    @State private var testResult: ProxyProbeResult?
    @State private var isTesting = false
    @FocusState private var focusedField: Field?

    private static let quickPorts = [7890, 1080, 8080, 10808, 8888]

    private let threeColumns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    init(initialProfile: ProxyProfile, initialPassword: String, isNew: Bool) {
        self.initialProfile = initialProfile
        self.isNew = isNew
        _name = State(initialValue: initialProfile.name)
        _protocolType = State(initialValue: initialProfile.protocolType)
        _host = State(initialValue: initialProfile.host)
        _portText = State(initialValue: String(initialProfile.port))
        _requiresAuth = State(initialValue: initialProfile.requiresAuth)
        _username = State(initialValue: initialProfile.username)
        _password = State(initialValue: initialPassword)
        _routingMode = State(initialValue: initialProfile.routingMode)
        _bypassText = State(initialValue: initialProfile.bypassDomains.joined(separator: "\n"))
        _matchText = State(initialValue: initialProfile.matchDomains.joined(separator: "\n"))
        _allowInsecureTLS = State(initialValue: initialProfile.allowInsecureTLS)
    }

    private func buildCandidate() -> ProxyProfile {
        let extracted = ProxyProfile.extractHostAndPort(from: host)
        let cleanedPort = AppProxyBuilder.sanitizePortInput(portText)
        let resolvedPort = Int(cleanedPort) ?? extracted.port ?? 0
        return ProxyProfile(
            id: initialProfile.id,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            protocolType: protocolType,
            host: extracted.host,
            port: resolvedPort,
            requiresAuth: requiresAuth,
            username: username,
            routingMode: routingMode,
            bypassDomains: AppProxyBuilder.parseDomainList(bypassText),
            matchDomains: AppProxyBuilder.parseDomainList(matchText),
            allowInsecureTLS: allowInsecureTLS,
            updatedAt: Date()
        )
    }

    var body: some View {
        ScrollViewReader { scrollProxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    clipboardImportSection
                    protocolSection
                    serverSection
                    authSection
                    routingSection
                    testSection

                    if !isNew {
                        SettingsSolidButton(
                            title: String(localized: "删除此配置", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                            symbol: "trash",
                            tone: .destructiveTinted,
                            compact: true
                        ) {
                            focusedField = nil
                            env.proxy.deleteProfile(id: initialProfile.id)
                            dismiss()
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 28)
            }
            .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: focusedField) { _, field in
                guard let field else { return }
                withAnimation(.easeOut(duration: 0.22)) {
                    scrollProxy.scrollTo(field, anchor: .center)
                }
            }
        }
        .navigationTitle(isNew ? String(localized: "添加代理", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "编辑代理", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") {
                    focusedField = nil
                    dismiss()
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") { save() }
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { focusedField = nil }
                    .fontWeight(.semibold)
            }
        }
    }

    private var clipboardImportSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsSolidButton(
                title: String(localized: "从剪贴板导入代理链接", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                symbol: "doc.on.clipboard",
                tone: .tinted,
                compact: true
            ) {
                importFromClipboard()
            }

            if let importNotice {
                Text(importNotice)
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
                    .padding(.horizontal, 4)
            }
        }
    }

    private var protocolSection: some View {
        editorSection(title: String(localized: "协议", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)) {
            LazyVGrid(columns: threeColumns, spacing: 8) {
                ForEach(ProxyProtocol.allCases) { proto in
                    SettingsSelectionChip(
                        title: proto.displayName,
                        isSelected: protocolType == proto
                    ) {
                        let oldDefault = String(protocolType.defaultPort)
                        protocolType = proto
                        let trimmedPort = AppProxyBuilder.sanitizePortInput(portText)
                        if trimmedPort.isEmpty || trimmedPort == oldDefault {
                            portText = String(proto.defaultPort)
                        }
                    }
                }
            }
        }
    }

    private var serverSection: some View {
        editorSection(title: String(localized: "服务器", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)) {
            VStack(spacing: 0) {
                fieldRow(title: String(localized: "名称", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), isLast: false) {
                    TextField("可选，如家庭代理", text: $name)
                        .focused($focusedField, equals: .name)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .host }
                }
                .id(Field.name)

                fieldRow(title: String(localized: "地址", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), isLast: false) {
                    TextField("127.0.0.1 或 proxy.example.com", text: $host)
                        .focused($focusedField, equals: .host)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.next)
                        .onSubmit {
                            splitHostPortIfNeeded()
                            focusedField = .port
                        }
                        .onChange(of: focusedField) { oldValue, _ in
                            if oldValue == .host {
                                splitHostPortIfNeeded()
                            }
                        }
                }
                .id(Field.host)

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        Text("端口")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.secondaryText)
                            .frame(width: 48, alignment: .leading)

                        TextField("1–65535", text: $portText)
                            .focused($focusedField, equals: .port)
                            .keyboardType(.numbersAndPunctuation)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .monospacedDigit()
                            .submitLabel(.done)
                            .onSubmit { focusedField = nil }
                            .onChange(of: portText) { _, newValue in
                                let sanitized = AppProxyBuilder.sanitizePortInput(newValue)
                                if sanitized != newValue {
                                    portText = sanitized
                                }
                            }
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Self.quickPorts, id: \.self) { port in
                                Button {
                                    BrowserHaptics.selection()
                                    portText = String(port)
                                } label: {
                                    Text(String(port))
                                        .font(.caption.weight(.medium))
                                        .monospacedDigit()
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(
                                            portText == String(port)
                                                ? palette.accent.opacity(0.18)
                                                : Color(uiColor: .tertiarySystemFill),
                                            in: Capsule()
                                        )
                                        .foregroundStyle(
                                            portText == String(port) ? palette.accent : palette.secondaryText
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .id(Field.port)

                if protocolType == .https {
                    Divider().padding(.leading, 14)
                    Toggle("允许自签名 TLS 证书", isOn: $allowInsecureTLS)
                        .tint(palette.accent)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                }
            }
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private var authSection: some View {
        editorSection(title: String(localized: "身份认证", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)) {
            VStack(spacing: 0) {
                Toggle("需要身份认证", isOn: $requiresAuth)
                    .tint(palette.accent)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)

                if requiresAuth {
                    Divider().padding(.leading, 14)
                    fieldRow(title: String(localized: "用户", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), isLast: false) {
                        TextField("用户名", text: $username)
                            .focused($focusedField, equals: .username)
                            .textContentType(.username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.next)
                            .onSubmit { focusedField = .password }
                    }
                    .id(Field.username)
                    fieldRow(title: String(localized: "密码", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), isLast: true) {
                        SecureField("密码", text: $password)
                            .focused($focusedField, equals: .password)
                            .textContentType(.password)
                            .submitLabel(.done)
                            .onSubmit { focusedField = nil }
                    }
                    .id(Field.password)
                }
            }
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private var routingSection: some View {
        editorSection(
            title: String(localized: "域名与网段分流", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
            footer: String(localized: "支持精确域名、通配符（如 *.example.com）以及 IP / CIDR 网段（如 192.168.0.0/16）。", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        ) {
            VStack(alignment: .leading, spacing: 12) {
                Picker("分流方式", selection: $routingMode) {
                    ForEach(ProxyRoutingMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                if routingMode == .global {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("绕过域名")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.secondaryText)
                        TextEditor(text: $bypassText)
                            .focused($focusedField, equals: .domains)
                            .font(.system(.footnote, design: .monospaced))
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 88)
                            .padding(8)
                            .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("代理域名")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.secondaryText)
                        TextEditor(text: $matchText)
                            .focused($focusedField, equals: .domains)
                            .font(.system(.footnote, design: .monospaced))
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 88)
                            .padding(8)
                            .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }
            }
            .padding(14)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .id(Field.domains)
        }
    }

    private var testSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsSolidButton(
                title: isTesting ? String(localized: "正在测试…", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "测试连接", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                symbol: "network",
                tone: .tinted,
                isLoading: isTesting,
                compact: true
            ) {
                runTest()
            }

            if let testResult {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: testResult.isSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(testResult.isSuccess ? Color(uiColor: .systemGreen) : Color(uiColor: .systemRed))
                        Text(testResult.summaryText)
                            .font(.footnote)
                            .foregroundStyle(testResult.isSuccess ? palette.primaryText : Color(uiColor: .systemRed))
                    }
                    if let suggested = testResult.suggestedProtocol {
                        Button {
                            protocolType = suggested
                            runTest()
                        } label: {
                            Text("切换为 \(suggested.displayName) 并重测")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(palette.accent)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 4)
            }

            if let errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(Color(uiColor: .systemRed))
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(Color(uiColor: .systemRed))
                }
                .padding(.horizontal, 4)
            }
        }
    }

    private func editorSection<Content: View>(
        title: String,
        footer: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.footnote.weight(.medium))
                .foregroundStyle(Color(uiColor: .secondaryLabel))
                .padding(.horizontal, 6)

            content()

            if let footer, !footer.isEmpty {
                Text(footer)
                    .font(.caption)
                    .foregroundStyle(Color(uiColor: .secondaryLabel))
                    .padding(.horizontal, 6)
            }
        }
    }

    private func fieldRow<FieldContent: View>(
        title: String,
        isLast: Bool,
        @ViewBuilder content: () -> FieldContent
    ) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.secondaryText)
                    .frame(width: 48, alignment: .leading)
                content()
                    .font(.body)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            if !isLast {
                Divider().padding(.leading, 14)
            }
        }
    }

    private func splitHostPortIfNeeded() {
        let extracted = ProxyProfile.extractHostAndPort(from: host)
        if let extractedPort = extracted.port {
            host = extracted.host
            portText = String(extractedPort)
        }
    }

    private func importFromClipboard() {
        focusedField = nil
        errorMessage = nil
        let raw = UIPasteboard.general.string ?? ""
        if let unsupported = AppProxyBuilder.unsupportedProxyScheme(in: raw) {
            importNotice = "暂不支持 \(unsupported) 协议，请填写客户端暴露的 HTTP / SOCKS5 端口"
            return
        }
        guard let parsed = AppProxyBuilder.parseProxyURI(raw) else {
            importNotice = "未识别到 http://、https:// 或 socks5:// 链接"
            return
        }
        protocolType = parsed.profile.protocolType
        host = parsed.profile.host
        portText = String(parsed.profile.port)
        if !parsed.profile.name.isEmpty {
            name = parsed.profile.name
        }
        requiresAuth = parsed.profile.requiresAuth
        username = parsed.profile.username
        password = parsed.password
        importNotice = "已从剪贴板导入 \(parsed.profile.endpointSummary)"
        BrowserHaptics.selection()
    }

    private func runTest() {
        focusedField = nil
        errorMessage = nil
        testResult = nil
        isTesting = true
        let candidate = buildCandidate()
        let currentPassword = password
        Task { @MainActor in
            let result = await env.proxy.testProxy(profile: candidate, password: currentPassword)
            testResult = result
            isTesting = false
        }
    }

    private func save() {
        focusedField = nil
        errorMessage = nil
        let candidate = buildCandidate()
        do {
            try env.proxy.saveProfile(candidate, password: password)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
