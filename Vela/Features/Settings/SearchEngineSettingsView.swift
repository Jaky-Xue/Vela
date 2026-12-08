//
//  SearchEngineSettingsView.swift
//  Vela
//
//  Visual-first search engine selector: rounded-square brand logo cards for
//  the default engine, toggleable quick-switch brand chips, solid button for
//  custom engines, and compact suggestion toggle cards.
//

import SwiftUI
import UIKit

// MARK: - Search engines

struct SearchEngineSettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette

    @State private var showingCustomEngineForm = false
    @State private var editingEngine: SearchEngineRecord?

    private let threeColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    private let twoColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        List {
            // MARK: 默认搜索引擎 (3-column brand logo cards)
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
                            SearchEngineIconView(engine: engine, size: 38)
                        }
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("默认搜索引擎")
            }

            // MARK: 快捷切换引擎 (Visual brand toggle tiles)
            Section {
                LazyVGrid(columns: threeColumns, spacing: 10) {
                    ForEach(BuiltInSearchEngineId.allCases) { engine in
                        let option = searchEngineOptions.first { $0.id == engine.rawValue }
                        let enabled = env.settings.preferences.searchEngine.enabledBuiltInEngineIds.contains(engine.rawValue)
                        Button {
                            BrowserHaptics.selection()
                            env.settings.setSearchEngineEnabled(!enabled, id: engine)
                        } label: {
                            VStack(spacing: 7) {
                                SearchEngineIconView(builtIn: engine, size: 34)
                                    .opacity(enabled ? 1 : 0.42)
                                Text(option?.name ?? engine.rawValue)
                                    .font(.system(size: 12.5, weight: enabled ? .semibold : .regular))
                                    .foregroundStyle(enabled ? palette.primaryText : palette.secondaryText)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .padding(.horizontal, 6)
                            .background(
                                enabled
                                    ? palette.accent.opacity(0.09)
                                    : Color(uiColor: .secondarySystemGroupedBackground),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(
                                        enabled ? palette.accent.opacity(0.6) : palette.cardStroke,
                                        lineWidth: enabled ? 1.4 : 0.75
                                    )
                            }
                            .overlay(alignment: .topTrailing) {
                                Circle()
                                    .fill(enabled ? Color(velaHex: 0x22C55E) : palette.secondaryText.opacity(0.2))
                                    .frame(width: 7, height: 7)
                                    .padding(7)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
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
                            SearchEngineIconView(engine: engine, size: 30)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(engine.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.primaryText)
                                Text(engine.searchUrlTemplate)
                                    .font(.caption)
                                    .foregroundStyle(palette.secondaryText)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.secondaryText)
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
                    title: "添加自定义引擎",
                    symbol: "plus.circle.fill",
                    tone: .accent,
                    compact: true
                ) {
                    showingCustomEngineForm = true
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
            } header: {
                Text("自定义引擎")
            }

            // MARK: 搜索建议 (2x2 visual toggle cards)
            Section {
                let suggestions = env.settings.preferences.searchEngine.searchSuggestions
                LazyVGrid(columns: twoColumns, spacing: 10) {
                    SettingsQuickToggleCard(
                        title: "搜索建议",
                        symbol: "magnifyingglass",
                        topHex: 0x3B82F6,
                        bottomHex: 0x2563EB,
                        isOn: suggestions.regularEnabled
                    ) {
                        env.settings.update { $0.searchEngine.searchSuggestions.regularEnabled.toggle() }
                    }

                    SettingsQuickToggleCard(
                        title: "历史与书签",
                        symbol: "bookmark.fill",
                        topHex: 0xF59E0B,
                        bottomHex: 0xD97706,
                        isOn: suggestions.browsingHistoryEnabled
                    ) {
                        let next = !suggestions.browsingHistoryEnabled
                        env.settings.update {
                            $0.searchEngine.searchSuggestions.browsingHistoryEnabled = next
                            $0.searchEngine.searchSuggestions.bookmarksEnabled = next
                            $0.searchEngine.searchSuggestions.historyEnabled = next
                            $0.searchEngine.searchSuggestions.navigationSuggestionsChosen = true
                        }
                    }

                    SettingsQuickToggleCard(
                        title: "已打开标签",
                        symbol: "square.on.square.fill",
                        topHex: 0x8B5CF6,
                        bottomHex: 0x7C3AED,
                        isOn: suggestions.openTabsEnabled
                    ) {
                        let next = !suggestions.openTabsEnabled
                        env.settings.update {
                            $0.searchEngine.searchSuggestions.openTabsEnabled = next
                            $0.searchEngine.searchSuggestions.navigationSuggestionsChosen = true
                        }
                    }

                    SettingsQuickToggleCard(
                        title: "联网推荐",
                        symbol: "globe",
                        topHex: 0x10B981,
                        bottomHex: 0x059669,
                        isOn: suggestions.remoteEnabled
                    ) {
                        env.settings.update { $0.searchEngine.searchSuggestions.remoteEnabled.toggle() }
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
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
        }
        .sheet(item: $editingEngine) { engine in
            CustomSearchEngineForm(engine: engine) { updated in
                env.settings.removeCustomSearchEngine(id: engine.id)
                env.settings.addCustomSearchEngine(updated)
            }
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
            .navigationTitle(engine == nil ? "添加搜索引擎" : "编辑搜索引擎")
            .navigationBarTitleDisplayMode(.inline)
            .settingsList()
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
