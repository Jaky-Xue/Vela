//
//  SafeBrowsingSettingsView.swift
//  Vela
//
//  Native iOS Safe Browsing settings: clean 3-card Tracking Protection picker
//  with quiet footer status, plus a native grouped HTTPS-First toggle row.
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
            // MARK: 跟踪保护
            Section {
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
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("跟踪保护")
            } footer: {
                Label(statusBadgeText, systemImage: level == .off ? "shield.slash" : "checkmark.shield.fill")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(statusBadgeColor)
                    .padding(.top, 2)
            }

            // MARK: 安全连接
            Section {
                SettingsToggleRow(
                    title: String(localized: "HTTPS 优先", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "lock.shield.fill",
                    tint: Color(uiColor: .systemGreen),
                    isOn: Binding(
                        get: { env.settings.preferences.webSecurity.httpsFirstNavigation },
                        set: { value in env.settings.update { $0.webSecurity.httpsFirstNavigation = value } }
                    )
                )

                SettingsToggleRow(
                    title: String(localized: "发送「请勿跟踪」", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "hand.raised.shield.fill",
                    tint: Color(uiColor: .systemIndigo),
                    isOn: Binding(
                        get: { env.settings.preferences.webSecurity.sendDoNotTrack },
                        set: { value in env.settings.update { $0.webSecurity.sendDoNotTrack = value } }
                    )
                )

                SettingsToggleRow(
                    title: String(localized: "拒绝无效证书", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "checkmark.seal.fill",
                    tint: Color(uiColor: .systemOrange),
                    isOn: Binding(
                        get: { env.settings.preferences.webSecurity.refuseInvalidCertificates },
                        set: { value in env.settings.update { $0.webSecurity.refuseInvalidCertificates = value } }
                    )
                )

                NavigationLink {
                    SecureDnsSettingsView()
                } label: {
                    HStack(spacing: 12) {
                        SettingsRowIcon(destination: .secureDns, filled: true)
                        Text("安全 DNS")
                            .font(.body)
                            .foregroundStyle(palette.primaryText)
                        Spacer(minLength: 8)
                        HStack(spacing: 6) {
                            if env.secureDns.isEnabled {
                                SettingsStatusDot(color: Color(uiColor: .systemGreen))
                            }
                            Text(env.secureDns.statusDetail)
                                .font(.subheadline)
                                .foregroundStyle(Color(uiColor: .secondaryLabel))
                                .lineLimit(1)
                        }
                    }
                }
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
        guard level != .off else { return "当前仅启用系统默认防跟踪" }
        guard blocker.trackingLevelInForce == level else { return "规则准备中…" }
        return "已防护 \(blocker.trackingRuleCount) 项跟踪服务"
    }

    private var statusBadgeColor: Color {
        let blocker = env.services.contentBlocker
        if blocker.trackingError != nil { return Color(uiColor: .systemRed) }
        if level == .off { return Color(uiColor: .secondaryLabel) }
        return Color(uiColor: .systemGreen)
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
