//
//  SafeBrowsingSettingsView.swift
//  Vela
//
//  安全浏览: 跟踪保护 and HTTPS 优先.
//  The shared option row pairs protection summaries with a visible selection mark.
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
                        OptionCardRow(title: option.displayName, subtitle: option.detail,
                                      symbol: symbol(for: option), isSelected: option == level)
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
                Text("优先以 HTTPS 打开公共网站。局域网、localhost 和 IP 地址不受影响。")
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
