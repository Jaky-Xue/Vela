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

    private static let retentionChoices: [(String, Int)] = [
        ("不清理", 0),
        ("7 天", 7),
        ("30 天", 30),
        ("90 天", 90),
        ("180 天", 180),
        ("1 年", 365)
    ]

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
        List {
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
            } footer: {
                Text(env.settings.interfaceLayout.detail)
            }

            // MARK: 标签与记录
            Section {
                SettingsToggleRow(
                    title: "不保留标签页",
                    subtitle: "仅保留当前页面，不持久化标签列表",
                    symbol: "1.square.fill",
                    tint: Color(uiColor: .systemOrange),
                    isOn: Binding(
                        get: { tabsNotRetained },
                        set: { env.setTabsNotRetained($0) }
                    )
                )

                SettingsToggleRow(
                    title: "切后台清空",
                    subtitle: "返回主屏幕或切换应用时自动清空标签",
                    symbol: "flame.fill",
                    tint: Color(uiColor: .systemRed),
                    isOn: Binding(
                        get: { env.settings.preferences.burnTabsOnBackground ?? false },
                        set: { value in env.settings.update { $0.burnTabsOnBackground = value } }
                    )
                )

                SettingsToggleRow(
                    title: "启动恢复标签",
                    subtitle: "下次打开时继续上次的浏览标签",
                    symbol: "arrow.counterclockwise",
                    isOn: Binding(
                        get: { env.settings.preferences.restoreTabsOnLaunch },
                        set: { value in env.settings.update { $0.restoreTabsOnLaunch = value } }
                    ),
                    isDisabled: tabsNotRetained
                )

                SettingsToggleRow(
                    title: "后台开新标签",
                    subtitle: "新标签在后台打开，不打断当前阅读",
                    symbol: "rectangle.stack.badge.plus",
                    isOn: Binding(
                        get: { env.settings.preferences.openNewTabsInBackground },
                        set: { value in env.settings.update { $0.openNewTabsInBackground = value } }
                    ),
                    isDisabled: tabsNotRetained
                )

                SettingsToggleRow(
                    title: "记录最近关闭",
                    subtitle: "保留关闭历史以便随时恢复误关标签",
                    symbol: "clock.arrow.circlepath",
                    isOn: Binding(
                        get: { env.settings.preferences.recentlyClosedKept },
                        set: { env.setRecordsRecentlyClosed($0) }
                    ),
                    isDisabled: tabsNotRetained
                )

                SettingsToggleRow(
                    title: "不保留历史",
                    subtitle: "浏览与搜索记录不再写入本地历史",
                    symbol: "eye.slash.fill",
                    tint: Color(uiColor: .systemIndigo),
                    isOn: Binding(
                        get: { historyNotRetained },
                        set: { value in env.settings.update { $0.historyNotRetained = value } }
                    )
                )
            } header: {
                Text("标签与记录")
            } footer: {
                if tabsNotRetained {
                    Text("已开启「不保留标签页」，启动恢复、后台新标签与最近关闭记录将暂时停用。")
                }
            }

            // MARK: 历史保留时长
            Section {
                LazyVGrid(columns: threeColumns, spacing: 8) {
                    ForEach(Self.retentionChoices, id: \.1) { title, days in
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
            } footer: {
                Text(historyNotRetained ? "已开启「不保留历史」，当前不会写入新的浏览记录。" : "超过保留时长的本地历史将在启动时自动清理。")
            }

            // MARK: 网页与手势
            Section {
                SettingsToggleRow(
                    title: "双指缩放",
                    subtitle: "允许在所有网页上自由双指缩放",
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
                    title: "避开状态栏",
                    subtitle: "防止网页顶部元素与系统状态栏重叠",
                    symbol: "rectangle.topthird.inset.filled",
                    isOn: Binding(
                        get: { env.settings.preferences.topProtectionEnabled },
                        set: { value in env.settings.update { $0.topProtection = value } }
                    )
                )

                SettingsToggleRow(
                    title: "下拉刷新",
                    subtitle: "在页面顶部下拉重新加载当前网页",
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
        .navigationTitle("通用")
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
