# Vela 4.3（113）

- **跨端双向同步（WebDAV）**：新增基于独立同步文件 `Vela/vela-sync-v1.json` 的自动双向合并与调度，支持书签（根节点规范化、LWW 合并、软删除墓碑、首次配对去重与父链环修复）、历史记录（Visit 幂等并集、删除墓碑与再访问复活）及主页收藏跨端同步；支持 `ETag` + `If-Match` 乐观锁防并发覆盖（HTTP 412 自动重试），以及启动、本地修改防抖、回前台与定时同步调度，保留原有单文件备份与恢复。
- **自定义主页（HTML / 网址）**：在「设置 ▸ 外观 ▸ 自定义主页」支持切换原生主页、本地自定义 HTML 与自定义起始网址；本地 HTML 通过独立沙盒协议 `vela-home://local/index.html` 加载，支持文件导入、内置代码编辑器、示例模板、`localStorage`、自适应主题变量（`--vela-accent` / `--vela-fg`）及 `window.velaHome` 搜索与跳转桥接。
- **应用内代理（免 NetworkExtension）**：基于 iOS 17 原生 `ProxyConfiguration` 实现应用内 HTTP CONNECT、HTTPS 与 SOCKS5 代理，支持多配置管理、钥匙串密码存储、全局绕过域名或仅代理指定域名分流、一键连通性测速，同时覆盖普通/无痕网页与下载/订阅/同步请求，无需 VPN 描述文件或额外签名。
- **下载传输层增强**：修复 Cookie 全量携带问题，严格按 RFC 6265 域名/路径/Secure/过期时间隔离；升级 Range 探测（复用导航响应头 + `HEAD` 失败回退 `GET Range: bytes=0-0`）；Manifest 记录强 `ETag` / `Last-Modified` 并发送 `If-Range` 防续传损坏；接入应用内代理与 HTTPS 优先探测，下载列表新增实时速率与剩余时间显示。

未签名 IPA 来自提交 `f25cd7f`。iPhone、iPad 与 Release 构建均通过。[GitHub Actions 48263405912](https://github.com/Jaky-Xue/Vela/actions/runs/48263405912)

SHA-256 `77146e1a53bdbd0771ee7c50fe2a4f41f0d8c87011aee7736ebb74cb697cda68`
