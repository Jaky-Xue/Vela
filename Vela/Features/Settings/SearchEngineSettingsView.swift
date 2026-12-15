//
//  SearchEngineSettingsView.swift
//  Vela
//
//  Native iOS search engine settings: borderless brand logo cards with accent
//  selection rings, dotless solid-fill quick-switch chips, flat tinted custom
//  engine action, and native grouped search suggestion toggles.
//

import SwiftUI
import UIKit

// MARK: - Search engines

struct SearchEngineSettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette
    @Environment(\.colorSchemeContrast) private var contrast

    @State private var showingCustomEngineForm = false
    @State private var editingEngine: SearchEngineRecord?

    private let threeColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        List {
            // MARK: 默认搜索引擎
            Section {
                LazyVGrid(columns: threeColumns, spacing: 10) {
                    ForEach(env.settings.preferences.searchEngine.selectableEngines) { engine in
                        let isSelected = env.settings.preferences.searchEngine.defaultSearchEngineId == engine.id
                        SettingsChoiceCard(
                            title: engine.name,
                            isSelected: isSelected
                        ) {
                            env.settings.setDefaultSearchEngine(id: engine.id)
                        } graphic: {
                            SearchEngineIconView(engine: engine, size: 36)
                        }
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("默认搜索引擎")
            }

            // MARK: 快捷切换栏 (Dotless solid-fill toggle tiles)
            Section {
                LazyVGrid(columns: threeColumns, spacing: 10) {
                    ForEach(BuiltInSearchEngineId.allCases) { engine in
                        let option = searchEngineOptions.first { $0.id == engine.rawValue }
                        let enabled = env.settings.preferences.searchEngine.enabledBuiltInEngineIds.contains(engine.rawValue)
                        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
                        Button {
                            BrowserHaptics.selection()
                            env.settings.setSearchEngineEnabled(!enabled, id: engine)
                        } label: {
                            VStack(spacing: 7) {
                                SearchEngineIconView(builtIn: engine, size: 32)
                                    .padding(2)
                                    .background(
                                        enabled ? Color.white.opacity(0.92) : Color.clear,
                                        in: Circle()
                                    )
                                    .opacity(enabled ? 1 : 0.45)

                                Text(option?.name ?? engine.rawValue)
                                    .font(.system(size: 12.5, weight: enabled ? .semibold : .medium))
                                    .foregroundStyle(enabled ? palette.onAccent : palette.secondaryText)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .padding(.horizontal, 6)
                            .background(
                                enabled
                                    ? palette.accent
                                    : Color(uiColor: .secondarySystemGroupedBackground),
                                in: shape
                            )
                            .overlay {
                                if !enabled && contrast == .increased {
                                    shape.strokeBorder(palette.cardStroke, lineWidth: 1)
                                }
                            }
                            .contentShape(shape)
                        }
                        .buttonStyle(SettingsPressButtonStyle())
                        .accessibilityAddTraits(enabled ? .isSelected : [])
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("快捷切换栏")
            }

            // MARK: 自定义引擎
            Section {
                ForEach(env.settings.preferences.searchEngine.customEngines) { engine in
                    Button {
                        editingEngine = engine
                    } label: {
                        HStack(spacing: 12) {
                            SearchEngineIconView(engine: engine, size: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(engine.name)
                                    .font(.body)
                                    .foregroundStyle(palette.primaryText)
                                Text(engine.searchUrlTemplate)
                                    .font(.caption)
                                    .foregroundStyle(Color(uiColor: .secondaryLabel))
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color(uiColor: .tertiaryLabel))
                        }
                    }
                }
                .onDelete { offsets in
                    for index in offsets {
                        env.settings.removeCustomSearchEngine(
                            id: env.settings.preferences.searchEngine.customEngines[index].id
                        )
                    }
                }

                SettingsSolidButton(
                    title: String(localized: "添加自定义引擎", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "plus",
                    tone: .tinted,
                    compact: true
                ) {
                    showingCustomEngineForm = true
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
            } header: {
                Text("自定义引擎")
            }

            // MARK: 搜索建议
            Section {
                let suggestions = env.settings.preferences.searchEngine.searchSuggestions
                SettingsToggleRow(
                    title: String(localized: "搜索建议", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "magnifyingglass",
                    isOn: Binding(
                        get: { suggestions.regularEnabled },
                        set: { value in env.settings.update { $0.searchEngine.searchSuggestions.regularEnabled = value } }
                    )
                )

                SettingsToggleRow(
                    title: String(localized: "历史与书签", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "bookmark.fill",
                    tint: Color(uiColor: .systemOrange),
                    isOn: Binding(
                        get: { suggestions.browsingHistoryEnabled },
                        set: { next in
                            env.settings.update {
                                $0.searchEngine.searchSuggestions.browsingHistoryEnabled = next
                                $0.searchEngine.searchSuggestions.bookmarksEnabled = next
                                $0.searchEngine.searchSuggestions.historyEnabled = next
                                $0.searchEngine.searchSuggestions.navigationSuggestionsChosen = true
                            }
                        }
                    )
                )

                SettingsToggleRow(
                    title: String(localized: "已打开标签", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "square.on.square.fill",
                    tint: Color(uiColor: .systemIndigo),
                    isOn: Binding(
                        get: { suggestions.openTabsEnabled },
                        set: { next in
                            env.settings.update {
                                $0.searchEngine.searchSuggestions.openTabsEnabled = next
                                $0.searchEngine.searchSuggestions.navigationSuggestionsChosen = true
                            }
                        }
                    )
                )

                SettingsToggleRow(
                    title: String(localized: "联网推荐", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "globe",
                    tint: Color(uiColor: .systemGreen),
                    isOn: Binding(
                        get: { suggestions.remoteEnabled },
                        set: { value in env.settings.update { $0.searchEngine.searchSuggestions.remoteEnabled = value } }
                    )
                )
            } header: {
                Text("搜索建议")
            }
        }
        .navigationTitle("搜索引擎")
        .navigationBarTitleDisplayMode(.inline)
        .settingsList()
        .sheet(isPresented: $showingCustomEngineForm) {
            CustomSearchEngineForm(engine: nil) { engine in
                env.settings.addCustomSearchEngine(engine)
            }
            .presentationSizing(.page)
        }
        .sheet(item: $editingEngine) { engine in
            CustomSearchEngineForm(engine: engine) { updated in
                env.settings.removeCustomSearchEngine(id: engine.id)
                env.settings.addCustomSearchEngine(updated)
            }
            .presentationSizing(.page)
        }
    }
}

private struct CustomSearchEngineForm: View {
    @Environment(\.dismiss) private var dismiss

    var engine: SearchEngineRecord?
    var onSave: (SearchEngineRecord) -> Void

    @State private var name: String
    @State private var template: String
    @State private var homepage: String

    init(engine: SearchEngineRecord?, onSave: @escaping (SearchEngineRecord) -> Void) {
        self.engine = engine
        self.onSave = onSave
        _name = State(initialValue: engine?.name ?? "")
        _template = State(initialValue: engine?.searchUrlTemplate ?? "https://example.com/search?q={searchTerms}")
        _homepage = State(initialValue: engine?.homepageUrl ?? "")
    }

    private var isValid: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && template.contains("{searchTerms}")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("名称") {
                    TextField("例如：站内搜索", text: $name)
                }
                Section("网址模板") {
                    TextField("https://example.com/search?q={searchTerms}", text: $template)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                }
                Section("主页（可选）") {
                    TextField("https://example.com", text: $homepage)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                }
            }
            .navigationTitle(engine == nil ? String(localized: "添加搜索引擎", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "编辑搜索引擎", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale))
            .navigationBarTitleDisplayMode(.inline)
            .settingsList()
            .browserKeyboardDismissToolbar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        onSave(
                            SearchEngineRecord(
                                id: engine?.id ?? "custom-\(UUID().uuidString)",
                                kind: .custom,
                                name: name,
                                searchUrlTemplate: template,
                                homepageUrl: homepage,
                                isEditable: true,
                                position: engine?.position ?? 0
                            )
                        )
                        dismiss()
                    }
                    .disabled(!isValid)
                }
            }
        }
    }
}
