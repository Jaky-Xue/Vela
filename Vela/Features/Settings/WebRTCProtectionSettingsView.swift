//
//  WebRTCProtectionSettingsView.swift
//  Vela
//
//  Native iOS WebRTC leak-protection settings: native master toggle row and
//  clean 2x2 policy selection cards.
//

import SwiftUI
import UIKit

struct WebRTCProtectionSettingsView: View {
    @Environment(AppEnvironment.self) private var env

    private var selection: WebRTCProtectionMode { env.settings.webRTCProtectionSelection }
    private var isEnabled: Bool { env.settings.webRTCProtectionEnabled }

    private let twoColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        List {
            Section {
                SettingsToggleRow(
                    title: "WebRTC 泄露防护",
                    subtitle: "限制网页通过 WebRTC 探测本地或真实 IP",
                    symbol: "network.badge.shield.half.filled",
                    tint: Color(uiColor: .systemTeal),
                    isOn: Binding(
                        get: { isEnabled },
                        set: { applyEnabled($0) }
                    )
                )
            }

            Section {
                LazyVGrid(columns: twoColumns, spacing: 10) {
                    ForEach(WebRTCProtectionMode.allCases) { option in
                        let colors = palettePair(for: option)
                        SettingsChoiceCard(
                            title: option.displayName,
                            symbol: option.symbolName,
                            topHex: colors.top,
                            bottomHex: colors.bottom,
                            isSelected: isEnabled && option == selection
                        ) {
                            apply(option)
                        }
                    }
                }
                .opacity(isEnabled ? 1 : 0.48)
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("防护模式")
            } footer: {
                Text(isEnabled ? selection.summary : "WebRTC 防护已关闭，网页可使用默认的点对点连接与地址探测能力。")
                    .font(.footnote)
                    .foregroundStyle(Color(uiColor: .secondaryLabel))
            }
        }
        .navigationTitle("WebRTC 泄露防护")
        .navigationBarTitleDisplayMode(.inline)
        .settingsList()
    }

    private func palettePair(for option: WebRTCProtectionMode) -> (top: UInt32, bottom: UInt32) {
        switch option {
        case .allow: return (0x94A3B8, 0x64748B)
        case .balanced: return (0x3B82F6, 0x2563EB)
        case .strict: return (0xF59E0B, 0xD97706)
        case .blocked: return (0xEF4444, 0xDC2626)
        }
    }

    private func applyEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        env.settings.webRTCProtectionEnabled = enabled
        reloadActiveTab()
    }

    private func apply(_ option: WebRTCProtectionMode) {
        guard option != selection || !isEnabled else { return }
        env.settings.webRTCProtectionSelection = option
        reloadActiveTab()
    }

    private func reloadActiveTab() {
        guard let tab = env.tabManager.activeTab, !tab.isHome else { return }
        _ = env.tabManager.reload(tab: tab)
    }
}
