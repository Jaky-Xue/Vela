//
//  ExternalNavigationModels.swift
//  Vela
//
//  Models and app-name resolution for external application handoffs
//  (both custom URL schemes and Universal Links).
//

import Foundation

public enum ExternalNavigationOutcome: String, Codable, Sendable, CaseIterable {
    case opened
    case blocked
    case stayedInBrowser
    case failedNotInstalled

    public var displayName: String {
        switch self {
        case .opened: return String(localized: "已跳转", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .blocked: return String(localized: "已阻止", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .stayedInBrowser: return String(localized: "留在浏览器", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .failedNotInstalled: return String(localized: "未安装应用", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        }
    }
}

public struct ExternalNavigationRecord: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var sourceHost: String
    public var sourceURL: String
    public var targetURL: String
    public var scheme: String
    public var targetAppName: String
    public var isUniversalLink: Bool
    public var outcome: ExternalNavigationOutcome
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        sourceHost: String,
        sourceURL: String = "",
        targetURL: String,
        scheme: String,
        targetAppName: String,
        isUniversalLink: Bool,
        outcome: ExternalNavigationOutcome,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.sourceHost = sourceHost
        self.sourceURL = sourceURL
        self.targetURL = targetURL
        self.scheme = scheme
        self.targetAppName = targetAppName
        self.isUniversalLink = isUniversalLink
        self.outcome = outcome
        self.createdAt = createdAt
    }
}

public enum ExternalAppDirectory {
    private static let schemeNames: [String: String] = [
        "tel": "电话",
        "mailto": "邮件",
        "sms": "信息",
        "facetime": "FaceTime",
        "itms-apps": "App Store",
        "maps": "Apple 地图",
        "applemaps": "Apple 地图",
        "weixin": "微信",
        "wechat": "微信",
        "weixinulapi": "微信",
        "wxwork": "企业微信",
        "wework": "企业微信",
        "alipay": "支付宝",
        "alipays": "支付宝",
        "bilibili": "哔哩哔哩",
        "douyin": "抖音",
        "snssdk1128": "抖音",
        "xhsdiscover": "小红书",
        "zhihu": "知乎",
        "taobao": "淘宝",
        "tmall": "天猫",
        "openapp.jdmobile": "京东",
        "pinduoduo": "拼多多",
        "sinaweibo": "微博",
        "mqq": "QQ",
        "mqqapi": "QQ",
        "tim": "TIM",
        "kwai": "快手",
        "meituanwaimai": "美团外卖",
        "imeituan": "美团",
        "dianping": "大众点评",
        "iosamap": "高德地图",
        "baidumap": "百度地图",
        "qqmap": "腾讯地图",
        "baiduboxapp": "百度 App",
        "orpheuswidget": "网易云音乐",
        "cloudmusic": "网易云音乐",
        "qqmusic": "QQ 音乐",
        "dingtalk": "钉钉",
        "lark": "飞书",
        "feishu": "飞书",
        "tg": "Telegram",
        "twitter": "X (Twitter)",
        "x": "X",
        "discord": "Discord",
        "youtube": "YouTube",
        "spotify": "Spotify"
    ]

    private static let hostNames: [(suffix: String, name: String)] = [
        ("douyin.com", "抖音"),
        ("iesdouyin.com", "抖音"),
        ("snssdk.com", "今日头条 / 抖音"),
        ("toutiao.com", "今日头条"),
        ("ixigua.com", "西瓜视频"),
        ("bilibili.com", "哔哩哔哩"),
        ("b23.tv", "哔哩哔哩"),
        ("weibo.com", "微博"),
        ("weibo.cn", "微博"),
        ("t.cn", "微博"),
        ("zhihu.com", "知乎"),
        ("xiaohongshu.com", "小红书"),
        ("xhslink.com", "小红书"),
        ("taobao.com", "淘宝"),
        ("tmall.com", "天猫"),
        ("tb.cn", "淘宝"),
        ("jd.com", "京东"),
        ("3.cn", "京东"),
        ("pinduoduo.com", "拼多多"),
        ("yangkeduo.com", "拼多多"),
        ("kuaishou.com", "快手"),
        ("chenzhongtech.com", "快手"),
        ("meituan.com", "美团"),
        ("dianping.com", "大众点评"),
        ("163.com", "网易")
    ]

    public static func appName(for url: URL) -> String {
        let scheme = (url.scheme ?? "").lowercased()
        if scheme == "http" || scheme == "https" {
            let host = (url.host ?? "").lowercased()
            if let match = hostNames.first(where: { host == $0.suffix || host.hasSuffix("." + $0.suffix) }) {
                return match.name
            }
            return host.isEmpty ? "外部应用" : host
        }
        if let mapped = schemeNames[scheme] {
            return mapped
        }
        return scheme.isEmpty ? "外部应用" : "\(scheme) 应用"
    }
}
