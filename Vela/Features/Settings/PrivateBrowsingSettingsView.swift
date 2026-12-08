//
//  PrivateBrowsingSettingsView.swift
//  Vela
//
//  Visual card layout for Private Browsing lock and thumbnail blur protections.
//

import SwiftUI
import UIKit

struct PrivateBrowsingSettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette
    @State private var lockError: String?

    private let twoColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    private var isPrivateOn: Bool {
        env.settings.preferences.privateBrowsingMode ?? false
    }

    var body: some View {
        List {
            // MARK: Status Hero Card
            Section {
                HStack(spacing: 14) {
                    VibrantIconBadge(
                        symbolName: "eyeglasses",
                        topHex: 0x8B5CF6,
                        bottomHex: 0x5B21B6,
                        size: 52,
                        symbolSize: 24,
                        cornerRadius: 15
                    )

                    VStack(alignment: .leading, spacing: 6) {
                        Text("无痕隐私保护")
                            .font(.headline)
                            .foregroundStyle(palette.primaryText)

                        HStack(spacing: 6) {
                            SettingsStatusCapsule(
                                text: isPrivateOn ? "无痕开启" : "普通模式",
                                color: isPrivateOn ? Color(velaHex: 0x7C3AED) : palette.secondaryText
                            )
                            SettingsStatusCapsule(
                                text: env.requiresPrivateAuthentication ? "已锁定" : "已验证",
                                color: env.requiresPrivateAuthentication ? Color(velaHex: 0xD97706) : Color(velaHex: 0x16A34A),
                                symbol: env.requiresPrivateAuthentication ? "lock.fill" : "checkmark"
                            )
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 6)
            }

            // MARK: 2-Column Tactile Protection Cards
            Section {
                LazyVGrid(columns: twoColumns, spacing: 10) {
                    SettingsQuickToggleCard(
                        title: "验证身份锁定",
                        symbol: "faceid",
                        topHex: 0x6366F1,
                        bottomHex: 0x4F46E5,
                        isOn: env.settings.preferences.lockPrivateTabs
                    ) {
                        toggleLock()
                    }

                    SettingsQuickToggleCard(
                        title: "模糊标签预览",
                        symbol: "eye.slash.fill",
                        topHex: 0xEC4899,
                        bottomHex: 0xDB2777,
                        isOn: env.settings.preferences.blurPrivateTabPreviews
                    ) {
                        toggleBlur()
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("安全选项")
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

    private func toggleLock() {
        let next = !env.settings.preferences.lockPrivateTabs
        guard !next, env.settings.preferences.lockPrivateTabs else {
            env.settings.update { $0.lockPrivateTabs = next }
            return
        }
        Task { @MainActor in
            switch await env.requestPrivateAccess(reason: "关闭无痕验证") {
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

    private func toggleBlur() {
        let next = !env.settings.preferences.blurPrivateTabPreviews
        guard !next, env.settings.preferences.blurPrivateTabPreviews else {
            env.settings.update { $0.blurPrivateTabPreviews = next }
            return
        }
        Task { @MainActor in
            switch await env.verifyDeviceOwner(reason: "关闭无痕预览模糊") {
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
