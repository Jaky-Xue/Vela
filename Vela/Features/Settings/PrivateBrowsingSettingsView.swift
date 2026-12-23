//
//  PrivateBrowsingSettingsView.swift
//  Vela
//
//  Native iOS Private Browsing settings: clean status summary row and grouped
//  native toggles for biometric lock and tab thumbnail blur.
//

import SwiftUI
import UIKit

struct PrivateBrowsingSettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette
    @State private var lockError: String?

    private var isPrivateOn: Bool {
        env.settings.preferences.privateBrowsingMode ?? false
    }

    private var statusSummary: String {
        let modeText = isPrivateOn ? "无痕浏览开启中" : "当前为普通浏览"
        let lockText = env.requiresPrivateAuthentication ? "已锁定" : "已验证"
        return "\(modeText) · \(lockText)"
    }

    var body: some View {
        List {
            // MARK: Status Summary
            Section {
                HStack(spacing: 14) {
                    VibrantIconBadge(
                        symbolName: "eyeglasses",
                        topHex: 0x7C3AED,
                        bottomHex: 0x5B21B6,
                        size: 44,
                        symbolSize: 20,
                        cornerRadius: 11
                    )

                    VStack(alignment: .leading, spacing: 3) {
                        Text("无痕隐私保护")
                            .font(.headline)
                            .foregroundStyle(palette.primaryText)

                        Text(statusSummary)
                            .font(.footnote)
                            .foregroundStyle(Color(uiColor: .secondaryLabel))
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 4)
            }

            // MARK: Protection Toggles
            Section {
                SettingsToggleRow(
                    title: String(localized: "面容或密码锁定", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "faceid",
                    tint: Color(uiColor: .systemIndigo),
                    isOn: Binding(
                        get: { env.settings.preferences.lockPrivateTabs },
                        set: { next in setLock(next) }
                    )
                )

                SettingsToggleRow(
                    title: String(localized: "模糊标签预览", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "eye.slash.fill",
                    tint: Color(uiColor: .systemPurple),
                    isOn: Binding(
                        get: { env.settings.preferences.blurPrivateTabPreviews },
                        set: { next in setBlur(next) }
                    )
                )
            } header: {
                Text("安全选项")
            }

            // MARK: Userscripts in Private Mode
            Section {
                SettingsToggleRow(
                    title: String(localized: "无痕模式启用脚本", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "chevron.left.forwardslash.chevron.right",
                    tint: Color(uiColor: .systemTeal),
                    isOn: Binding(
                        get: { env.settings.preferences.allowsUserScriptsInPrivateMode },
                        set: { next in
                            env.settings.update { $0.allowUserScriptsInPrivateMode = next }
                            if let activeTab = env.tabManager.activeTab,
                               activeTab.privacyMode == .private,
                               !activeTab.isHome {
                                _ = env.tabManager.reload(tab: activeTab)
                            }
                        }
                    )
                )
            } header: {
                Text("用户脚本")
            } footer: {
                if env.settings.preferences.userScriptsEnabled {
                    Text("开启后，无痕标签页可运行已启用的用户脚本。脚本可读取普通模式配置，无痕内的写入仅保存在内存中，退出无痕后自动清除。")
                } else {
                    Text("全局「用户脚本」当前已关闭；开启全局用户脚本后此选项才会生效。")
                }
            }
        }
        .navigationTitle("无痕模式")
        .navigationBarTitleDisplayMode(.inline)
        .settingsList()
        .alert(
            "无法完成验证",
            isPresented: Binding(
                get: { lockError != nil },
                set: { if !$0 { lockError = nil } }
            ),
            presenting: lockError
        ) { _ in
            Button("好", role: .cancel) { lockError = nil }
        } message: { message in
            Text(message)
        }
    }

    private func setLock(_ next: Bool) {
        guard !next, env.settings.preferences.lockPrivateTabs else {
            env.settings.update { $0.lockPrivateTabs = next }
            return
        }
        Task { @MainActor in
            switch await env.requestPrivateAccess(reason: String(localized: "关闭无痕验证", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)) {
            case .granted:
                env.settings.update { $0.lockPrivateTabs = false }
                env.lockPrivateAccess()
            case .cancelled:
                break
            case .unavailable:
                lockError = "此设备未设置密码或面容 ID / 触控 ID，无法关闭验证。"
            case .failed:
                lockError = "验证未通过，验证仍然开启。"
            }
        }
    }

    private func setBlur(_ next: Bool) {
        guard !next, env.settings.preferences.blurPrivateTabPreviews else {
            env.settings.update { $0.blurPrivateTabPreviews = next }
            return
        }
        Task { @MainActor in
            switch await env.verifyDeviceOwner(reason: String(localized: "关闭无痕预览模糊", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)) {
            case .granted:
                env.settings.update { $0.blurPrivateTabPreviews = false }
            case .cancelled:
                break
            case .unavailable:
                lockError = "此设备未设置密码或面容 ID / 触控 ID，无法关闭模糊。"
            case .failed:
                lockError = "验证未通过，预览模糊仍然开启。"
            }
        }
    }
}
