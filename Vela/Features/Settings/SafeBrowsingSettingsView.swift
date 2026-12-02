//
//  SafeBrowsingSettingsView.swift
//  Vela
//
//  安全浏览: 跟踪保护 and HTTPS 优先.
//
//  Both settings existed in the preferences document long before anything
//  enforced them. This screen is where they became real, so each option says
//  what it actually does — including what WebKit already does on its own and
//  what the browser cannot change — rather than promising a protection the
//  platform does not offer to a third-party browser.
//

import SwiftUI

struct SafeBrowsingSettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette

    private var level: TrackingProtectionLevel {
        env.settings.preferences.webSecurity.trackingProtection
    }

    var body: some View {
        List {
            Section {
                ForEach(TrackingProtectionLevel.allCases) { option in
                    Button {
                        apply(option)
                    } label: {
                        optionRow(option)
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text("跟踪保护")
            } footer: {
                Text(trackingStatus)
            }

            Section {
                Toggle("HTTPS 优先", isOn: Binding(
                    get: { env.settings.preferences.webSecurity.httpsFirstNavigation },
                    set: { value in
                        env.settings.update { $0.webSecurity.httpsFirstNavigation = value }
                    }
                ))
            } header: {
                Text("安全连接")
            } footer: {
                Text("打开 http:// 开头的公共网址时，先尝试加密的 https:// 版本；对方不支持时自动回到原地址，本次启动内不再尝试该网站。localhost、局域网地址和 IP 地址不受影响。")
            }

            Section {
                Label {
                    Text("在网页的「网页工具 ▸ 连接与证书」里可以查看当前网站的连接是否加密，以及证书由谁签发。")
                        .font(.footnote)
                        .foregroundStyle(palette.secondaryText)
                } icon: {
                    Image(systemName: "lock.doc")
                        .foregroundStyle(palette.accent)
                }
            }
        }
        .navigationTitle("安全浏览")
        .navigationBarTitleDisplayMode(.inline)
        .settingsList()
    }

    private func optionRow(_ option: TrackingProtectionLevel) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol(for: option))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(option == level ? palette.onAccent : palette.accent)
                .frame(width: 34, height: 34)
                .background(
                    option == level ? palette.accent : palette.accent.opacity(0.13),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                )

            VStack(alignment: .leading, spacing: 3) {
                Text(option.displayName)
                    .foregroundStyle(palette.primaryText)
                Text(option.detail)
                    .font(.caption2)
                    .foregroundStyle(palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 6)

            if option == level {
                Image(systemName: "checkmark")
                    .foregroundStyle(palette.accent)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    private func symbol(for option: TrackingProtectionLevel) -> String {
        switch option {
        case .off: return "shield.slash"
        case .standard: return "shield.lefthalf.filled"
        case .strict: return "checkmark.shield.fill"
        }
    }

    private var trackingStatus: String {
        let blocker = env.services.contentBlocker
        if let error = blocker.trackingError {
            return "规则未能生效：\(error)"
        }
        guard level != .off else {
            return "跟踪保护只拦截第三方加载，网站自己的内容不受影响。在网站的「站点放行」里放行后，该网站也不再应用跟踪保护。"
        }
        guard blocker.trackingLevelInForce == level else { return "正在准备规则…" }
        return "已对 \(blocker.trackingRuleCount) 个跟踪服务启用拦截。只拦截第三方加载，网站自己的内容不受影响；在网站的「站点放行」里放行后，该网站也不再应用跟踪保护。"
    }

    private func apply(_ option: TrackingProtectionLevel) {
        guard option != level else { return }
        env.services.contentBlocker.setTrackingProtection(option)
        // A rule list only affects requests made after it is attached; the
        // page on screen is reloaded once the new list lands.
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
