//
//  WebRTCProtectionSettingsView.swift
//  Vela
//
//  Visual card selector for WebRTC leak-protection policy.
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
                SettingsQuickToggleCard(
                    title: "WebRTC 泄露防护",
                    symbol: "network.badge.shield.half.filled",
                    topHex: 0x0EA5E9,
                    bottomHex: 0x0284C7,
                    isOn: isEnabled
                ) {
                    applyEnabled(!isEnabled)
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("防护开关")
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
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("防护模式")
            }
        }
        .navigationTitle("WebRTC 泄露防护")
        .navigationBarTitleDisplayMode(.inline)
        .settingsList()
    }

    private func palettePair(for option: WebRTCProtectionMode) -> (top: UInt32, bottom: UInt32) {
        switch option {
        case .allow: return (0x94A3B8, 0x64748B)
        case .protectLocalIP: return (0x3B82F6, 0x2563EB)
        case .relayOnly: return (0xF59E0B, 0xD97706)
        case .disable: return (0xEF4444, 0xDC2626)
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
