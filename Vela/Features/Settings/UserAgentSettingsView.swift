//
//  UserAgentSettingsView.swift
//  Vela
//
//  The 网页标识 screen: the string pages read, and the layout it brings.
//
//  The identifier is the whole answer. A desktop string lays the document out
//  as a desktop one, a mobile string as a mobile one, and the automatic preset
//  follows the device — there is no separate layout switch to fall out of step
//  with the string. Per-site answers are listed on this screen too, because
//  they are per-site identifiers, not a second display setting.
//

import SwiftUI
import UIKit
import WebKit

// MARK: - User agent

struct UserAgentSettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette

    /// Flips on when the copy button is pressed, off again shortly after —
    /// the button's own confirmation.
    @State private var didCopyIdentity = false
    @State private var observedIdentifier: String?
    @State private var confirmsClearingSites = false

    /// The preset currently in force: the match for the stored custom string,
    /// or the default when none is stored. A stored string that matches no
    /// preset was typed by hand and is reported as such.
    private var selectedPreset: BrowserUserAgentPreset? {
        // The same resolution the tab uses, so a string an earlier build
        // stored for a system preset shows as that preset rather than as
        // 自定义 — it is not an override, and it is no longer sent verbatim.
        let stored = env.settings.preferences.customUserAgent
        let preset = BrowserUserAgentPreset.matching(stored)
        if preset?.id == "safari-ipad" {
            return BrowserUserAgentPreset.all.first { $0.id == "safari-iphone" }
        }
        return preset
    }

    private var currentIdentity: BrowserWebIdentity {
        if let tab = env.tabManager.activeTab {
            return env.webCoordinator.webIdentity(for: tab)
        }
        return BrowserUserAgent.identity(
            custom: env.settings.preferences.customUserAgent,
            prefersDesktop: false
        )
    }

    private var identifierReadKey: String {
        let tab = env.tabManager.activeTab
        return "\(tab?.id ?? "")|\(tab?.url ?? "")|\(tab?.isLoading ?? false)|\(currentIdentity.isDesktop)|\(currentIdentity.customUserAgent ?? "")"
    }

    private var effectiveOutgoingIdentifier: String? {
        currentIdentity.customUserAgent ?? observedIdentifier
    }

    private var systemIdentityLabel: String {
        if currentIdentity.usesRecommendedContentMode { return "系统自动" }
        return currentIdentity.isDesktop ? "系统桌面版" : "系统手机版"
    }

    var body: some View {
        List {
            Section {
                presetRow(BrowserUserAgentPreset.all[0])
            } header: {
                Text("自动")
            }

            Section("移动端网页") {
                ForEach(BrowserUserAgentPreset.all.filter {
                    !$0.isDesktop && $0.id != BrowserUserAgentPreset.all[0].id && $0.id != "safari-ipad"
                }) { preset in
                    presetRow(preset)
                }
            }

            Section("桌面端网页") {
                ForEach(BrowserUserAgentPreset.all.filter { $0.isDesktop }) { preset in
                    presetRow(preset)
                }
            }

            Section {
                DisclosureGroup("编辑标识") {
                TextField("粘贴完整 User-Agent", text: Binding(
                    get: { env.settings.preferences.customUserAgent },
                    set: { value in
                        env.settings.update { $0.customUserAgent = value }
                        apply(reload: false)
                    }
                ), axis: .vertical)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.system(size: 13, design: .monospaced))
                .lineLimit(3...6)

                Button {
                    // The per-site choices live in their own section and are
                    // left where the user put them.
                    env.settings.update { $0.customUserAgent = "" }
                    apply(reload: true)
                } label: {
                    SettingsActionLabel(title: String(localized: "恢复默认", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), systemImage: "arrow.counterclockwise")
                }
                }
            } header: {
                Text("自定义标识")
            }

            Section {
                SettingsToggleRow(
                    title: String(localized: "桌面宽度排版", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: "macwindow",
                    tint: Color(uiColor: .systemOrange),
                    isOn: Binding(
                        get: { env.settings.preferences.desktopViewportEnabled ?? false },
                        set: { value in
                            env.settings.update { $0.desktopViewportEnabled = value }
                            apply(reload: true)
                        }
                    )
                )
            } header: {
                Text("桌面排版")
            }

            Section {
                if env.settings.siteDisplay.modes.isEmpty {
                    Text("没有单独的网站设置。")
                        .font(.footnote)
                        .foregroundStyle(palette.secondaryText)
                } else {
                    ForEach(env.settings.siteDisplay.sortedHosts) { entry in
                        HStack {
                            Text(entry.host)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 8)
                            Text(entry.mode.title)
                                .foregroundStyle(palette.secondaryText)
                        }
                        .font(.footnote)
                    }
                    .onDelete { offsets in
                        let current = env.settings.siteDisplay.sortedHosts
                        let removing = offsets.compactMap { index in
                            current.indices.contains(index) ? current[index].host : nil
                        }
                        for host in removing {
                            env.settings.setSiteDisplayMode(nil, forPageHost: host)
                        }
                        apply(reload: true)
                    }

                    Button(role: .destructive) {
                        confirmsClearingSites = true
                    } label: {
                        SettingsActionLabel(title: String(localized: "清除所有站点设置", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), systemImage: "trash", isDestructive: true)
                    }
                }
            } header: {
                Text("按站点")
            }

            Section {
                Text(effectiveOutgoingIdentifier ?? systemIdentityLabel)
                    .font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
                    .foregroundStyle(palette.primaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)

                SettingsSolidButton(
                    title: didCopyIdentity ? String(localized: "已复制标识", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "复制当前标识", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    symbol: didCopyIdentity ? "checkmark" : "doc.on.doc",
                    tone: didCopyIdentity ? .success : .tinted,
                    compact: true
                ) {
                    guard let effectiveOutgoingIdentifier else { return }
                    UIPasteboard.general.string = effectiveOutgoingIdentifier
                    didCopyIdentity = true
                    Task {
                        try? await Task.sleep(nanoseconds: 1_600_000_000)
                        didCopyIdentity = false
                    }
                }
                .disabled(effectiveOutgoingIdentifier == nil)
                .opacity(effectiveOutgoingIdentifier == nil ? 0.45 : 1)
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
            } header: {
                Text("当前标识")
            }

        }
        .task(id: identifierReadKey) {
            observedIdentifier = nil
            guard currentIdentity.customUserAgent == nil,
                  let tab = env.tabManager.activeTab, !tab.isHome, !tab.isLoading,
                  let webView = env.tabManager.webView(for: tab.id) else { return }
            let value = try? await webView.evaluateJavaScript("navigator.userAgent")
            guard !Task.isCancelled else { return }
            observedIdentifier = value as? String
        }
        .navigationTitle("网页标识")
        .navigationBarTitleDisplayMode(.inline)
        .settingsList()
        .alert("清除所有站点设置？", isPresented: $confirmsClearingSites) {
            Button("取消", role: .cancel) {}
            Button("清除", role: .destructive) {
                env.settings.clearSiteDisplayModes()
                apply(reload: true)
            }
        } message: {
            Text("所有网站将恢复为自动选择网页标识。")
        }
    }

    /// One preset row with the reference screen's radio affordance: an empty
    /// ring for the choices not taken, a filled check for the one in force —
    /// and, under the title, what the identifier claims, so a choice can be
    /// read before it is taken rather than only after.
    private func presetRow(_ preset: BrowserUserAgentPreset) -> some View {
        let isSelected = selectedPreset?.id == preset.id
        return Button {
            BrowserHaptics.selection()
            // The preset carries its own layout: choosing a desktop string
            // lays the page out as a desktop document.
            env.settings.update { $0.customUserAgent = preset.userAgent ?? "" }
            apply(reload: true)
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(preset.title)
                        .font(.body.weight(isSelected ? .semibold : .regular))
                        .foregroundStyle(palette.primaryText)
                    Text(preset.claimedSummary)
                        .font(.footnote)
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(isSelected ? palette.accent : Color(uiColor: .tertiaryLabel))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// Pushes the identifier onto every open tab, and reloads the active one when
    /// the change should be visible at once.
    ///
    /// A `User-Agent` only takes effect on the next request, so without this the
    /// screen would save a value that nothing reads until the user happened to
    /// navigate again — which is exactly how it behaved before.
    private func apply(reload: Bool) {
        env.tabManager.applyUserAgentToAllWebViews()
        guard reload, let tab = env.tabManager.activeTab else { return }
        _ = env.tabManager.reload(tab: tab)
    }
}
