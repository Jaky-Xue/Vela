//
//  UserScriptsView.swift
//  Vela
//
//  The user-script manager.
//
//  Three install sources: paste, a URL, or a file. Installing resolves the
//  script's `@require` and `@resource` dependencies before it is saved, so the
//  page injection can stay synchronous. The detail screen reports the grants a
//  script asks for and marks the ones this app cannot honour — silently
//  dropping a grant makes a script that half-works look like a bug in the
//  browser.
//

import SwiftUI
import UIKit
import UniformTypeIdentifiers

@MainActor
struct UserScriptsView: View {
    @Environment(AppEnvironment.self) private var env

    @State private var showingInstall = false
    @State private var installSource: InstallSource = .paste
    @State private var pasteText = ""
    @State private var urlText = ""
    @State private var isDownloading = false
    @State private var installError: String?
    @State private var installWarnings: [String] = []
    @State private var showingFilePicker = false
    @State private var pendingDelete: InstalledUserScriptState?
    @State private var checkAllMessage: String?
    /// A transient confirmation that an install succeeded. The sheet dismisses
    /// on success, so without this the only feedback was the script appearing in
    /// the list — which a reinstall of an existing script does not even do.
    @State private var installNotice: String?
    @State private var searchQuery = ""

    private enum InstallSource: String, CaseIterable, Identifiable {
        case paste, url, file
        var id: String { rawValue }
        var displayName: String {
            switch self {
            case .paste: return "粘贴代码"
            case .url: return "从网址安装"
            case .file: return "从文件导入"
            }
        }
    }

    private var scripts: [InstalledUserScriptState] { env.userScripts.scripts }

    /// The list narrowed by the search field. Rules are searchable too: after
    /// installing a dozen gallery scripts the name is often the part the user
    /// does not remember — the site they run on is.
    private var filteredScripts: [InstalledUserScriptState] {
        guard !searchQuery.isEmpty else { return scripts }
        return scripts.filter { script in
            script.displayName.localizedCaseInsensitiveContains(searchQuery)
                || script.description.localizedCaseInsensitiveContains(searchQuery)
                || script.namespace.localizedCaseInsensitiveContains(searchQuery)
                || script.matches.contains { $0.localizedCaseInsensitiveContains(searchQuery) }
                || script.includes.contains { $0.localizedCaseInsensitiveContains(searchQuery) }
        }
    }

    var body: some View {
        List {
            if let installNotice {
                Section {
                    Label(installNotice, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.footnote.weight(.medium))
                }
            }

            Section {
                SettingsToggleRow(
                    title: String(localized: "启用用户脚本", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "curlybraces",
                    tint: Color(uiColor: .systemGreen),
                    isOn: Binding(
                        get: { env.settings.preferences.userScriptsEnabled },
                        set: { value in env.settings.update { $0.userScriptsEnabled = value } }
                    )
                )
                SettingsToggleRow(
                    title: String(localized: "自动检查更新", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "arrow.triangle.2.circlepath",
                    tint: Color(uiColor: .systemBlue),
                    isOn: Binding(
                        get: { env.settings.userScriptSettings.autoUpdateEnabled },
                        set: { value in
                            env.settings.updateUserScriptSettings { $0.autoUpdateEnabled = value }
                        }
                    )
                )
            }

            if !scripts.isEmpty {
                Section {
                    let enabledCount = scripts.filter(\.enabled).count
                    let pendingCount = scripts.filter { env.userScripts.pendingUpdate(for: $0.id) != nil }.count
                    SettingsMetricStrip(items: [
                        SettingsMetricItem(title: String(localized: "已安装", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), value: "\(scripts.count)"),
                        SettingsMetricItem(title: String(localized: "已启用", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), value: "\(enabledCount)", accent: Color(uiColor: .systemGreen)),
                        SettingsMetricItem(title: String(localized: "待更新", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), value: "\(pendingCount)", accent: pendingCount > 0 ? Color(uiColor: .systemOrange) : nil)
                    ])
                    .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
            }

            if scripts.isEmpty {
                Section {
                    Button(action: openInstallForm) {
                        SettingsActionLabel(title: String(localized: "安装脚本", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), systemImage: "plus")
                    }
                }
            } else if filteredScripts.isEmpty {
                Section {
                    ContentUnavailableView.search(text: searchQuery)
                        .listRowBackground(Color.clear)
                }
            } else {
                Section {
                    ForEach(filteredScripts) { script in
                        NavigationLink {
                            UserScriptDetailView(script: script)
                        } label: {
                            row(script)
                        }
                        .contextMenu {
                            Button("检查更新", systemImage: "arrow.clockwise") {
                                Task { await checkUpdate(script) }
                            }
                            Button("删除脚本", systemImage: "trash", role: .destructive) {
                                pendingDelete = script
                            }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                pendingDelete = script
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text(searchQuery.isEmpty
                             ? "\(scripts.count) 个脚本"
                             : "\(filteredScripts.count)/\(scripts.count) 个脚本")
                        Spacer()
                        if env.userScripts.isCheckingUpdates {
                            ProgressView()
                                .controlSize(.small)
                        }
                    }
                }
            }

            if let checkAllMessage {
                Section("更新检查") {
                    Text(checkAllMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .settingsList()
        .navigationTitle("用户脚本")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $searchQuery,
            placement: .navigationBarDrawer(displayMode: .automatic),
            prompt: String(localized: "搜索脚本或运行网站", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        )
        .toolbar {
            if !scripts.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("安装脚本", systemImage: "plus", action: openInstallForm)
                        .labelStyle(.iconOnly)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("全部启用", systemImage: "checkmark.circle") {
                        env.userScripts.setAllEnabled(true)
                    }
                    Button("全部停用", systemImage: "pause.circle") {
                        env.userScripts.setAllEnabled(false)
                    }
                    Divider()
                    Button("检查全部更新", systemImage: "arrow.triangle.2.circlepath") {
                        Task { await checkAllUpdates() }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .disabled(scripts.isEmpty || env.userScripts.isCheckingUpdates)
                .accessibilityLabel("更多操作")
            }
        }
        .onAppear { env.userScripts.reload() }
        .task(id: installNotice) {
            // Auto-dismiss the success banner. `id` is the notice string, so a
            // second install cancels this task and starts a fresh window rather
            // than the first install's timer clearing the new one early. The
            // cancellation check matters: `try?` around the sleep swallows the
            // CancellationError, so without it the cancelled task would still
            // fall through and clear the newer notice.
            guard installNotice != nil else { return }
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            installNotice = nil
        }
        .sheet(isPresented: $showingInstall) {
            installSheet
                .presentationSizing(.page)
        }
        .alert(
            "删除「\(pendingDelete?.displayName ?? "")」？",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            )
        ) {
            Button("取消", role: .cancel) { pendingDelete = nil }
            Button("删除", role: .destructive) {
                if let script = pendingDelete {
                    env.userScripts.delete(id: script.id)
                }
                pendingDelete = nil
            }
        } message: {
            Text("脚本保存的数据（GM_setValue）也会一起删除。")
        }
    }

    // MARK: - Row

    private func row(_ script: InstalledUserScriptState) -> some View {
        HStack(spacing: 12) {
            UserScriptIcon(urlString: script.iconUrl)

            VStack(alignment: .leading, spacing: 2) {
                Text(script.displayName)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    if !script.version.isEmpty {
                        Text("v\(script.version)")
                    }
                    if script.hasUnsupportedGrants {
                        Text("· 部分功能不可用")
                            .foregroundStyle(.orange)
                    }
                    Text("· \(script.matches.count + script.includes.count) 条匹配规则")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)

                if let status = env.userScripts.updateStatus[script.id] {
                    Text(status)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else if script.requireUrls.count != script.requireSources.count {
                    Text("缺少 @require 依赖，可在详情中重新下载")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)

            Toggle("", isOn: Binding(
                get: { script.enabled },
                set: { value in
                    env.userScripts.setEnabled(value, id: script.id)
                }
            ))
            .labelsHidden()
        }
    }

    // MARK: - Install

    private var installSheet: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("来源", selection: $installSource) {
                        ForEach(InstallSource.allCases) { source in
                            Text(source.displayName).tag(source)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                switch installSource {
                case .paste:
                    Section {
                        TextEditor(text: $pasteText)
                            .font(.system(size: 12, design: .monospaced))
                            .frame(minHeight: 180)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } header: {
                        Text("脚本代码")
                    }

                case .url:
                    Section {
                        SettingsInputRow(title: String(localized: "脚本地址", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), prompt: "https://example.com/script.user.js", text: $urlText, keyboard: .URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                    }

                case .file:
                    Section {
                        Button {
                            showingFilePicker = true
                        } label: {
                            SettingsActionLabel(title: String(localized: "选择 .user.js 文件", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), systemImage: "doc.badge.plus")
                        }
                    }
                }

                if isDownloading || env.userScripts.isInstalling {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text(isDownloading ? String(localized: "正在下载脚本…", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "正在下载依赖并保存…", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if let installError {
                    Section {
                        Label(installError, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }

                if !installWarnings.isEmpty {
                    Section("提示") {
                        ForEach(installWarnings, id: \.self) { warning in
                            Text(warning)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("安装用户脚本")
            .navigationBarTitleDisplayMode(.inline)
            .settingsList()
            .browserKeyboardDismissToolbar()
            // The picker is presented from the sheet, not from the list
            // behind it: a presentation asked for by a covered view does not
            // appear, which is why choosing a file did nothing at all.
            .fileImporter(
                isPresented: $showingFilePicker,
                allowedContentTypes: [.javaScript, .plainText, .data],
                allowsMultipleSelection: false
            ) { result in
                handleFileImport(result)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        showingInstall = false
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("安装") {
                        performInstall()
                    }
                    .disabled(isDownloading || env.userScripts.isInstalling
                        || installSource == .file
                        || (installSource == .paste && pasteText.isEmpty)
                        || (installSource == .url && urlText.isEmpty))
                }
            }
        }
    }

    private func openInstallForm() {
        resetInstallForm()
        showingInstall = true
    }

    private func resetInstallForm() {
        pasteText = ""
        urlText = ""
        installError = nil
        installWarnings = []
        isDownloading = false
    }

    private func performInstall() {
        installError = nil
        installWarnings = []

        switch installSource {
        case .paste:
            Task { await install(text: pasteText, source: .paste, sourceUrl: "") }

        case .url:
            let trimmed = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: trimmed),
                  url.scheme == "https" || url.scheme == "http" else {
                installError = "请输入一个有效的网址。"
                return
            }
            isDownloading = true
            // One download path for every link, the same one the .user.js
            // prompt uses: the service follows a metadata-only update file to
            // the script it names, bypasses the URL cache, and does not reject
            // a large script because of its size.
            Task {
                defer { isDownloading = false }
                let result = await env.userScripts.installFromURL(url)
                switch result {
                case let .success(outcome):
                    installWarnings = outcome.warnings
                    if outcome.warnings.isEmpty {
                        installNotice = "已安装「\(outcome.script.displayName)」"
                        showingInstall = false
                    }
                case let .failure(error):
                    installError = error.localizedDescription
                }
            }

        case .file:
            break
        }
    }

    private func install(
        text: String,
        source: UserScriptPackageSource,
        sourceUrl: String
    ) async {
        let result = await env.userScripts.install(
            text: text,
            source: source,
            sourceUrl: sourceUrl
        )
        switch result {
        case let .success(outcome):
            installWarnings = outcome.warnings
            if outcome.warnings.isEmpty {
                // A clean install dismisses the sheet, so without this banner the
                // only feedback was the script appearing in the list — which a
                // reinstall of an existing script does not even do.
                installNotice = "已安装「\(outcome.script.displayName)」"
                showingInstall = false
            }
            // With warnings the sheet stays open so the user can read them; the
            // script is installed either way.
        case let .failure(error):
            installError = error.localizedDescription
        }
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case let .success(urls):
            guard let url = urls.first else { return }
            let needsScope = url.startAccessingSecurityScopedResource()
            defer { if needsScope { url.stopAccessingSecurityScopedResource() } }
            do {
                // Files arrive as bytes, not text: a script saved by an editor
                // as UTF-16 or with a byte-order mark used to fail here as if
                // the file were unreadable.
                let data = try Data(contentsOf: url)
                guard let text = String(data: data, encoding: .utf8)
                    ?? String(data: data, encoding: .utf16)
                    ?? String(data: data, encoding: .isoLatin1) else {
                    installError = "无法读取文件：编码不受支持。"
                    return
                }
                Task {
                    await install(text: text, source: .file, sourceUrl: url.absoluteString)
                }
            } catch {
                installError = "无法读取文件：\(error.localizedDescription)"
            }
        case let .failure(error):
            installError = error.localizedDescription
        }
    }

    // MARK: - Updates

    private func checkUpdate(_ script: InstalledUserScriptState) async {
        let result = await env.userScripts.checkForUpdate(script)
        checkAllMessage = "\(script.displayName)：\(result.displayName)"
    }

    private func checkAllUpdates() async {
        checkAllMessage = nil
        let results = await env.userScripts.checkAllUpdates()
        guard !results.isEmpty else {
            checkAllMessage = "没有可检查的脚本。"
            return
        }
        let updated = results.values.filter {
            if case .updated = $0 { return true }
            return false
        }.count
        let failed = results.values.filter {
            if case .failed = $0 { return true }
            return false
        }.count
        let pending = results.values.filter { if case .pendingConfirmation = $0 { return true }; return false }.count
        checkAllMessage = "更新 \(updated)，待确认 \(pending)，失败 \(failed)"
    }
}

// MARK: - Detail

@MainActor
struct UserScriptDetailView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    var script: InstalledUserScriptState

    @State private var showDeleteConfirm = false
    @State private var showPendingReview = false
    @State private var showRollbackConfirm = false
    @State private var rollbackVersion: PreviousScriptVersion?
    @State private var showEditor = false
    @State private var editedSource = ""
    @State private var isSaving = false
    @State private var isChecking = false
    @State private var isRefreshingDependencies = false
    @State private var editError: String?
    @State private var notice: String?

    @State private var showRuleEditor = false
    @State private var showUpdateURLSheet = false
    @State private var updateURLText = ""
    @State private var updateURLError: String?
    @State private var showSourceShare = false
    @State private var shareIncludesLocalRules = false
    @State private var matchText = ""
    @State private var includeText = ""
    @State private var excludeText = ""
    @State private var excludeMatchText = ""
    @State private var ruleError: String?
    @State private var showAdvancedRules = false

    private var current: InstalledUserScriptState {
        env.userScripts.script(id: script.id) ?? script
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(current.displayName)
                        .font(.title3.weight(.semibold))
                    if !current.description.isEmpty {
                        Text(current.description)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 8) {
                        if !current.version.isEmpty {
                            Label("v\(current.version)", systemImage: "number")
                        }
                        if !current.namespace.isEmpty {
                            Label(current.namespace, systemImage: "shippingbox")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)

                Toggle("启用", isOn: Binding(
                    get: { current.enabled },
                    set: { value in
                        env.userScripts.setEnabled(value, id: current.id)
                    }
                ))
            }

            Section {
                if current.matches.isEmpty && current.includes.isEmpty {
                    Text("没有匹配规则")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(current.matches, id: \.self) { pattern in
                        Label(pattern, systemImage: "link")
                            .font(.system(size: 12, design: .monospaced))
                    }
                    ForEach(current.includes, id: \.self) { pattern in
                        Label(pattern, systemImage: "text.magnifyingglass")
                            .font(.system(size: 12, design: .monospaced))
                    }
                }
                Button {
                    matchText = current.matches.joined(separator: "\n")
                    includeText = current.includes.joined(separator: "\n")
                    excludeText = current.excludes.joined(separator: "\n")
                    excludeMatchText = current.excludeMatches.joined(separator: "\n")
                    ruleError = nil
                    showRuleEditor = true
                } label: {
                    SettingsActionLabel(title: String(localized: "编辑匹配规则", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), systemImage: "slider.horizontal.3")
                }
            } header: {
                Text("运行于")
            }

            if !current.excludes.isEmpty || !current.excludeMatches.isEmpty {
                Section("排除") {
                    ForEach(current.excludeMatches + current.excludes, id: \.self) { pattern in
                        Text(pattern)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                LabeledContent("运行时机", value: current.runAt.displayName)
                if UserScriptService.permitsPageWorld(current) {
                    NavigationLink("执行环境") { ScriptWorldSettingsView(scriptID: current.id) }
                }
                if current.noframes {
                    LabeledContent("作用范围", value: "仅顶层框架")
                }
            }

            Section {
                if current.grants.isEmpty || current.grants == [.none] {
                    Text("没有申请特殊权限")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(Set(current.declaredGrantTokens)).sorted(), id: \.self) { token in
                        let grant = UserScriptGrant(token: token)
                        HStack {
                            Text(token)
                                .font(.system(size: 12, design: .monospaced))
                            Spacer()
                            if grant.isSupportedByVela || (grant == .unsafeWindow && env.userScripts.usesPageWorld(current)) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                            } else {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.orange)
                            }
                        }
                    }
                }
            } header: {
                Text("申请的权限")
            }

            Section {
                let readyRequirements = current.requireSources.filter { !$0.isEmpty }.count
                LabeledContent("@require 依赖", value: "已保存 \(readyRequirements)/\(current.requireUrls.count)")
                LabeledContent("@resource 资源", value: "已保存 \(current.resources.count)/\(current.resourceDeclarations.count)")
                if !UserScriptInjector.hasCompleteDependencies(current) {
                    Text("依赖未齐全。重新下载后，可在脚本设置中启用。")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                Button {
                    Task { await refreshDependencies() }
                } label: {
                    HStack {
                        if isRefreshingDependencies { ProgressView().controlSize(.small) }
                        SettingsActionLabel(title: String(localized: "重新下载依赖", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                .disabled(isRefreshingDependencies)
            } header: {
                Text("依赖")
            }

            Section {
                if let updated = current.lastCheckedAt {
                    LabeledContent("最近检查", value: updated.formatted(date: .abbreviated, time: .shortened))
                }
                if env.userScripts.pendingUpdate(for: current.id) != nil {
                    Button("审阅更新", systemImage: "checkmark.shield") { showPendingReview = true }
                }
                if let previous = env.userScripts.previousVersion(for: current.id) {
                    Button("回滚版本", systemImage: "arrow.uturn.backward") { rollbackVersion = previous; showRollbackConfirm = true }
                    LabeledContent("可用版本", value: previous.version.isEmpty ? "未标注" : previous.version)
                }
                if let status = env.userScripts.updateStatus[current.id] {
                    DisclosureGroup("更新状态") { Text(status).font(.footnote) }
                }
                Button {
                    Task { await checkForUpdate() }
                } label: {
                    HStack {
                        if isChecking { ProgressView().controlSize(.small) }
                        SettingsActionLabel(title: String(localized: "检查更新", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), systemImage: "arrow.clockwise")
                    }
                }
                .disabled(isChecking)

                Button {
                    updateURLText = current.updateUrl
                    updateURLError = nil
                    showUpdateURLSheet = true
                } label: {
                    SettingsActionLabel(title: String(localized: "设置更新地址", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), systemImage: "link")
                }
            } header: {
                Text("更新")
            }

            Section {
                Button {
                    // The stored source is the body alone; the editor needs the
                    // metadata block too, or every save fails to re-parse.
                    editedSource = env.userScripts.draftSource(for: current) ?? env.userScripts.editableSource(for: current)
                    showEditor = true
                } label: {
                    SettingsActionLabel(title: String(localized: "编辑代码", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), systemImage: "square.and.pencil")
                }
                Menu {
                    Button("原始声明与当前源码") { shareIncludesLocalRules = false; showSourceShare = true }
                    Button("包含本地运行规则") { shareIncludesLocalRules = true; showSourceShare = true }
                } label: { SettingsActionLabel(title: String(localized: "分享脚本源码", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), systemImage: "square.and.arrow.up") }
                Button(role: .destructive) {
                    showDeleteConfirm = true
                } label: {
                    SettingsActionLabel(title: String(localized: "删除脚本", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), systemImage: "trash", isDestructive: true)
                }
            }

            if let notice {
                Section {
                    Text(notice)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("脚本详情")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showPendingReview) { PendingScriptUpdateView(scriptID: current.id).environment(env) }
        .alert("回滚版本？", isPresented: $showRollbackConfirm) {
            Button("取消", role: .cancel) {}
            Button("确认回滚") { Task {
                notice = await env.userScripts.restorePreviousVersion(for: current.id, expectedHash: rollbackVersion?.snapshotHash ?? "") ? "已回滚，刷新生效" : (env.userScripts.lastError ?? "回滚失败")
            } }
        } message: { Text("恢复到 " + (rollbackVersion?.version ?? String(localized: "上一版本", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)) + "；保留数据与本地规则。") }
        .sheet(isPresented: $showEditor) {
            editorSheet
                .presentationSizing(.page)
        }
        .sheet(isPresented: $showRuleEditor) {
            ruleEditorSheet
                .presentationSizing(.page)
        }
        .sheet(isPresented: $showUpdateURLSheet) {
            updateURLSheet
                .presentationSizing(.page)
        }
        .sheet(isPresented: $showSourceShare) {
            ShareSheet(items: [env.userScripts.exportSource(for: current, includingLocalRules: shareIncludesLocalRules)])
        }
        .alert("删除「\(current.displayName)」？", isPresented: $showDeleteConfirm) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                env.userScripts.delete(id: current.id)
                dismiss()
            }
        } message: {
            Text("脚本保存的数据（GM_setValue）和依赖也会一起删除。")
        }
    }

    private var updateURLSheet: some View {
        NavigationStack {
            Form {
                Section {
                    SettingsInputRow(title: String(localized: "更新地址", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), prompt: "https://example.com/script.meta.js", text: $updateURLText, keyboard: .URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                } header: {
                    Text("更新地址")
                }

                if let updateURLError {
                    Section {
                        Text(updateURLError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("设置更新地址")
            .navigationBarTitleDisplayMode(.inline)
            .settingsList()
            .browserKeyboardDismissToolbar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showUpdateURLSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { saveUpdateURL() }
                }
            }
        }
    }

    private func saveUpdateURL() {
        do {
            try env.userScripts.setUpdateURL(updateURLText, for: current)
            showUpdateURLSheet = false
            updateURLError = nil
            notice = updateURLText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "已清除更新地址。"
                : "更新地址已保存。"
        } catch {
            updateURLError = error.localizedDescription
        }
    }

    private var ruleEditorSheet: some View {
        NavigationStack {
            Form {
                if let ruleError {
                    Section {
                        Text(ruleError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }

                Section("运行网站") {
                    SettingsRuleEditor(prompt: "https://*.example.com/*", text: $matchText).accessibilityLabel("运行网站")
                }
                Section("排除网站") {
                    SettingsRuleEditor(prompt: "https://example.com/private/*", text: $excludeText).accessibilityLabel("排除网站")
                }
                Section {
                    DisclosureGroup("高级规则", isExpanded: $showAdvancedRules) {
                        Text("@include").font(.caption)
                        SettingsRuleEditor(prompt: String(localized: "包含网址，每行一条", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), text: $includeText)
                        Text("@exclude-match").font(.caption)
                        SettingsRuleEditor(prompt: String(localized: "排除匹配，每行一条", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), text: $excludeMatchText)
                    }
                } footer: { Text("每行一条，刷新生效。") }

            }
            .settingsList()
            .browserKeyboardDismissToolbar()
            .onAppear { showAdvancedRules = !includeText.isEmpty || !excludeMatchText.isEmpty }
            .navigationTitle("匹配规则")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showRuleEditor = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { saveRules() }
                }
            }
        }
    }

    private func saveRules() {
        func lines(_ text: String) -> [String] {
            text.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }

        let matches = lines(matchText)
        let includes = lines(includeText)
        guard !matches.isEmpty || !includes.isEmpty else {
            ruleError = "请填写运行网站或包含规则"
            return
        }

        do {
            try env.userScripts.updateRules(
                matches: matches,
                includes: includes,
                excludes: lines(excludeText),
                excludeMatches: lines(excludeMatchText),
                for: current
            )
            showRuleEditor = false
            ruleError = nil
            notice = "规则已保存，刷新生效"
        } catch {
            ruleError = "保存失败：\(error.localizedDescription)"
        }
    }

    private var editorSheet: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let editError {
                    HStack(alignment: .top, spacing: 8) {
                        Text(editError)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button("保存草稿") {
                            saveRawSource()
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.borderless)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                }
                TextEditor(text: $editedSource)
                    .font(.system(size: 12, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    // A flexible height is what makes the whole script reachable:
                    // without it the editor sized to a few lines and the rest of
                    // the source read as cut off, especially on a long script.
                    .frame(maxHeight: .infinity)
                    .scrollContentBackground(.hidden)
                    .scrollDismissesKeyboard(.interactively)
                    .padding(.horizontal, 8)
            }
            .navigationTitle("编辑代码")
            .navigationBarTitleDisplayMode(.inline)
            .browserKeyboardDismissToolbar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        showEditor = false
                        editError = nil
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        Task { await saveEditedSource() }
                    }
                    .disabled(isSaving)
                }
            }
        }
    }

    private func saveEditedSource() async {
        isSaving = true
        defer { isSaving = false }
        let result = await env.userScripts.saveEditedSource(editedSource, for: current)
        switch result {
        case let .saved(warnings):
            showEditor = false
            editError = nil
            notice = warnings.isEmpty
                ? "脚本已保存。"
                : "脚本已保存，但有以下提示：\n" + warnings.joined(separator: "\n")
        case let .invalid(message, warnings):
            // The editor is a sheet; an alert attached to the screen behind it
            // would not be presented. The banner inside the editor carries the
            // error and the escape hatch.
            editError = warnings.isEmpty
                ? message
                : message + "\n" + warnings.joined(separator: "\n")
        }
    }

    private func saveRawSource() {
        do {
            try env.userScripts.saveRawSource(editedSource, for: current)
            showEditor = false
            editError = nil
            notice = "草稿已保存；当前可执行版本保持不变，验证并保存后才会替换。"
        } catch {
            editError = "保存失败：\(error.localizedDescription)"
        }
    }

    private func checkForUpdate() async {
        isChecking = true
        defer { isChecking = false }
        let result = await env.userScripts.checkForUpdate(current)
        notice = result.displayName
    }

    private func refreshDependencies() async {
        isRefreshingDependencies = true
        defer { isRefreshingDependencies = false }
        let warnings = await env.userScripts.refreshDependencies(for: current)
        notice = warnings.isEmpty ? "依赖已更新。" : warnings.joined(separator: "\n")
    }
}

/// A script's own `@icon`, with the brace glyph as the fallback.
///
/// The metadata is what the author chose to represent the script, so the list
/// shows it when there is one. The fallback is the same glyph the list used
/// for every script before: a script whose icon URL is missing, malformed or
/// unreachable still gets a tile rather than an empty square.
private struct UserScriptIcon: View {
    let urlString: String

    private var iconURL: URL? {
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else { return nil }
        return url
    }

    var body: some View {
        Group {
            if let iconURL {
                AsyncImage(url: iconURL) { phase in
                    if let image = phase.image {
                        image
                            .resizable()
                            .scaledToFill()
                    } else {
                        glyph
                    }
                }
            } else {
                glyph
            }
        }
        .frame(width: 28, height: 28)
        .background(Color.orange, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .accessibilityHidden(true)
    }

    private var glyph: some View {
        Image(systemName: "curlybraces")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
    }
}
