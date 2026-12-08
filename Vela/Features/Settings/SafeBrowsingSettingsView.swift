//
//  SafeBrowsingSettingsView.swift
//  Vela
//
//  Visual shield-card selector for Tracking Protection and HTTPS-First mode.
//

import SwiftUI
import UIKit

struct SafeBrowsingSettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette

    private var level: TrackingProtectionLevel {
        env.settings.preferences.webSecurity.trackingProtection
    }

    var body: some View {
        List {
            // MARK: 跟踪保护 (3-column visual shield cards)
            Section {
                VStack(spacing: 12) {
                    HStack(spacing: 10) {
                        ForEach(TrackingProtectionLevel.allCases) { option in
                            let palettePair = colors(for: option)
                            SettingsChoiceCard(
                                title: option.displayName,
                                symbol: symbol(for: option),
                                topHex: palettePair.top,
                                bottomHex: palettePair.bottom,
                                isSelected: option == level
                            ) {
                                apply(option)
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        SettingsStatusCapsule(
                            text: statusBadgeText,
                            color: statusBadgeColor,
                            symbol: level == .off ? "shield.slash" : "checkmark.shield.fill"
                        )
                        Spacer(minLength: 0)
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("跟踪保护")
            }

            // MARK: 安全连接 (Tactile quick toggle card)
            Section {
                let httpsFirst = env.settings.preferences.webSecurity.httpsFirstNavigation
                SettingsQuickToggleCard(
                    title: "HTTPS 优先",
                    symbol: "lock.shield.fill",
                    topHex: 0x22C55E,
                    bottomHex: 0x16A34A,
                    isOn: httpsFirst
                ) {
                    env.settings.update { $0.webSecurity.httpsFirstNavigation = !httpsFirst }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("安全连接")
            }
        }
        .navigationTitle("安全浏览")
        .navigationBarTitleDisplayMode(.inline)
        .settingsList()
    }

    private func symbol(for option: TrackingProtectionLevel) -> String {
        switch option {
        case .off: return "shield.slash"
        case .standard: return "shield.lefthalf.filled"
        case .strict: return "checkmark.shield.fill"
        }
    }

    private func colors(for option: TrackingProtectionLevel) -> (top: UInt32, bottom: UInt32) {
        switch option {
        case .off: return (0x94A3B8, 0x64748B)
        case .standard: return (0x3B82F6, 0x2563EB)
        case .strict: return (0x10B981, 0x059669)
        }
    }

    private var statusBadgeText: String {
        let blocker = env.services.contentBlocker
        if blocker.trackingError != nil { return "规则异常" }
        guard level != .off else { return "仅系统防跟踪" }
        guard blocker.trackingLevelInForce == level else { return "规则准备中…" }
        return "已防护 \(blocker.trackingRuleCount) 项跟踪服务"
    }

    private var statusBadgeColor: Color {
        let blocker = env.services.contentBlocker
        if blocker.trackingError != nil { return Color(velaHex: 0xDC2626) }
        if level == .off { return palette.secondaryText }
        return Color(velaHex: 0x16A34A)
    }

    private func apply(_ option: TrackingProtectionLevel) {
        guard option != level else { return }
        env.services.contentBlocker.setTrackingProtection(option)
        Task { @MainActor in
            for _ in 0..<40 {
                if env.services.contentBlocker.trackingLevelInForce == option
                    || env.services.contentBlocker.trackingError != nil { break }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            guard let tab = env.tabManager.activeTab, !tab.isHome else { return }
            _ = env.tabManager.reload(tab: tab)
        }
    }
}
