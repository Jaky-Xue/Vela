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
        case .login: return "登录"
        case .general: return "通用"
        case .appearance: return "外观"
        case .toolbar: return "工具栏"
        case .menuPanel: return "菜单面板"
        case .downloads: return "下载"
        case .searchEngine: return "搜索引擎"
        case .userAgent: return "网页标识"
        case .userScripts: return "用户脚本"
        case .contentBlocker: return "广告拦截"
        case .elementHide: return "隐藏的元素"
        case .passwords: return "密码与保险箱"
        case .privateBrowsing: return "无痕模式"
        case .safeBrowsing: return "安全浏览"
        case .secureDns: return "安全 DNS"
        case .sitePermissions: return "网站权限"
        case .externalNavigation: return "外部应用跳转"
        case .webrtc: return "WebRTC 泄露防护"
        case .proxy: return "应用内代理"
        case .clearData: return "清除浏览数据"
        case .dataTransfer: return "导入与导出"
        case .about: return "关于 Vela"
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
            return "登录 账号 账户 头像 用户 谷歌 苹果 google apple account login sign in gmail icloud"
        case .general:
            return "通用 基础 启动 默认 阅后即焚 自动关闭标签页 general startup basic"
        case .appearance:
            return "外观 主题 配色 颜色 深浅色 夜间 背景 图标 字体 主页 自定义主页 html theme appearance palette color homepage"
        case .toolbar:
            return "工具栏 地址栏 底部 顶部 按钮 toolbar bar"
        case .menuPanel:
            return "菜单 面板 排序 快捷方式 menu panel shortcut"
        case .downloads:
            return "下载 文件 离线 download offline file"
        case .searchEngine:
            return "搜索引擎 默认 百度 必应 谷歌 search engine"
        case .userAgent:
            return "网页标识 UA 标识 桌面版 手机版 桌面网站 user agent"
        case .userScripts:
            return "用户脚本 脚本 javascript script userscript"
        case .contentBlocker:
            return "广告 拦截 屏蔽 规则 过滤 adblock block filter rule"
        case .elementHide:
            return "隐藏 元素 广告 屏蔽 element hide"
        case .passwords:
            return "密码 保险箱 自动填充 password vault autofill"
        case .privateBrowsing:
            return "无痕 隐私 私密 隐身 验证 锁定 private incognito"
        case .safeBrowsing:
            return "安全 浏览 跟踪 追踪 防跟踪 隐私 https 加密 证书 tracking protection https secure"
        case .secureDns:
            return "安全 dns doh 加密 解析 域名 服务器 阿里云 腾讯 cloudflare google quad9 secure dns over https"
        case .sitePermissions:
            return "网站 权限 摄像头 麦克风 位置 通知 permission camera microphone location"
        case .externalNavigation:
            return "外部 应用 跳转 链接 打开 external app link scheme"
        case .webrtc:
            return "webrtc 泄露 防护 地址 ip leak protection"
        case .proxy:
            return "应用内代理 代理 proxy socks5 http https 分流 绕过 节点 网络"
        case .clearData:
            return "清除 数据 缓存 历史 记录 全部 clear data cache history cookie"
        case .dataTransfer:
            return "导入 导出 备份 迁移 数据 transfer import export backup"
        case .about:
            return "关于 版本 信息 许可 开源 about version license"
        }
    }
}
