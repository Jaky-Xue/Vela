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
                serverField("服务器地址") {
                    TextField("服务器地址", text: $serverURL, prompt: Text("https://dav.example.com/dav/"))
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                serverField("用户名") {
                    TextField("用户名", text: $username, prompt: Text(" "))
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                serverField("密码或应用密码") {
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
            } footer: {
                Text("使用 HTTPS 地址。")
            }

            Section {
                Button {
                    run("正在连接…") { try await testConnection() }
                } label: {
                    SettingsActionLabel(title: "测试连接", systemImage: "network")
                }
                .disabled(!canConnect)

                Button {
                    run("正在备份…") { try await backUp() }
                } label: {
                    SettingsActionLabel(title: "立即备份", systemImage: "icloud.and.arrow.up")
                }
                .disabled(!canConnect)

                Toggle("恢复时包含历史记录", isOn: $restoresHistory)

                Button {
                    confirmsRestore = true
                } label: {
                    SettingsActionLabel(title: "从备份恢复", systemImage: "icloud.and.arrow.down")
                }
                .disabled(!canConnect)
            } header: {
                Text("备份")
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
                    SettingsActionLabel(title: "删除这台设备上的账号信息", systemImage: "trash", isDestructive: true)
                }
                .disabled(serverURL.isEmpty && username.isEmpty && password.isEmpty)
            } footer: {
                Text("只删除保存在本机的地址、用户名和密码，不会删除服务器上的备份。")
            }
        }
        .navigationTitle("WebDAV 备份")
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
    }

    private func forget() {
        UserDefaults.standard.removeObject(forKey: WebDAVAccount.defaultsKey)
        UserDefaults.standard.removeObject(forKey: WebDAVAccount.lastBackupKey)
        try? keychain.delete(account: WebDAVAccount.keychainAccount)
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
