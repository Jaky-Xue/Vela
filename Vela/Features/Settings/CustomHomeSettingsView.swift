//
//  CustomHomeSettingsView.swift
//  Vela
//
//  设置 ▸ 外观 ▸ 主页样式: switches between the native home shelf, a local
//  custom HTML document, and a custom homepage URL, with file import and a
//  built-in HTML editor.
//

import SwiftUI
import UniformTypeIdentifiers

struct CustomHomeSettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette

    @State private var showingImporter = false
    @State private var showingEditor = false
    @State private var customURLInput = ""
    @State private var statusMessage: String?
    @State private var statusIsError = false
    @State private var loaded = false

    private let store = CustomHomeStore()

    private let threeColumns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    private var customHome: CustomHomeSettings {
        env.settings.customHome
    }

    var body: some View {
        List {
            Section {
                LazyVGrid(columns: threeColumns, spacing: 8) {
                    ForEach(HomePageMode.allCases) { mode in
                        SettingsChoiceCard(
                            title: mode.displayName,
                            isSelected: customHome.mode == mode
                        ) {
                            selectMode(mode)
                        } graphic: {
                            Image(systemName: mode.symbolName)
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(customHome.mode == mode ? palette.accent : palette.secondaryText)
                                .frame(width: 34, height: 34)
                        }
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("主页模式")
            }

            if customHome.mode == .customHTML {
                Section {
                    HStack {
                        Text("当前 HTML 文档")
                        Spacer()
                        Text(store.hasSavedHTML
                             ? ByteCountFormatter.string(fromByteCount: Int64(store.savedByteCount()), countStyle: .file)
                             : "使用内置示例模板")
                            .font(.subheadline)
                            .foregroundStyle(palette.secondaryText)
                    }

                    HStack(spacing: 10) {
                        SettingsSolidButton(
                            title: String(localized: "导入 HTML", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                            symbol: "doc.badge.plus",
                            tone: .accent,
                            compact: true
                        ) {
                            showingImporter = true
                        }

                        SettingsSolidButton(
                            title: String(localized: "编辑代码", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                            symbol: "chevron.left.forwardslash.chevron.right",
                            tone: .tinted,
                            compact: true
                        ) {
                            showingEditor = true
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))

                    Button {
                        restoreTemplate()
                    } label: {
                        SettingsActionLabel(title: String(localized: "恢复内置示例模板", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), systemImage: "arrow.counterclockwise")
                    }

                    if store.hasSavedHTML {
                        Button(role: .destructive) {
                            clearSavedHTML()
                        } label: {
                            SettingsActionLabel(title: String(localized: "清除已保存的 HTML", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), systemImage: "trash", isDestructive: true)
                        }
                    }
                } header: {
                    Text("自定义 HTML")
                }
            }

            if customHome.mode == .customURL {
                Section {
                    TextField("https://start.example.com", text: $customURLInput)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    SettingsSolidButton(
                        title: String(localized: "保存主页网址", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                        symbol: "checkmark.circle",
                        tone: .accent,
                        compact: true
                    ) {
                        saveCustomURL()
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                } header: {
                    Text("自定义网址")
                }
            }

            if customHome.mode != .native {
                Section {
                    SettingsToggleRow(
                        title: String(localized: "透明背景", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                        symbol: "sparkles",
                        tint: Color(uiColor: .systemPurple),
                        isOn: Binding(
                            get: { customHome.transparentBackground },
                            set: { value in
                                env.settings.updateCustomHome { $0.transparentBackground = value }
                            }
                        )
                    )

                    SettingsToggleRow(
                        title: String(localized: "应用于无痕页", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                        symbol: "eyeglasses",
                        tint: Color(uiColor: .systemIndigo),
                        isOn: Binding(
                            get: { customHome.applyToPrivateTabs },
                            set: { value in
                                env.settings.updateCustomHome { $0.applyToPrivateTabs = value }
                            }
                        )
                    )
                } header: {
                    Text("显示选项")
                }
            }

            if let statusMessage {
                Section {
                    Label(statusMessage, systemImage: statusIsError ? "exclamationmark.triangle" : "checkmark.circle")
                        .font(.footnote)
                        .foregroundStyle(statusIsError ? Color(uiColor: .systemRed) : palette.secondaryText)
                }
            }
        }
        .navigationTitle("主页样式")
        .navigationBarTitleDisplayMode(.inline)
        .settingsList()
        .onAppear {
            guard !loaded else { return }
            loaded = true
            customURLInput = customHome.customURL
        }
        .fileImporter(
            isPresented: $showingImporter,
            allowedContentTypes: [.html, .plainText],
            allowsMultipleSelection: false
        ) { result in
            importHTML(result)
        }
        .sheet(isPresented: $showingEditor) {
            NavigationStack {
                CustomHomeEditorSheet(initialHTML: store.effectiveHTML()) { updatedHTML in
                    saveHTML(updatedHTML)
                }
            }
            .browserAmbientSheet()
            .presentationSizing(.page)
        }
    }

    private func selectMode(_ mode: HomePageMode) {
        statusMessage = nil
        env.settings.updateCustomHome { current in
            current.mode = mode
            current.contentStamp = Date().timeIntervalSince1970
        }
    }

    private func importHTML(_ result: Result<[URL], Error>) {
        guard case let .success(urls) = result, let url = urls.first else {
            if case let .failure(error) = result {
                statusMessage = error.localizedDescription
                statusIsError = true
            }
            return
        }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        do {
            let data = try Data(contentsOf: url)
            guard data.count <= CustomHomeStore.maxHTMLBytes else {
                throw CustomHomeStoreError.tooLarge(limitBytes: CustomHomeStore.maxHTMLBytes)
            }
            guard let text = String(data: data, encoding: .utf8) else {
                statusMessage = "请导入 UTF-8 编码的 HTML 文件。"
                statusIsError = true
                return
            }
            saveHTML(text)
        } catch {
            statusMessage = error.localizedDescription
            statusIsError = true
        }
    }

    private func saveHTML(_ html: String) {
        do {
            try store.saveHTML(html)
            env.settings.updateCustomHome { current in
                current.mode = .customHTML
                current.contentStamp = Date().timeIntervalSince1970
            }
            statusMessage = "已保存自定义 HTML 主页。"
            statusIsError = false
        } catch {
            statusMessage = error.localizedDescription
            statusIsError = true
        }
    }

    private func restoreTemplate() {
        do {
            try store.resetToTemplate()
            env.settings.updateCustomHome { current in
                current.contentStamp = Date().timeIntervalSince1970
            }
            statusMessage = "已恢复为内置示例模板。"
            statusIsError = false
        } catch {
            statusMessage = error.localizedDescription
            statusIsError = true
        }
    }

    private func clearSavedHTML() {
        store.clearSavedHTML()
        env.settings.updateCustomHome { current in
            current.contentStamp = Date().timeIntervalSince1970
        }
        statusMessage = "已清除本地 HTML 文件（当前回退为内置示例模板）。"
        statusIsError = false
    }

    private func saveCustomURL() {
        let candidate = CustomHomeSettings(mode: .customURL, customURL: customURLInput)
        guard let normalized = candidate.normalizedCustomURL else {
            statusMessage = "请输入有效的 http:// 或 https:// 网址。"
            statusIsError = true
            return
        }
        customURLInput = normalized.absoluteString
        env.settings.updateCustomHome { current in
            current.mode = .customURL
            current.customURL = normalized.absoluteString
            current.contentStamp = Date().timeIntervalSince1970
        }
        statusMessage = "已保存自定义主页网址。"
        statusIsError = false
    }
}

private struct CustomHomeEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var htmlText: String
    let onSave: (String) -> Void

    init(initialHTML: String, onSave: @escaping (String) -> Void) {
        _htmlText = State(initialValue: initialHTML)
        self.onSave = onSave
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("\(htmlText.utf8.count) 字节")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Button("载入示例模板") {
                    htmlText = CustomHomeStore.defaultTemplateHTML
                }
                .font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .layoutPriority(1)

            Divider()

            TextEditor(text: $htmlText)
                .font(.system(.footnote, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .scrollDismissesKeyboard(.interactively)
                .padding(.horizontal, 8)
        }
        .navigationTitle("编辑自定义 HTML")
        .navigationBarTitleDisplayMode(.inline)
        .browserKeyboardDismissToolbar()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    onSave(htmlText)
                    dismiss()
                }
                .disabled(htmlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }
}
