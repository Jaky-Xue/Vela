# Vela

<p align="center">
  <img src="docs/images/app-icon.png" width="128" alt="Vela 应用图标">
</p>

当前实现与支持范围见 [4.4 更新说明](RELEASE_4.4.118.md)。

Vela 支持 16 种界面语言，包括简体中文、繁體中文（台灣）、繁體中文（香港）、英语和法语。可从 **设置 → 通用 → 应用语言** 前往 iOS 设置切换。

**一个 iOS 原生浏览器。** 标签页、广告过滤、用户脚本、小说模式与书架、密码与保险箱、无痕浏览都在，而且全都跑在这台设备上。

[![最新版本](https://img.shields.io/github/v/release/Jaky-Xue/Vela?label=%E4%B8%8B%E8%BD%BD&color=blue)](https://github.com/Jaky-Xue/Vela/releases/latest)
[![许可证](https://img.shields.io/badge/license-GPL--3.0-blue)](LICENSE)
[![平台](https://img.shields.io/badge/iOS-17.0%2B-lightgrey)](https://github.com/Jaky-Xue/Vela/releases/latest)

Vela 用系统 WebKit 渲染网页，不带自己的网络栈，也没有账号体系。没有登录，没有云端，没有遥测——装上去就是一个能用的浏览器，卸载之后不留下任何东西。

## 实机截图

<p align="center">
  <img src="docs/images/hero-showcase.png" width="100%" alt="Vela iPhone 与 iPad 实机全家福：网页浏览、主页收藏、大卡片标签总览与无痕浏览">
</p>

<p align="center"><sub>实机渲染自真实模拟器界面（与 App 内新版使用指南同源），搭配 iPhone / iPad 硬件边框与双层棚拍柔光投影</sub></p>

### iPhone

<p align="center">
  <img src="docs/images/iphone-home.png" width="31%" alt="iPhone 首页：常用网站与液态玻璃底栏">&nbsp;
  <img src="docs/images/iphone-browser.png" width="31%" alt="iPhone 浏览页：全屏排版与悬浮地址栏">&nbsp;
  <img src="docs/images/iphone-tabs.png" width="31%" alt="iPhone 大卡片标签总览：横向切换与上滑关闭">
</p>

<p align="center"><sub>首页 · 网页浏览 · 大卡片标签总览</sub></p>

<p align="center">
  <img src="docs/images/iphone-menu.png" width="31%" alt="iPhone 快捷菜单面板">&nbsp;
  <img src="docs/images/iphone-settings.png" width="31%" alt="iPhone 设置与多彩模块">&nbsp;
  <img src="docs/images/iphone-private.png" width="31%" alt="iPhone 深色无痕浏览">
</p>

<p align="center"><sub>菜单面板 · 设置 · 深色无痕浏览</sub></p>

### iPad

<p align="center">
  <img src="docs/images/ipad-home.png" width="47%" alt="iPad 顶部悬浮工具栏与首页">&nbsp;&nbsp;
  <img src="docs/images/ipad-tabs.png" width="47%" alt="iPad 大卡片标签总览">
</p>

<p align="center"><sub>顶部玻璃栏与首页 · 大卡片标签总览</sub></p>

<p align="center">
  <img src="docs/images/ipad-menu.png" width="47%" alt="iPad 居中玻璃菜单浮层">&nbsp;&nbsp;
  <img src="docs/images/ipad-settings.png" width="47%" alt="iPad 设置页面">
</p>

<p align="center"><sub>菜单浮层 · 设置</sub></p>

---

## 下载与安装

每个版本都在 [**Releases**](https://github.com/Jaky-Xue/Vela/releases/latest) 发布，里面有一份未签名的 `.ipa`，以及 GitHub 自动打包的源码（`Source code (zip)` / `Source code (tar.gz)`）。

iOS 不允许安装没有签名的应用，所以 `.ipa` 需要用自己的 Apple ID 签一次名再装：

1. Windows / macOS 上安装 [Sideloadly](https://sideloadly.io/)（Windows 需要 [官网版 iTunes](https://www.apple.com/itunes/download/win64)，**不能**是 Microsoft Store 版，它不带 Sideloadly 需要的驱动）。
2. **先**插上 iPhone、解锁、信任这台电脑，**再**打开 Sideloadly。
3. 把 `Vela-unsigned.ipa` 拖进窗口，填入 Apple ID，点 **Start**。
4. 手机上到 **设置 ▸ 通用 ▸ VPN 与设备管理** 信任你的开发者证书。

免费 Apple ID 签出的证书 **7 天过期**，过期后应用会闪退，重新签名即可（[AltStore](https://altstore.io/) 可以自动续签）；付费开发者账号签出的证书有效期一年。

完整的 Windows 侧载流程、云 Mac 构建、常见故障排查，见 [`BUILD_WITHOUT_MAC.md`](BUILD_WITHOUT_MAC.md)。

**最低版本：iOS 17.0。**

---

## 它做什么

**浏览**

- 多标签与大卡片总览：统一大卡片横向视图，支持左右丝滑翻阅、像清理后台一样无闪烁上滑关闭、长按拖动排序、固定、最近关闭与退出后恢复会话
- 全局边缘侧滑返回：浏览器内全局统一的左边缘侧滑返回与弹性液态玻璃动效，手指高度实时跟随，覆盖网页历史、来源标签页、主页及标签总览、搜索、查找、扫码、侧边栏与小说阅读等浮层
- 后台标签页自动回收内存（超过 6 个活跃 web view 时按最近使用顺序丢弃，固定的标签最后丢弃）
- 地址栏一个框搞定：输入网址就打开，输入词就搜索，`localhost`、IPv4、IPv6 字面量都认
- 输入建议按「网址 → 已打开的标签页 → 书签 → 搜索历史 → 浏览历史 → 搜索」的优先级合并
- 主页样式：默认原生新标签页（常用网站与自定义图标排版），也可在「设置 ▸ 外观 ▸ 自定义主页」切换为自定义 HTML（支持导入文件、内置代码编辑器、`vela-home://` 沙盒加载与 `window.velaHome` 桥接）或自定义起始网址
- 页面内查找，自己实现的高亮，不依赖 `window.find`
- 下拉刷新：页面在顶部继续往下拉即重新载入（设置 ▸ 通用可关闭），指示器由外壳绘制，不改动页面的滚动内边距

**隐私**

- 无痕模式：独立的 `WKWebsiteDataStore`，退出即清空，可要求生物识别才能进入
- 跟踪保护（设置 ▸ 安全浏览）：标准级拦截第三方的访问统计、会话录制、设备指纹与数据经纪服务；严格级再拦截社交像素、广告效果追踪和分享插件。只拦第三方加载，站点放行时一并放行；WebKit 自带的智能防跟踪始终有效
- HTTPS 优先：公共网址的 `http://` 导航先试 `https://`，证书或连接失败时自动回到原地址，本次启动内不再尝试该站；localhost、局域网与 IP 地址不受影响
- 安全 DNS（设置 ▸ 安全 DNS）：应用内启动回环 SOCKS5 解析通道，用 DoH 解析域名后直连，并通过 iOS 17 原生 `ProxyConfiguration` 绑定给 WebKit 与 URLSession；支持关闭 / 自动 / 严格、内置阿里云、腾讯、Cloudflare、Google、Quad9 与自定义服务器，自动模式在检测到系统 VPN 时避让，提供缓存、延迟与解析测试
- 网站权限逐项可控：相机、麦克风、位置、运动与方向、剪贴板，支持全局默认 + 站点级覆盖
- 外部应用跳转控制，带站点例外——网页用 `bilibili://` 这类深链把你拽出浏览器是最常见的骚扰之一；默认询问，可选允许或阻止，并按网站保存规则与最近跳转记录
- 不保留历史记录：开关打开后，浏览历史与搜索历史都不再写入
- WebRTC 泄露防护：开关 + 允许 / 防泄露（过滤私有地址候选）/ 仅中继 / 完全禁用，文档开始脚本在每个 frame 安装
- 应用内代理（设置 ▸ 应用内代理）：基于 iOS 17 原生 `ProxyConfiguration` 实现 HTTP CONNECT / HTTPS / SOCKS5 代理、多配置切换、钥匙串凭据存储、全局绕过或仅指定域名分流，支持域名 / 通配符 / IP / CIDR 规则、剪贴板导入与出口 IP、连接诊断，覆盖普通/无痕网页及应用内下载/订阅/同步，无需 `NetworkExtension` 或 VPN 权限
- 清除浏览数据可以分项选择
- 连接与证书：网页工具里可以看到连接是否加密、是否混有未加密资源，以及证书链的颁发对象

**网页能力**

- 广告与内容过滤：Adblock Plus 语法编译成 `WKContentRuleList`，支持内置来源独立开关、HTTPS 远程订阅、自定义 ABP 子集规则、站点白名单和元素隐藏；来源缓存与候选快照经验证后再切换
- 手动隐藏页面元素：元素选择器会生成稳定的 CSS 选择器，跳过 `css-1x2y3z` 这种每次发版都变的类名
- 用户脚本：按 Tampermonkey 元数据安装、编辑、检查更新和删除；解析 `@match`/`@include`/`@require`/`@resource`/`@run-at`，安装时下载依赖；`GM_*` 值存储、菜单命令、`GM_xmlhttpRequest`/`GM_fetch`/`GM_cookie`/`GM_download`/`GM_openInTab`/每标签存储通过原生桥接执行，两个脚本的全局互不覆盖
- 小说模式与书架：提取书名、作者、正文和上一章/下一章链接，加入书架并记住阅读进度；章节正文缓存，可离线继续；阅读时有目录（从网站目录页解析）、上下章（页面无链接时用目录补足）以及上下滚动 / 整屏翻页两种翻页方式，阅读层会隐藏浏览器工具栏
- 密码与保险箱：条目只写入 iOS 钥匙串（`ThisDeviceOnly`），面容 ID / 触控 ID / 设备密码解锁，可一键填充当前网页的登录表单
- 网页标识：自动跟随设备——iPhone 用手机版，iPad 和 Mac 用桌面版（iPad 的网页按桌面布局渲染，横屏也和桌面一致）；桌面版会把 768–1024 宽的窗口按 1200 的桌面宽度排版再缩放，进入站点的桌面断点；单个网站可在菜单「桌面网站」里单独选择桌面/手机版并记住，长按图标恢复自动；也可选 Safari iPad 平板版、Safari / Chrome / Edge / Firefox 预设或自定义 User-Agent，标识和网页布局一起切换；标识始终声明最新的系统浏览器版本（取当前系统与本构建已知最新版本中较新的一个），会检查版本的网站不会再提示「浏览器版本过低」；初始即为自动模式
- 网页缩放：50%–200%，通过根元素的强制缩放实现，绕过网站自己的 viewport 与缩放规则，已打开的页面即时生效
- 网页工具（菜单 ▸ 网页工具）：阅读模式（提取正文重排，可调字号、底色与衬线字体，阅读页不运行网页脚本）、打印、导出整页 PDF、可见区域截图、复制链接、查看当前文档源代码、连接与证书

**外观**

- 全局背景：纯净、暖阳、晚霞、青柠、极光、冰川、紫雾七种；后六种是静态光场，暖色（蜜桃橙、珊瑚玫红）与冷色（嫩芽青柠、薄荷青绿、冰蓝天青、薰衣草紫）各自成套，主页、设置、书架和浮层都透出同一片背景，玻璃工具栏会折射它
- 工具栏：手机底部栏和 iPad 顶栏分别可以增删、拖动排序；iPad 顶栏的侧边栏和菜单固定，中间是地址栏
- 手机手势：底部工具栏下拉收起（拖动时上方提示「释放后收起工具栏」），上拉返回首页；收起后把页面往回滚一下，工具栏就回来
- iPad 手势：顶栏上滑收起（书签栏一起），下滑回到主页
- 菜单面板：点面板右上角的编辑按钮就能在内置项之间拖动排序、隐藏或加回，并可以新建自己的网址快捷方式（选图标、命名、一键打开），不用先进设置
- iPad 布局：可在跟随设备 / 手机布局 / iPad 布局之间切换；参考 Safari，iPad 布局使用一条顶部工具栏、可收起的标签侧边栏和书签栏
- 窗口管理：支持 iPad Split View / Slide Over / Stage Manager，自动模式按窗口宽度在双栏与单栏之间切换
- 外观模式与配色：浅色 / 深色 / 跟随系统，四套配色在运行时切换；切换会同时改写窗口的 interface style，立即全局生效，浅色/深色预览图可直接点按切换

**数据**

- SQLite 存储，全部在本机
- WebDAV 双向同步与单文件备份：支持通过自备 WebDAV（坚果云、Nextcloud、NAS 等，仅 https）在多台设备间自动双向合并书签（含文件夹与软删除墓碑）、历史记录与主页收藏，基于 `ETag` + `If-Match` 乐观锁防并发覆盖，并在本地修改后防抖推送、回前台或定时自动拉取；原有单文件备份与追加恢复保留，密码仅存于本机钥匙串
- 书签：文件夹树、拖动排序、移动、搜索、文件夹选择器
- 历史：按天分组，三种删除范围（单条 / 整站 / 整天），保留期自动清理
- 下载：队列与并发上限、按 RFC 6265 严格隔离的 Cookie 传递、https 文件（及开启 HTTPS 优先时可升级的 http 链接）的分片多连接、`HEAD` + `Range: bytes=0-0` 探测、`If-Range` 续传校验、应用内代理透传、实时速度/剩余时间估算与工具栏动态进度徽章/实时浮条；下载完成后支持 QuickLook 预览、系统分享/其他 App 打开、浏览器新标签查看及一键跳转「文件」App，文件保存在「我的 iPhone ▸ Vela」里

---

## 一个绕不开的平台事实

**iOS 不允许第三方浏览器内核。** 所有在 App Store 上架的浏览器，底层都是 WebKit，Vela 也一样。

这不是个可以绕过的实现细节，它划定了能做什么和不能做什么：

| | 做法 |
|---|---|
| 广告过滤 | `WKContentRuleList`——WebKit 唯一允许的规则引擎。规则是声明式的，所以正则规则、`$csp`、`$rewrite`、脚本注入和扩展选择器表达不了，设置页会如实告诉你跳过了多少条 |
| 用户脚本 | 按 Tampermonkey 的元数据解析 `@match` / `@include` / `@require` / `@resource` / `@run-at` / `@grant`。脚本可在管理页安装、编辑、检查更新和删除；`@require` 与 `@resource` 在安装时下载并随脚本保存。`GM_xmlhttpRequest`、`GM_fetch`、`GM_cookie`、`GM_download`、`GM_openInTab` 和 `GM_getTab` 系列需要原生能力，通过注入桥回到 App 执行；原生 `window.close/focus` 语义仍不可用 |
| 下载 | 浏览器自己的传输层：https 文件（及开启 HTTPS 优先且服务端支持 TLS 的 http 链接）用 URLSession 做 Range 分片（支持响应头复用与 `Range: bytes=0-0` 探测、`If-Range` 续传校验、RFC 6265 域隔离 Cookie、并发上限、实时速率/ETA 与应用内代理透传）；服务器不支持 Range 时自动单连接。URLSession 无法忠实完成的情况（仅明文 http、登录/挑战页、blob）回退到 WebKit 的 `WKDownload`，后者只支持单连接 |
| 拦截统计 | WebKit 不报告哪条规则命中、命中多少次，所以 Vela 不编造一个「已拦截 N 条」的数字。页面上显示的是规则条数，以及实际隐藏掉的元素数——那个是自己做的，能精确计数 |

---

## 诚实的平台边界

| 功能 | 当前实现与边界 |
|---|---|
| 跨端双向同步 | 已支持 WebDAV 双向合并与自动调度（书签/历史/主页收藏、软删除墓碑、`ETag` + `If-Match` 并发防覆盖、本地防抖推送与前台周期同步）；不依赖自有云服务，也不使用系统后台唤醒任务 |
| 自定义主页 | 已支持原生主页、本地自定义 HTML（独立 `vela-home://local/index.html` 沙盒、支持导入与在线编辑）与自定义起始网址 |
| 应用内代理 | 已基于 iOS 17 原生 `ProxyConfiguration` 支持 HTTP CONNECT / HTTPS / SOCKS5 与域名分流，无需 `NetworkExtension`；不内置自定义 JS PAC 执行或 Shadowsocks / VMess / WireGuard 等协议客户端内核 |
| 安全 DNS | 已实现应用级 DoH：应用内域名的解析与连接由本地回环通道接管，支持自动（检测到系统 VPN 时避让）/ 严格模式；不改变系统 DNS、其他 App 或非应用内流量 |

纯 HTTP 站点可以正常打开。网页内容通过 `NSAllowsArbitraryLoadsInWebContent` 放行明文请求，这是浏览器的必要能力——用户在地址栏里输入什么地址是事先不知道的，而 Safari 同样会打开 HTTP 页面并标注"不安全"。这个开关只作用于 `WKWebView` 的内容；应用自身的网络请求（分片下载的 URLSession、订阅列表、搜索引擎探测）仍然受完整的 ATS 约束，所以明文 http 文件会回退给 WebKit 的下载通道。证书校验没有放宽，Vela 不会接受任何本该被拒绝的证书。

---

## 编译

需要 **macOS + Xcode 16 或更新版本**——iOS 应用只能在 macOS 上编译，没有替代方案。

```bash
open Vela.xcodeproj
```

然后在 Xcode 里：

1. 选中 `Vela` target → `Signing & Capabilities`
2. 勾选 `Automatically manage signing`，选你的 Team
3. 如果 `org.vela.browser.ios` 被占用，改成你自己的包名
4. 连上 iPhone，选为运行目标，⌘R

**手上没有 Mac** 也可以：见 [`BUILD_WITHOUT_MAC.md`](BUILD_WITHOUT_MAC.md)。仓库里的 GitHub Actions 工作流（[`.github/workflows/build-ios.yml`](.github/workflows/build-ios.yml)）会在 macOS runner 上出未签名的 IPA，Release 里的 `.ipa` 就是这么来的。

工程用的是 Xcode 16 的文件系统同步组（`PBXFileSystemSynchronizedRootGroup`）：往 `Vela/` 里加 `.swift` 文件会自动参与编译，不用改 `project.pbxproj`。

### 测试

```bash
xcodebuild test -project Vela.xcodeproj -scheme Vela \
  -destination 'platform=iOS Simulator,name=iPhone 16'
```

单元测试在 `VelaTests/`，覆盖的是类型签名保证不了的那部分行为：web view 池（超过上限怎么丢、丢完之后标签页上的前进后退状态怎么清）、地址栏把输入判成网址还是搜索词、标签页对外呈现的身份、历史 URL 的归一化、导航与加载状态、页面脚本的装配。没有界面测试——界面部分需要的是跑起来看，而不是断言。

CI 上这是独立的第二个 job，不会挡住 IPA 的产出，原因见 `BUILD_WITHOUT_MAC.md`。

---

## 工程结构

```
Vela/
  App/          VelaApp、AppEnvironment（组合根）、BrowserShellView
  Core/
    Models/     类型定义
    Tabs/       TabManager，标签与 web view 的所有权
    AdBlock/    规则编译器与引擎
    UserScripts/解析、匹配、注入、GM_ 桥
    Reader/     正文提取
    Novel/      章节提取与离屏加载
    Passwords/  钥匙串封装
  Data/
    SQLite/     轻量 SQLite 封装
    Repositories/  书签、历史、搜索记录、下载、用户脚本、会话、小说书架
  Services/
    Web/        配置装配、导航委托、页面脚本、web view 宿主
    Bookmarks/ History/ Downloads/ Settings/ Novels/ Passwords/
  Features/     各功能界面（设置、小说、密码等按子页拆文件）
  UI/           设计令牌与配色、表面材质、共享组件、图标
VelaTests/      单元测试
```

`AppEnvironment` 是组合根：所有服务在这里构造一次，再通过 SwiftUI 环境注入。状态用 Observation 框架的 `@Observable`，视图读取哪个属性就追踪哪个属性，跨层级有效。

分层规则与文件职责见 [`ARCHITECTURE.md`](ARCHITECTURE.md)。

---

## 许可

GPL-3.0，全文见 [`LICENSE`](LICENSE)，署名与商标说明见 [`LICENSE-NOTICE.md`](LICENSE-NOTICE.md)。

---

## 更新说明

各版本的更新说明全文见 [Releases](https://github.com/Jaky-Xue/Vela/releases)。本版说明见 [`RELEASE_4.4.118.md`](RELEASE_4.4.118.md)。
