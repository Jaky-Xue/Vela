//
//  SettingsIconStyle.swift
//  Vela
//
//  Vibrant, high-contrast icon badges shared by Settings and auxiliary surfaces.
//  Full-saturation gradients paired with pure white glyphs keep every icon
//  unmistakable in both light and dark appearances.
//

import SwiftUI

/// A crisp iOS Settings-style rounded-square badge carrying a pure-white SF Symbol.
struct VibrantIconBadge: View {
    let symbolName: String
    let topHex: UInt32
    let bottomHex: UInt32
    var size: CGFloat = BrowserControlSize.iconTile
    var symbolSize: CGFloat = BrowserControlSize.tileSymbol
    var cornerRadius: CGFloat = BrowserRadius.chip
    var filled: Bool = true

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            shape
                .fill(
                    LinearGradient(
                        colors: [Color(velaHex: topHex), Color(velaHex: bottomHex)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

            shape
                .strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.28), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.5
                )

            Image(systemName: symbolName)
                .symbolVariant(filled ? .fill : .none)
                .symbolRenderingMode(.monochrome)
                .font(.system(size: symbolSize, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct SettingsRowIcon: View {
    let destination: SettingsDestination
    let filled: Bool
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 29

    init(destination: SettingsDestination, filled: Bool = true) {
        self.destination = destination
        self.filled = filled
    }

    var body: some View {
        VibrantIconBadge(
            symbolName: destination.symbolName,
            topHex: destination.iconTopHex,
            bottomHex: destination.iconBottomHex,
            size: size,
            symbolSize: max(14, size * 0.48),
            cornerRadius: max(7, size * 0.24),
            filled: filled
        )
    }
}

extension SettingsDestination {
    /// The row's name. The root list, the search results and the accessibility
    /// label all read it from here rather than restating it per row.
    var title: String {
        switch self {
        case .login: return String(localized: "登录", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .general: return String(localized: "通用", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .appearance: return String(localized: "外观", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .toolbar: return String(localized: "工具栏", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .menuPanel: return String(localized: "菜单面板", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .downloads: return String(localized: "下载", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .searchEngine: return String(localized: "搜索引擎", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .userAgent: return String(localized: "网页标识", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .userScripts: return String(localized: "用户脚本", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .contentBlocker: return String(localized: "广告拦截", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .elementHide: return String(localized: "隐藏的元素", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .passwords: return String(localized: "密码与保险箱", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .privateBrowsing: return String(localized: "无痕模式", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .safeBrowsing: return String(localized: "安全浏览", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .secureDns: return String(localized: "安全 DNS", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .sitePermissions: return String(localized: "网站权限", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .externalNavigation: return String(localized: "外部应用跳转", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .webrtc: return String(localized: "WebRTC 泄露防护", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .proxy: return String(localized: "应用内代理", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .clearData: return String(localized: "清除浏览数据", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .dataTransfer: return String(localized: "导入与导出", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .about: return String(localized: "关于 Vela", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        }
    }

    var symbolName: String {
        switch self {
        case .login: return "person.crop.circle.fill"
        case .general: return "gearshape"
        case .appearance: return "paintpalette"
        case .toolbar: return "dock.rectangle"
        case .menuPanel: return "square.grid.2x2"
        case .downloads: return "arrow.down.circle"
        case .searchEngine: return "magnifyingglass"
        case .userAgent: return "safari"
        case .userScripts: return "curlybraces"
        case .contentBlocker: return "shield"
        case .elementHide: return "eye.slash"
        case .passwords: return "key.fill"
        case .privateBrowsing: return "eyeglasses"
        case .safeBrowsing: return "checkmark.shield"
        case .secureDns: return "bolt.shield"
        case .sitePermissions: return "lock.shield"
        case .externalNavigation: return "arrow.up.forward.app"
        case .webrtc: return "shield.lefthalf.filled"
        case .proxy: return "network"
        case .clearData: return "trash"
        case .dataTransfer: return "arrow.up.arrow.down.circle"
        case .about: return "info.circle"
        }
    }

    /// Words a search can match besides the row's own name: what the screen is
    /// called elsewhere in the app, and the English name of the feature.
    var searchKeywords: String {
        switch self {
        case .login:
            return String(localized: "登录 账号 账户 头像 用户 谷歌 苹果 google apple account login sign in gmail icloud", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .general:
            return String(localized: "通用 基础 启动 默认 阅后即焚 自动关闭标签页 general startup basic", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
                + " " + String(localized: "应用语言", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .appearance:
            return String(localized: "外观 主题 配色 颜色 深浅色 夜间 背景 图标 字体 主页 自定义主页 html theme appearance palette color homepage", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .toolbar:
            return String(localized: "工具栏 地址栏 底部 顶部 按钮 toolbar bar", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .menuPanel:
            return String(localized: "菜单 面板 排序 快捷方式 menu panel shortcut", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .downloads:
            return String(localized: "下载 文件 离线 download offline file", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .searchEngine:
            return String(localized: "搜索引擎 默认 百度 必应 谷歌 search engine", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .userAgent:
            return String(localized: "网页标识 UA 标识 桌面版 手机版 桌面网站 user agent", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .userScripts:
            return String(localized: "用户脚本 脚本 javascript script userscript", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .contentBlocker:
            return String(localized: "广告 拦截 屏蔽 规则 过滤 adblock block filter rule", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .elementHide:
            return String(localized: "隐藏 元素 广告 屏蔽 element hide", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .passwords:
            return String(localized: "密码 保险箱 自动填充 password vault autofill", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .privateBrowsing:
            return String(localized: "无痕 隐私 私密 隐身 验证 锁定 private incognito", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .safeBrowsing:
            return String(localized: "安全 浏览 跟踪 追踪 防跟踪 隐私 https 加密 证书 tracking protection https secure", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .secureDns:
            return String(localized: "安全 dns doh 加密 解析 域名 服务器 阿里云 腾讯 cloudflare google quad9 secure dns over https", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .sitePermissions:
            return String(localized: "网站 权限 摄像头 麦克风 位置 通知 permission camera microphone location", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .externalNavigation:
            return String(localized: "外部 应用 跳转 链接 打开 external app link scheme", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .webrtc:
            return String(localized: "webrtc 泄露 防护 地址 ip leak protection", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .proxy:
            return String(localized: "应用内代理 代理 proxy socks5 http https 分流 绕过 节点 网络", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .clearData:
            return String(localized: "清除 数据 缓存 历史 记录 全部 clear data cache history cookie", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .dataTransfer:
            return String(localized: "导入 导出 备份 迁移 数据 transfer import export backup", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .about:
            return String(localized: "关于 版本 信息 许可 开源 about version license", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        }
    }
}
