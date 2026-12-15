import SwiftUI

struct FilterSourcesSettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette
    @State private var showAddSource = false
    @State private var showRules = false
    @State private var sourceName = ""
    @State private var sourceURL = ""
    @State private var customText = ""
    @State private var message: String?
    @State private var subscriptionToRemove: FilterSubscription?
    private var blocker: ContentBlocker { env.services.contentBlocker }
    private var sources: [FilterSubscription] { env.settings.contentBlocker.subscriptions ?? [] }

    var body: some View {
        List {
            Section("内置规则") {
                ForEach(AdBlockBuiltInRules.filterLists.keys.sorted(), id: \.self) { id in
                    Toggle(builtInName(id), isOn: Binding(
                        get: { !(env.settings.contentBlocker.disabledBuiltIns ?? []).contains(id) },
                        set: { value in Task { await blocker.setBuiltIn(id, enabled: value) } }
                    )).disabled(blocker.isCompiling)
                }
            }
            Section("订阅来源") {
                if sources.isEmpty { Text("暂无订阅").foregroundStyle(palette.secondaryText) }
                ForEach(sources) { source in
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle(source.name, isOn: Binding(get: { source.enabled }, set: { value in
                            Task { await blocker.setSubscription(source.id, enabled: value) }
                        })).disabled(blocker.isCompiling)
                        HStack {
                            Text(source.lastSuccess?.formatted(date: .abbreviated, time: .shortened) ?? String(localized: "未更新", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale))
                            Spacer()
                            if source.error != nil { Label("使用缓存", systemImage: "exclamationmark.circle") }
                        }.font(.caption).foregroundStyle(palette.secondaryText)
                    }
                    .contextMenu {
                        Text(source.url)
                        if source.previousCacheHash != nil {
                            Button("回滚来源", systemImage: "arrow.uturn.backward") { Task { await blocker.rollbackSubscription(source.id) } }
                                .disabled(blocker.isCompiling)
                        }
                        Button("移除订阅", systemImage: "trash", role: .destructive) { subscriptionToRemove = source }
                            .disabled(blocker.isCompiling)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button("移除", systemImage: "trash", role: .destructive) { subscriptionToRemove = source }
                            .disabled(blocker.isCompiling)
                    }
                }
                Button {
                    sourceName = ""; sourceURL = ""; message = nil; showAddSource = true
                } label: {
                    SettingsActionLabel(title: String(localized: "添加订阅", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), systemImage: "plus")
                }
                Button {
                    Task { await blocker.refreshSubscriptions() }
                } label: {
                    SettingsActionLabel(title: String(localized: "更新订阅", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), systemImage: "arrow.clockwise")
                }
                .disabled(blocker.isCompiling || sources.isEmpty)
            }
            Section("自定义") {
                Button {
                    customText = env.settings.contentBlocker.customRules ?? ""; message = nil; showRules = true
                } label: {
                    SettingsActionLabel(title: String(localized: "编辑规则", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), systemImage: "square.and.pencil")
                }
            }
            Section("规则状态") {
                if blocker.isCompiling { ProgressView("处理中…") }
                LabeledContent("网络规则", value: String(blocker.ruleCount - blocker.hiddenRuleCount))
                LabeledContent("隐藏规则", value: String(blocker.hiddenRuleCount))
                if !blocker.diagnostics.isEmpty {
                    NavigationLink("规则诊断") {
                        List(blocker.diagnostics) { item in
                            VStack(alignment: .leading, spacing: 6) {
                                Text("第 \(item.line) 行 · " + item.reason).font(.subheadline)
                                Text(item.text).font(.footnote.monospaced()).textSelection(.enabled)
                                Text(item.source).font(.caption).foregroundStyle(.secondary)
                            }
                        }.settingsList().navigationTitle("规则诊断")
                    }
                }
                if blocker.skippedRuleCount > 0 { LabeledContent("跳过规则", value: String(blocker.skippedRuleCount)) }
                if let error = blocker.lastError {
                    DisclosureGroup("错误详情") { Text(error).font(.footnote) }
                }
            }
            DisclosureGroup("使用说明") {
                Text("订阅使用 HTTPS 纯文本。单份 2 MB，合计 8 MB；失败时保留旧规则。自定义支持 ABP 子集。")
                    .font(.footnote).foregroundStyle(palette.secondaryText)
            }
        }
        .settingsList()
        .navigationTitle("过滤规则")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showAddSource) {
            addSourceSheet
                .presentationSizing(.page)
        }
        .sheet(isPresented: $showRules) {
            ruleSheet
                .presentationSizing(.page)
        }
        .alert("移除订阅？", isPresented: Binding(
            get: { subscriptionToRemove != nil },
            set: { if !$0 { subscriptionToRemove = nil } }
        ), presenting: subscriptionToRemove) { source in
            Button("取消", role: .cancel) {}
            Button("移除", role: .destructive) {
                Task { await blocker.removeSubscription(source.id) }
            }
        } message: { source in
            Text("「\(source.name)」及其过滤规则将被移除。")
        }
    }

    private var addSourceSheet: some View {
        NavigationStack {
            List {
                Section {
                    SettingsInputRow(title: String(localized: "订阅名称", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), prompt: String(localized: "例如：常用过滤", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), text: $sourceName)
                    SettingsInputRow(title: String(localized: "订阅地址", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), prompt: "https://example.com/filter.txt", text: $sourceURL, keyboard: .URL)
                }.disabled(blocker.isCompiling)
                if blocker.isCompiling { ProgressView("添加中…") }
                if let message { Section { Text(message).font(.footnote).foregroundStyle(.orange) } }
            }
            .settingsList()
            .navigationTitle("添加订阅")
            .navigationBarTitleDisplayMode(.inline)
            .browserKeyboardDismissToolbar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(blocker.isCompiling ? String(localized: "关闭", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "取消", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)) { showAddSource = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("添加") { Task {
                        if await blocker.addSubscription(name: sourceName, url: sourceURL) { showAddSource = false }
                        else { message = blocker.lastError }
                    }}.disabled(blocker.isCompiling || sourceURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
    private var ruleSheet: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let message {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                    Divider()
                }
                ZStack(alignment: .topLeading) {
                    if customText.isEmpty {
                        Text("例如：||tracker.example^\n##.ad-banner")
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(palette.secondaryText)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $customText)
                        .scrollContentBackground(.hidden)
                        .font(.system(.body, design: .monospaced))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.horizontal, 8)
                        .scrollDismissesKeyboard(.interactively)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityLabel("自定义过滤规则")
                        .disabled(blocker.isCompiling)
                }
            }
            .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("自定义规则")
            .navigationBarTitleDisplayMode(.inline)
            .browserKeyboardDismissToolbar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(blocker.isCompiling ? String(localized: "关闭", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "取消", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)) { showRules = false } }
                ToolbarItem(placement: .confirmationAction) { Button(blocker.isCompiling ? String(localized: "保存中", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "保存", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)) { Task {
                    if await blocker.saveCustomRules(customText) { showRules = false } else { message = blocker.lastError }
                }}.disabled(blocker.isCompiling) }
            }
        }
    }
    private func builtInName(_ id: String) -> String {
        if id == AdBlockBuiltInRules.builtInSourceId { return "广告跟踪" }
        if id == AdBlockBuiltInRules.smoothModeSourceId { return "流畅模式" }
        return "推广横幅"
    }
}
