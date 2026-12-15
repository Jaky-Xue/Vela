//
//  GeneralSettingsView.swift
//  Vela
//
//  Native iOS hybrid general settings: 3-card device layout previews,
//  grouped native toggle rows with concise explanations, and clean solid-fill
//  retention chips.
//

import SwiftUI
import UIKit

// MARK: - General

struct GeneralSettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette

    private var retentionChoices: [(String, Int)] {
        [
            (String(localized: "不清理", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), 0),
            (String(localized: "7 天", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), 7),
            (String(localized: "30 天", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), 30),
            (String(localized: "90 天", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), 90),
            (String(localized: "180 天", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), 180),
            (String(localized: "1 年", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), 365)
        ]
    }

    private let threeColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    private var tabsNotRetained: Bool {
        env.settings.preferences.tabsNotRetained ?? false
    }

    private var historyNotRetained: Bool {
        env.settings.preferences.historyNotRetained ?? false
    }

    var body: some View {
        let _ = env.settings.appLanguage
        List {
            Section {
                NavigationLink {
                    LanguageSettingsView()
                } label: {
                    HStack(spacing: 12) {
                        Label("应用语言", systemImage: "globe")
                        Spacer(minLength: 8)
                        Text(env.settings.appLanguage.pickerSummary)
                            .font(.subheadline)
                            .foregroundStyle(palette.secondaryText)
                            .lineLimit(1)
                    }
                }
            } footer: {
                Text("在应用内直接切换 Vela 的语言，切换后立即生效。")
            }

            // MARK: 界面布局
            Section {
                HStack(spacing: 10) {
                    ForEach(InterfaceLayoutMode.allCases) { mode in
                        SettingsChoiceCard(
                            title: mode.displayName,
                            isSelected: env.settings.interfaceLayout == mode
                        ) {
                            env.settings.interfaceLayout = mode
                        } graphic: {
                            layoutMiniIllustration(for: mode)
                        }
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("界面布局")
            }

            // MARK: 标签与记录
            Section {
                SettingsToggleRow(
                    title: String(localized: "不保留标签页", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "1.square.fill",
                    tint: Color(uiColor: .systemOrange),
                    isOn: Binding(
                        get: { tabsNotRetained },
                        set: { env.setTabsNotRetained($0) }
                    )
                )

                SettingsToggleRow(
                    title: String(localized: "切后台清空", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "flame.fill",
                    tint: Color(uiColor: .systemRed),
                    isOn: Binding(
                        get: { env.settings.preferences.burnTabsOnBackground ?? false },
                        set: { value in env.settings.update { $0.burnTabsOnBackground = value } }
                    )
                )

                SettingsToggleRow(
                    title: String(localized: "启动恢复标签", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "arrow.counterclockwise",
                    isOn: Binding(
                        get: { env.settings.preferences.restoreTabsOnLaunch },
                        set: { value in env.settings.update { $0.restoreTabsOnLaunch = value } }
                    ),
                    isDisabled: tabsNotRetained
                )

                SettingsToggleRow(
                    title: String(localized: "后台开新标签", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "rectangle.stack.badge.plus",
                    isOn: Binding(
                        get: { env.settings.preferences.openNewTabsInBackground },
                        set: { value in env.settings.update { $0.openNewTabsInBackground = value } }
                    ),
                    isDisabled: tabsNotRetained
                )

                SettingsToggleRow(
                    title: String(localized: "记录最近关闭", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "clock.arrow.circlepath",
                    isOn: Binding(
                        get: { env.settings.preferences.recentlyClosedKept },
                        set: { env.setRecordsRecentlyClosed($0) }
                    ),
                    isDisabled: tabsNotRetained
                )

                SettingsToggleRow(
                    title: String(localized: "不保留历史", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "eye.slash.fill",
                    tint: Color(uiColor: .systemIndigo),
                    isOn: Binding(
                        get: { historyNotRetained },
                        set: { value in env.settings.update { $0.historyNotRetained = value } }
                    )
                )
            } header: {
                Text("标签与记录")
            }

            // MARK: 历史保留时长
            Section {
                LazyVGrid(columns: threeColumns, spacing: 8) {
                    ForEach(retentionChoices, id: \.1) { title, days in
                        SettingsSelectionChip(
                            title: title,
                            isSelected: env.settings.preferences.historyRetentionDays == days,
                            isDisabled: historyNotRetained
                        ) {
                            env.settings.update { $0.historyRetentionDays = days }
                        }
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("历史保留时长")
            }

            // MARK: 网页与手势
            Section {
                SettingsToggleRow(
                    title: String(localized: "双指缩放", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "arrow.up.left.and.arrow.down.right",
                    isOn: Binding(
                        get: { env.settings.preferences.allowsPinchZoom },
                        set: { value in
                            env.settings.update { $0.forcedZoomEnabled = value }
                            env.tabManager.applyGestureZoomToAllWebViews()
                        }
                    )
                )

                SettingsToggleRow(
                    title: String(localized: "避开状态栏", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "rectangle.topthird.inset.filled",
                    isOn: Binding(
                        get: { env.settings.preferences.topProtectionEnabled },
                        set: { value in env.settings.update { $0.topProtection = value } }
                    )
                )

                SettingsToggleRow(
                    title: String(localized: "下拉刷新", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "arrow.clockwise",
                    isOn: Binding(
                        get: { env.settings.preferences.pullsToRefresh },
                        set: { value in env.settings.update { $0.pullToRefreshEnabled = value } }
                    )
                )
            } header: {
                Text("网页与手势")
            }
        }
        .navigationTitle(
            String(localized: "通用", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        )
        .navigationBarTitleDisplayMode(.inline)
        .settingsList()
    }

    private func layoutMiniIllustration(for mode: InterfaceLayoutMode) -> some View {
        let selected = env.settings.interfaceLayout == mode
        let barColor = selected ? palette.accent : Color(uiColor: .secondaryLabel).opacity(0.45)
        return VStack(spacing: 4) {
            if mode == .pad {
                Capsule().fill(barColor).frame(height: 6).padding(.horizontal, 6)
                Spacer(minLength: 0)
            } else if mode == .phone {
                Spacer(minLength: 0)
                Capsule().fill(barColor).frame(height: 6).padding(.horizontal, 8)
            } else {
                Spacer(minLength: 0)
                Image(systemName: "ipad.and.iphone")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(barColor)
                Spacer(minLength: 0)
            }
        }
        .padding(.vertical, 7)
        .frame(width: 50, height: 42)
        .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
