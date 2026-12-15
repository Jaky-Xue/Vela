//
//  WebDAVBackupView.swift
//  Vela
//
//  设置 ▸ 导入与导出 ▸ WebDAV 备份.
//  Persistent field labels keep the server form readable after entry.
//
//  The account is entered once; 立即备份 writes the bookmarks and the history
//  to `<server>/Vela/vela-backup.json`, and 从备份恢复 reads that file and adds
//  its contents next to what this device already has. Restoring never deletes
//  anything here, which is why it is safe to try on a device that already has
//  bookmarks of its own.
//

import SwiftUI

struct WebDAVBackupView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette

    @State private var serverURL = ""
    @State private var username = ""
    @State private var password = ""
    @State private var restoresHistory = true
    @State private var busy: String?
    @State private var status: String?
    @State private var statusIsError = false
    @State private var lastBackup: Date?
    @State private var confirmsRestore = false
    @State private var loaded = false

    private let keychain = KeychainStore(service: WebDAVAccount.keychainService)

    private static let intervalChoices: [(String, Int)] = [
        ("仅手动", 0),
        ("15 分钟", 15),
        ("30 分钟", 30),
        ("60 分钟", 60)
    ]

    private let fourColumns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    private var account: WebDAVAccount {
        WebDAVAccount(
            serverURL: serverURL.trimmingCharacters(in: .whitespacesAndNewlines),
            username: username.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private var canConnect: Bool {
        !serverURL.trimmingCharacters(in: .whitespaces).isEmpty
            && !username.trimmingCharacters(in: .whitespaces).isEmpty
            && !password.isEmpty
            && busy == nil
    }

    private var transfer: DataTransferService {
        DataTransferService(bookmarks: env.bookmarks, history: env.history)
    }

    var body: some View {
        List {
            Section {
                serverField(String(localized: "服务器地址", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)) {
                    TextField("服务器地址", text: $serverURL, prompt: Text("https://dav.example.com/dav/"))
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                serverField(String(localized: "用户名", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)) {
                    TextField("用户名", text: $username, prompt: Text(" "))
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                serverField(String(localized: "密码或应用密码", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)) {
                    SecureField("密码或应用密码", text: $password, prompt: Text(" "))
                        .textContentType(.password)
                }
                DisclosureGroup("坚果云设置") {
                    Text("https://dav.jianguoyun.com/dav/")
                        .font(.footnote)
                        .textSelection(.enabled)
                    Text("在坚果云「安全选项」生成应用密码。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("服务器")
            }

            Section {
                SettingsToggleRow(
                    title: String(localized: "自动双向同步", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "arrow.triangle.2.circlepath",
                    tint: Color(uiColor: .systemGreen),
                    isOn: Binding(
                        get: { env.webdavSync.syncSettings.enabled },
                        set: { value in
                            if value { persist() }
                            env.webdavSync.updateSettings { $0.enabled = value }
                            if value && canConnect {
                                runSync()
                            }
                        }
                    ),
                    isDisabled: !canConnect && !env.webdavSync.syncSettings.enabled
                )

                Toggle("同步书签（含文件夹与删除）", isOn: Binding(
                    get: { env.webdavSync.syncSettings.syncBookmarks },
                    set: { value in env.webdavSync.updateSettings { $0.syncBookmarks = value } }
                ))
                .tint(palette.accent)

                Toggle("同步历史记录", isOn: Binding(
                    get: { env.webdavSync.syncSettings.syncHistory },
                    set: { value in env.webdavSync.updateSettings { $0.syncHistory = value } }
                ))
                .tint(palette.accent)

                Toggle("同步主页收藏", isOn: Binding(
                    get: { env.webdavSync.syncSettings.syncHomeFavorites },
                    set: { value in env.webdavSync.updateSettings { $0.syncHomeFavorites = value } }
                ))
                .tint(palette.accent)

                VStack(alignment: .leading, spacing: 8) {
                    Text("自动同步频率")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.secondaryText)
                    LazyVGrid(columns: fourColumns, spacing: 8) {
                        ForEach(Self.intervalChoices, id: \.1) { title, minutes in
                            SettingsSelectionChip(
                                title: title,
                                isSelected: env.webdavSync.syncSettings.intervalMinutes == minutes,
                                isDisabled: !env.webdavSync.syncSettings.enabled
                            ) {
                                env.webdavSync.updateSettings { $0.intervalMinutes = minutes }
                            }
                        }
                    }
                }
                .padding(.vertical, 4)

                SettingsSolidButton(
                    title: env.webdavSync.isSyncing ? String(localized: "正在双向同步…", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "立即双向同步", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "arrow.triangle.2.circlepath.circle",
                    tone: .accent,
                    isLoading: env.webdavSync.isSyncing,
                    compact: true
                ) {
                    runSync()
                }
                .disabled(!canConnect || env.webdavSync.isSyncing)
                .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
            } header: {
                Text("跨端双向同步")
            } footer: {
                Text(syncFooterText)
            }

            if let syncError = env.webdavSync.lastError, !syncError.isEmpty {
                Section {
                    Label(syncError, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(Color(uiColor: .systemRed))
                }
            }

            Section {
                Button {
                    run("正在连接…") { try await testConnection() }
                } label: {
                    SettingsActionLabel(title: String(localized: "测试连接", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), systemImage: "network")
                }
                .disabled(!canConnect)

                Button {
                    run("正在备份…") { try await backUp() }
                } label: {
                    SettingsActionLabel(title: String(localized: "立即备份", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), systemImage: "icloud.and.arrow.up")
                }
                .disabled(!canConnect)

                Toggle("恢复时包含历史记录", isOn: $restoresHistory)

                Button {
                    confirmsRestore = true
                } label: {
                    SettingsActionLabel(title: String(localized: "从备份恢复", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), systemImage: "icloud.and.arrow.down")
                }
                .disabled(!canConnect)
            } header: {
                Text("单文件备份与恢复")
            } footer: {
                Text(footerText)
            }

            if let busy {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(busy).foregroundStyle(palette.secondaryText)
                    }
                }
            } else if let status {
                Section {
                    Label(status, systemImage: statusIsError ? "exclamationmark.triangle" : "checkmark.circle")
                        .font(.footnote)
                        .foregroundStyle(statusIsError ? Color(uiColor: .systemRed) : palette.secondaryText)
                }
            }

            Section {
                Button(role: .destructive) {
                    forget()
                } label: {
                    SettingsActionLabel(title: String(localized: "清除本机账号信息", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), systemImage: "trash", isDestructive: true)
                }
                .disabled(serverURL.isEmpty && username.isEmpty && password.isEmpty)
            }
        }
        .navigationTitle("WebDAV 同步与备份")
        .navigationBarTitleDisplayMode(.inline)
        .settingsList()
        .scrollDismissesKeyboard(.interactively)
        .onAppear(perform: load)
        .confirmationDialog(
            "从备份恢复",
            isPresented: $confirmsRestore,
            titleVisibility: .visible
        ) {
            Button("恢复") {
                let includeHistory = restoresHistory
                run("正在恢复…") { try await restore(includeHistory: includeHistory) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(restoresHistory
                 ? "备份中的书签会放进「其他书签」下的新文件夹，历史记录会加入当前的历史列表。这台设备上已有的数据不会被删除。"
                 : "备份中的书签会放进「其他书签」下的新文件夹。这台设备上已有的数据不会被删除。")
        }
    }

    /// A server field keeps its label when filled or focused.
    private func serverField<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: BrowserSpacing.tight) {
            Text(title)
                .font(BrowserTypography.footnote.weight(.medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            content()
        }
    }

    private var syncFooterText: String {
        var lines = ["同步文件存放在服务器 `Vela/vela-sync-v1.json`，与单文件备份相互独立；本地修改后自动防抖推送，回到前台时自动拉取合并。"]
        if let last = env.webdavSync.lastSyncedAt {
            var line = "上次同步 " + last.formatted(date: .abbreviated, time: .shortened)
            if let summary = env.webdavSync.lastSummary, !summary.isEmpty {
                line += " · " + summary
            }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    private var footerText: String {
        let base = "每次备份覆盖服务器上的上一份。"
        guard let lastBackup else { return base }
        return base + "\n上次备份 " + lastBackup.formatted(date: .abbreviated, time: .shortened)
    }

    // MARK: - Storage

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let saved = WebDAVAccount.load() {
            serverURL = saved.serverURL
            username = saved.username
        }
        if let data = keychain.read(account: WebDAVAccount.keychainAccount),
           let saved = String(data: data, encoding: .utf8) {
            password = saved
        }
        let stamp = UserDefaults.standard.double(forKey: WebDAVAccount.lastBackupKey)
        lastBackup = stamp > 0 ? Date(timeIntervalSince1970: stamp) : nil
    }

    /// Keeps what was typed, once it has been used successfully.
    private func persist() {
        account.save()
        try? keychain.save(account: WebDAVAccount.keychainAccount, data: Data(password.utf8))
        env.webdavSync.credentialsDidChange()
    }

    private func forget() {
        UserDefaults.standard.removeObject(forKey: WebDAVAccount.defaultsKey)
        UserDefaults.standard.removeObject(forKey: WebDAVAccount.lastBackupKey)
        try? keychain.delete(account: WebDAVAccount.keychainAccount)
        env.webdavSync.updateSettings { $0.enabled = false }
        serverURL = ""
        username = ""
        password = ""
        lastBackup = nil
        status = "已删除本机保存的账号信息。"
        statusIsError = false
    }

    // MARK: - Actions

    private func run(_ label: String, _ work: @escaping @MainActor () async throws -> String) {
        busy = label
        status = nil
        Task { @MainActor in
            do {
                let message = try await work()
                status = message
                statusIsError = false
            } catch {
                status = error.localizedDescription
                statusIsError = true
            }
            busy = nil
        }
    }

    private func runSync() {
        persist()
        status = nil
        Task { @MainActor in
            if let outcome = await env.webdavSync.syncNow(trigger: .manual) {
                status = outcome.humanSummary
                statusIsError = false
            }
        }
    }

    private var client: WebDAVClient {
        WebDAVClient(account: account, password: password)
    }

    private func testConnection() async throws -> String {
        try await client.testConnection()
        persist()
        return "连接成功。"
    }

    private func backUp() async throws -> String {
        let archive = VelaBackupArchive(
            bookmarksHTML: transfer.bookmarksHTML(),
            history: transfer.historyJSON()
        )
        let data = try archive.encoded()
        try await client.upload(data)
        persist()
        let now = Date()
        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: WebDAVAccount.lastBackupKey)
        lastBackup = now
        let size = ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
        return "备份完成（\(size)）。"
    }

    private func restore(includeHistory: Bool) async throws -> String {
        let data = try await client.download()
        let archive = try VelaBackupArchive.decode(data)
        persist()
        var messages = [transfer.importBookmarks(html: archive.bookmarksHTML).message]
        if includeHistory {
            messages.append(try transfer.importHistory(archive.history).message)
        }
        let when = archive.createdAt.formatted(date: .abbreviated, time: .shortened)
        return "已从 \(when) 的备份恢复。" + messages.joined(separator: " ")
    }
}
