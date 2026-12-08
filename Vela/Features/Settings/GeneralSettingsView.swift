//
//  GeneralSettingsView.swift
//  Vela
//
//  Visual card-based general settings: 3-card device layout picker, tactile
//  quick toggle tiles for tab & history behavior, pill retention chips, and
//  gesture control cards with minimal prose.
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

    private let twoColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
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
            // MARK: 界面布局 (Visual 3-card device selector)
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
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("界面布局")
            }

            // MARK: 标签页与隐私 (Quick visual toggle cards)
            Section {
                LazyVGrid(columns: twoColumns, spacing: 10) {
                    SettingsQuickToggleCard(
                        title: "不保留标签页",
                        symbol: "1.square.fill",
                        topHex: 0xF97316,
                        bottomHex: 0xEA580C,
                        isOn: tabsNotRetained
                    ) {
                        env.setTabsNotRetained(!tabsNotRetained)
                    }

                    SettingsQuickToggleCard(
                        title: "切后台清空",
                        symbol: "flame.fill",
                        topHex: 0xEF4444,
                        bottomHex: 0xDC2626,
                        isOn: env.settings.preferences.burnTabsOnBackground ?? false
                    ) {
                        let next = !(env.settings.preferences.burnTabsOnBackground ?? false)
                        env.settings.update { $0.burnTabsOnBackground = next }
                    }

                    SettingsQuickToggleCard(
                        title: "启动恢复标签",
                        symbol: "arrow.counterclockwise.circle.fill",
                        topHex: 0x3B82F6,
                        bottomHex: 0x2563EB,
                        isOn: env.settings.preferences.restoreTabsOnLaunch,
                        isDisabled: tabsNotRetained
                    ) {
                        let next = !env.settings.preferences.restoreTabsOnLaunch
                        env.settings.update { $0.restoreTabsOnLaunch = next }
                    }

                    SettingsQuickToggleCard(
                        title: "后台开新标签",
                        symbol: "rectangle.stack.badge.plus",
                        topHex: 0x0EA5E9,
                        bottomHex: 0x0284C7,
                        isOn: env.settings.preferences.openNewTabsInBackground,
                        isDisabled: tabsNotRetained
                    ) {
                        let next = !env.settings.preferences.openNewTabsInBackground
                        env.settings.update { $0.openNewTabsInBackground = next }
                    }

                    SettingsQuickToggleCard(
                        title: "记录最近关闭",
                        symbol: "clock.arrow.circlepath",
                        topHex: 0x8B5CF6,
                        bottomHex: 0x7C3AED,
                        isOn: env.settings.preferences.recentlyClosedKept,
                        isDisabled: tabsNotRetained
                    ) {
                        env.setRecordsRecentlyClosed(!env.settings.preferences.recentlyClosedKept)
                    }

                    SettingsQuickToggleCard(
                        title: "不保留历史",
                        symbol: "eye.slash.fill",
                        topHex: 0xEC4899,
                        bottomHex: 0xDB2777,
                        isOn: historyNotRetained
                    ) {
                        env.settings.update { $0.historyNotRetained = !historyNotRetained }
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("标签与记录")
            }

            // MARK: 历史保留时长 (Visual selectable chips)
            Section {
                LazyVGrid(columns: threeColumns, spacing: 8) {
                    ForEach(Self.retentionChoices, id: \.1) { title, days in
                        let selected = env.settings.preferences.historyRetentionDays == days
                        Button {
                            BrowserHaptics.selection()
                            env.settings.update { $0.historyRetentionDays = days }
                        } label: {
                            Text(title)
                                .font(.system(size: 13, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? .white : palette.primaryText)
                                .frame(maxWidth: .infinity, minHeight: 38)
                                .background(
                                    selected
                                        ? AnyShapeStyle(palette.accent)
                                        : AnyShapeStyle(Color(uiColor: .secondarySystemGroupedBackground)),
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                )
                                .overlay {
                                    if !selected {
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(palette.cardStroke, lineWidth: 0.75)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .disabled(historyNotRetained)
                        .opacity(historyNotRetained ? 0.45 : 1)
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("历史保留时长")
            }

            // MARK: 网页与手势 (3-column visual toggle cards)
            Section {
                LazyVGrid(columns: threeColumns, spacing: 10) {
                    SettingsQuickToggleCard(
                        title: "双指缩放",
                        symbol: "arrow.up.left.and.arrow.down.right",
                        topHex: 0x10B981,
                        bottomHex: 0x059669,
                        isOn: env.settings.preferences.allowsPinchZoom
                    ) {
                        let next = !env.settings.preferences.allowsPinchZoom
                        env.settings.update { $0.forcedZoomEnabled = next }
                        env.tabManager.applyGestureZoomToAllWebViews()
                    }

                    SettingsQuickToggleCard(
                        title: "避开状态栏",
                        symbol: "rectangle.topthird.inset.filled",
                        topHex: 0x6366F1,
                        bottomHex: 0x4F46E5,
                        isOn: env.settings.preferences.topProtectionEnabled
                    ) {
                        let next = !env.settings.preferences.topProtectionEnabled
                        env.settings.update { $0.topProtection = next }
                    }

                    SettingsQuickToggleCard(
                        title: "下拉刷新",
                        symbol: "arrow.clockwise",
                        topHex: 0x06B6D4,
                        bottomHex: 0x0891B2,
                        isOn: env.settings.preferences.pullsToRefresh
                    ) {
                        let next = !env.settings.preferences.pullsToRefresh
                        env.settings.update { $0.pullToRefreshEnabled = next }
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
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
        let barColor = selected ? palette.accent : palette.secondaryText.opacity(0.45)
        return VStack(spacing: 4) {
            if mode == .pad {
                Capsule().fill(barColor).frame(height: 6).padding(.horizontal, 6)
                Spacer(minLength: 0)
            } else if mode == .phone {
                Spacer(minLength: 0)
                Capsule().fill(barColor).frame(height: 6).padding(.horizontal, 8)
            } else {
                Spacer(minLength: 0)
                Image(systemName: "sparkles")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(barColor)
                Spacer(minLength: 0)
            }
        }
        .padding(.vertical, 7)
        .frame(width: 48, height: 42)
        .background(palette.controlFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(selected ? palette.accent.opacity(0.45) : palette.cardStroke, lineWidth: 0.75)
        }
    }
}
