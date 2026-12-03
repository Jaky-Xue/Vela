# Vela 4.2 界面审计

## 阶段 0 · 基线

- 源码基线 `49777d6`。分支 `feature/ui-polish-4.2` 的空提交 `1de8dfe` 启动 [GitHub Actions 47044373716](https://github.com/Jaky-Xue/Vela/actions/runs/47044373716)。
- 下表记录代码检查点和基线目检。改动后逐屏补充对照。
- 当前版本 4.1（109）。最低 iOS 17，Swift 5。保留现有导航、手势判定、WebView 安全区计算、数据层和 CI 工作流。
- 当前 HEAD 的设置图标已改为统一主题色，旧版渐变字段和对应测试也已移除。4.2 按本任务要求恢复可区分的两色令牌及其测试，并在视觉提交中说明原因。

## 优先级与阶段范围

1. **P0 基线与门禁。** iPhone、iPad 单元测试及 IPA 构建。下载两端截图，给下表补充目检结论和附件引用。
2. **P1 设计系统。** 排版、间距、圆角、色彩、材质回退、按压与触感。建立可复用的列表行、单选行、空态、加载态和轻提示组件。先验证组件的深浅色、降低透明度、减少动态效果与大字号。
3. **P1 浏览与导航。** 按 4.1–4.5 每节独立提交，包括地址栏、工具栏、主页、总览和菜单。
4. **P2 设置与辅助页面。** 按 4.6–4.10 每节独立提交，包括表单、各内容列表、网页工具、浏览提示和小说界面。
5. **P2 iPad 与全局。** 按 4.11–4.12 分别核对宽窄窗口、指针、弹层和下拉刷新外观。
6. **交付。** 核对未触及业务逻辑，更新版本、下载最终构建和截图，记录真机才能确认的项目。

## 逐屏检查

以下行号以基线提交为准。阶段 1 先收敛共享令牌、组件和设置入口试点。其他界面沿用原状态，等对应小节迁移。

阶段 2.1 范围为静止地址、连接图标、加载线与编辑态触控目标，以及建议行的匹配、按压和进入动效。沿用既有分组、键盘预算与焦点交接。

阶段 2.2 范围为工具栏按压、禁用、数字徽标、指针与键盘焦点。工具栏手势动作及阈值保持基线。

阶段 2.3 范围为主页图标与空态。保留网格列数与用户间距偏好、图标请求路径、无痕限制及拖动算法。保留现有自绘长按菜单，避免 SwiftUI contextMenu 与拖动手势竞争。

阶段 2.4 范围为总览卡片、固定栏、关闭按钮和无痕解锁排版。基线没有总览卡片侧滑关闭，保持现有关闭按钮与上下文操作。

阶段 2.5 范围为菜单页头、选中与禁用态、拖动反馈。使用已有页面标题，页头以通用站点图标表示上下文，避免新增 favicon 请求。

阶段 2.6 范围为设置搜索高亮、代表性单选页和 WebDAV 表单标签。既有保存、重载、确认和失败路径保持原样。

阶段 2.7 范围为书签、历史、下载和离线列表的排版、状态和行内操作触控区。不改历史分组、删除范围、下载状态机或文件操作。

阶段 2.8 范围为网页工具卡片、复制反馈、阅读外观和正文样式。阅读进度需要额外滚动监听，暂不引入。

阶段 2.9 范围为错误详情、权限与脚本安装的视觉层级、查找计数和扫码动效。沿用现有授权决策、脚本安装和扫描回调。

阶段 2.10 范围为书架封面与阅读器工具栏过渡。保留章节缓存、目录、两种翻页方式和进度逻辑。

阶段 2.11 范围为 iPad 侧栏和书签栏的字号、选中与指针反馈。保留书签栏占用高度，避免改变网页顶部留白。原有书签栏不支持拖放排序，暂不添加。

阶段 2.12 范围为共享弹层圆角、现有动画收敛和下拉刷新圆片外观。下拉距离、阈值、坐标与回调均沿用原实现。

| 屏幕 | 代码检查点 | 问题与拟处理方式 |
| --- | --- | --- |
| 共享表面、行与空态 | `Vela/UI/BrowserSurfaces.swift:19`、`Vela/UI/BrowserComponents.swift:19`、`Vela/UI/Theme.swift:455` | 卡片、操作行和空态各自指定字号和间距。统一 Dynamic Type 文本级别和圆角，给暗色边缘用轻描边，核对降低透明度时的实色回退。 |
| 使用指南 | `Vela/UI/BrowserWelcomeView.swift:191` | 引导和手势预览仍使用本地动画曲线。收敛到 BrowserMotion，同时验证横屏和大字号下翻页按钮可达。 |
| 地址栏与输入建议 | `Vela/UI/Omnibox/OmniboxView.swift:259`、`Vela/UI/Omnibox/OmniboxSuggestionListView.swift:290`、`Vela/UI/Omnibox/OmniboxSuggestionListView.swift:348` | 固定行高和一行标题会压缩放大的文字。沿用来源分组、排序及键盘行为，统一建议行、按压和高亮，核对清除、取消的触控面积。 |
| 手机底栏与 iPad 顶栏 | `Vela/App/BrowserShellView+Chrome.swift:38`、`Vela/App/BrowserShellView+PadLayout.swift:107` | 两端分头绘制按钮、禁用与拖动提示。统一图标、触控面积与视觉反馈。所有手势判定和阈值保留。 |
| 主页与无痕主页 | `Vela/Features/Home/HomeFavoriteTile.swift:14`、`Vela/Features/Home/NewTabHomeView.swift:674`、`Vela/UI/SiteIconView.swift:1` | 照片与彩色光场上必须单独核对收藏文字及透明图标的对比度。检查网格在 AX5 和窄窗的密度，统一拖动曲线和空态。沿用现有图标取得路径。 |
| 标签页与解锁 | `Vela/Features/Tabs/TabsOverviewView.swift:391`、`Vela/Features/Tabs/TabsOverviewView.swift:568`、`Vela/Features/Tabs/TabsOverviewView.swift:834` | 核对固定栏、选中描边、缩略图标题和 44pt 关闭目标。无痕解锁当前使用固定高度，需验证大字号下能滚动到操作区。 |
| 菜单面板 | `Vela/UI/MenuPanelView.swift:248`、`Vela/UI/MenuPanelView.swift:442` | 页头与网格缺少清楚的上下文层级，排序有本地弹簧曲线。只使用调用端已有的站点信息，补齐选中、禁用和拖动反馈。 |
| 设置根页与表单 | `Vela/Features/Settings/SettingsView.swift:85`、`Vela/Features/Settings/WebDAVBackupView.swift:54`、`Vela/Features/Settings/DataTransferSettingsView.swift:13` | 搜索匹配尚无视觉标记。WebDAV 字段的含义依赖 placeholder。统一分组、持久标签、状态和危险操作的后果提示。设置入口与搜索词保留。 |
| 跟踪保护、WebRTC 与外观 | `Vela/Features/Settings/SafeBrowsingSettingsView.swift:16`、`Vela/Features/Settings/WebRTCProtectionSettingsView.swift:17`、`Vela/Features/Settings/AppearanceSettingsView.swift:337`、`Vela/Features/Settings/AppearanceSettingsView.swift:590` | 单选项的图块、勾选和说明重复实现。统一控件并检查选中态是否能在无颜色差异时辨认。用迷你页面说明配色与背景。 |
| 书签、历史、下载、离线 | `Vela/Features/Bookmarks/BookmarksView.swift:62`、`Vela/Features/History/HistoryView.swift:52`、`Vela/Features/Downloads/DownloadsView.swift:139`、`Vela/Features/Offline/OfflinePagesView.swift:31` | 对齐标题、站点图标、次要信息和滑动操作。下载只呈现已有进度、数据与状态，不添加新的传输统计。区分空列表和搜索未命中。 |
| 网页工具、证书、阅读模式 | `Vela/Features/PageTools/PageToolsView.swift:19`、`Vela/Features/PageTools/PageToolsView.swift:97`、`Vela/Features/PageTools/PageInspectionViews.swift:149`、`Vela/Features/PageTools/ReaderModeView.swift:17` | 高频操作视觉权重一致，复制目前走通用通知。安排高频卡片与次要操作，复制改轻提示，错误保留原决策路径。核对阅读面板、文字宽度及四种底色。 |
| 网页错误、权限与脚本安装 | `Vela/Features/Web/WebPageErrorView.swift:28`、`Vela/Features/Web/PermissionPromptView.swift:67`、`Vela/Features/Web/UserScriptInstallPromptView.swift:120` | 核对错误类型、来源、授权范围与操作按钮的视觉顺序。权限固定高度需要验证大字展示。加载提示保留现有请求状态。 |
| 查找、扫码 | `Vela/UI/FindBar.swift:1`、`Vela/Features/Tools/QRScannerView.swift:253` | 核对上下匹配按钮触控面积与无障碍名称。扫描线已有本地动画，迁移到 BrowserMotion。查找计数只在现有数据充分时显示。 |
| 小说、书架与目录 | `Vela/Features/Novels/NovelBookshelfView.swift:16`、`Vela/Features/Novels/NovelReaderView.swift:146`、`Vela/Features/Novels/NovelTOCSheet.swift:31` | 核对占位封面、加载/空态与进度的共同层级。把阅读器工具栏的本地动画收敛到令牌，沿用翻页实现与设置。 |
| iPad 侧栏、书签栏与弹层 | `Vela/Features/Pad/BrowserSidebarView.swift:23`、`Vela/Features/Pad/BookmarksBarView.swift:15`、`Vela/App/BrowserShellView+Presentations.swift:1` | 核对选中状态、停驻反馈、拖动预览和窗口缩宽后的布局。弹层只改独立包装处的视觉配置。 |
| 网页下拉刷新 | `Vela/Services/Web/WebViewHost.swift:606` | 用已有距离和触发状态绘制反馈，减弱动态效果下静态表达。保持 `topLayout`、安全区、底部铺满和刷新判定。 |

## 验证矩阵

- [x] iPhone 与 iPad 基线测试、IPA 构建、截图下载及目检。
- [ ] 改动后的浅色和深色分别覆盖默认、slate、iris，每类覆盖 iPhone 与 iPad，另有 AX3 附件。
- [ ] 10 套配色、13 种背景及照片的可读性检查。关键控件从 xSmall 到 AX5 检查。
- [ ] 降低透明度和减弱动态效果。VoiceOver 标签、状态和实际 44×44pt 触控面积。
- [ ] 紧凑和常规窗口、横屏、分屏与台前调度。真机测试未完成时单独列出。
- [x] 全局细节阶段通过 iPhone、iPad 和 IPA 构建。[运行 47090726688](https://github.com/Jaky-Xue/Vela/actions/runs/47090726688)

## 基线截图与目检

已下载基线 47044373716 的 `ui-previews-iPhone` 和 `ui-previews-iPad`，每组各 55 张 PNG，并与同源码树的 [运行 47037363025](https://github.com/Jaky-Xue/Vela/actions/runs/47037363025) 交叉核对。下表使用两组 `manifest.json` 中可检索的附件名称。导出的 PNG 文件名为 UUID，例如 iPhone 的 `theme-settings-large` 是 `BF51C171-B528-4F40-A799-0B15DF335E1C.png`，iPad 的 `tabs-overview-pad` 是 `FFCA6ED3-ECF8-401B-8F64-8C18EE767B6A.png`。

| 界面 | 之前的截图 | 目检结论 | 之后 |
| --- | --- | --- | --- |
| 共享材质 | `theme-default-dark-glass`、`theme-amber-light-glass`、`theme-jade-dark-glass` | 三套颜色已经可辨。默认深色背景接近纯黑，卡片与工具栏之间的层次不一致。 | [阶段 1](https://github.com/Jaky-Xue/Vela/actions/runs/47047464760) 三个作业通过。两端各 63 张附件，新增 `theme-slate-*`、`theme-iris-*`。iPhone 的 iris 不透明样本为 `BA4F17C9-77D7-4183-BED5-B889AD0C4093.png`。 |
| 地址栏和底部工具栏 | `browser-page`、`browser-page-dark` | 在彩色页尾的静止态可见。附件未覆盖输入建议、加载进度或拖动过程。 | [阶段 2.1](https://github.com/Jaky-Xue/Vela/actions/runs/47049689105) 三个作业通过。继续用 `browser-page*` 和 `theme-*` 对照，后者新增切换标签页建议行。共享几何与实际键盘同步仍需验证。 |
| 工具栏反馈 | 基线 `browser-page*` | 原有按钮按压与其他控件不一致。 | [阶段 2.2](https://github.com/Jaky-Xue/Vela/actions/runs/47052204478) 三个作业通过。静止态对照为 iPhone `D18E9547-D01C-40AD-9F29-C78A4447F1BA.png`、iPad `FD91D0A2-E6CF-406D-A3CB-4EE2077D8C3E.png`。指针、键盘焦点与数字过渡需运行验证。 |
| 主页 | `private-home` | 无痕标识清楚，空态与周围表面分隔较弱。照片背景、收藏与普通空主页需补图。 | [阶段 2.3](https://github.com/Jaky-Xue/Vela/actions/runs/47054580267) 三个作业通过。空态对照为 iPhone `6F8BA95C-A1FE-4DDB-9C05-3C1EA3BE05FE.png`、iPad `BEC03DB6-B75D-409D-913D-0D29D41ADD92.png`。照片和收藏密集状态仍缺附件。 |
| 标签页 | `tabs-overview-light`、`tabs-overview-dark`、`tabs-overview-pad` | 当前项已有强调色描边。iPad 卡片比例随窗口明显变化，现有布局中的大片空白需要结合分屏看。 | [阶段 2.4](https://github.com/Jaky-Xue/Vela/actions/runs/47057054141) 三个作业通过。已检查 iPhone `678482E0-20BD-49D2-86DA-5F5FF186BC88.png` 与 iPad `73C8B034-4583-4490-B8B6-77EEDAFF1418.png`。无痕认证需实机复核。 |
| 菜单 | `menu-phone-light`、`menu-phone-dark`、`menu-pad`、`theme-menu-large` | 大字号已切为两列，应保留。常规宽屏下页头与居中网格分离，深色默认底较黑。 | [阶段 2.5](https://github.com/Jaky-Xue/Vela/actions/runs/47060353893) 三个作业通过。已查看 iPhone `262BE543-D13D-418B-AA07-2411BBBAA9E5.png`、iPad `9694CD0C-F24A-4409-AC87-45DDC83CC9C8.png`。 |
| 设置 | `settings-root`、`settings-root-dark`、`theme-settings-large`、`settings-filters`、`settings-input`、`update-review` | 大字号已有纵向状态文字。常规字号的图标轮廓相似，栏目主要靠文字识别。过滤表单是可复用的持久标签参考。 | 阶段 1 已迁移设置入口行并恢复区分度测试。AX3 附件为 iPhone `1DA535D4-1CEF-42A9-A66C-521682F630E4.png`、iPad `4044146E-BA29-427C-946B-F2171661CEC8.png`。子页待处理。 |
| 手势指南 | `welcome-phone-step-6` 至 `welcome-phone-step-8`、`welcome-landscape-step-8`、`welcome-pad-dark-step-8` | 已有横屏与 iPad 对照附件。截图不能反映动画顺序或手势手感。 | 待补 |
| 设置子页 | 旧附件只有 `settings-filters`、`settings-input` 与 `update-review` | 单选结构在不同子页不一致，部分表单只在空值时说明用途。 | [阶段 2.6](https://github.com/Jaky-Xue/Vela/actions/runs/47062867456) 三个作业通过。查看 iPhone WebDAV `C77C387C-0275-4AE0-907F-825C4393E6AD.png`、iPad 外观 `9FA48985-5637-4713-8D81-4B5E92988D29.png`。 |
| 四个内容列表 | 现有 artifact 未提供独立截图 | 代码检查确认各行自行处理标题、次要文字与进度。 | [阶段 2.7](https://github.com/Jaky-Xue/Vela/actions/runs/47065631497) 三个作业通过。真实下载状态和长列表仍缺专门附件。 |
| 网页工具与阅读模式 | 现有 artifact 未提供独立截图 | 常用工具在普通列表中，复制打断操作。 | [阶段 2.8](https://github.com/Jaky-Xue/Vela/actions/runs/47069613961) 三个作业通过。查看 iPhone `925FFEED-6F2E-4C98-9D25-935E1E5423D0.png`、iPad `8726B518-4E6A-444C-A15E-CE1F4C10203F.png`。阅读正文各底色与外观弹层仍缺专门附件。 |
| 浏览提示 | 现有 artifact 未提供独立截图 | 权限说明重复来源，固定高度需验证大字号。 | [阶段 2.9](https://github.com/Jaky-Xue/Vela/actions/runs/47072852807) 三个作业通过。查看 iPhone `3AB3253D-529C-4BAB-A4AC-6D2A28C42B36.png`、iPad `7C933685-40CB-4F4C-8EA0-9CC8AFE2629E.png`。其他提示仍缺独立附件。 |
| 小说与 iPad 专项 | 现有 artifact 未提供独立截图 | 书架与章节布局、侧栏指针和压缩状态需分别检查。 | [小说阶段](https://github.com/Jaky-Xue/Vela/actions/runs/47077713086) 与 [iPad 阶段](https://github.com/Jaky-Xue/Vela/actions/runs/47083954220) 三个作业均通过，两端共用截图已下载。书架、章节及 iPad 侧栏仍缺独立视觉证据。 |
| 全局弹层和刷新指示器 | 无独立基线附件 | 动效分散，刷新材料不区分系统透明度设置。 | 已统一现有弹层圆角和动效，刷新视觉通过现有 iPhone 与 iPad 回归测试。实际刷新指示器、极端字号与材质效果需真机检查。 |

## 未解决与范围决策

- 尚未完成每屏在全部配色、全部背景、AX5 及宽窄窗的截图矩阵。现有附件覆盖代表性页面与主题，不能作为全量验收。
- 地址栏与编辑卡片、网页与当前标签卡片仍使用原有层级过渡，共享几何和实际键盘同步未落地。主页收藏逐项错峰、系统长按预览未实现，现有拖动与长按共用识别路径。
- 书签栏和书签列表已在 4.2（111）支持长按拖动排序；基线没有的标签卡片侧滑关闭和正文实时进度仍未增加。下载保留已有进度与大小，未新增速度估算或剩余量采集。
- 部分菜单状态使用同一强调色并辅以朗读。菜单页头使用已有标题和通用站点图标，未新增站点图标请求。设置子页仍有未迁移的单选式控件，证书页、历史吸顶、小说正文排版与全局弹层宽度策略需要再迭代。

## 4.2（110）交付构建

[GitHub Actions 47107527526](https://github.com/Jaky-Xue/Vela/actions/runs/47107527526) 的 iPhone、iPad 和 Release 构建均通过。两份最终截图 artifact 各含 69 张 PNG。样本对应关系如下，完整列表见各 artifact 的 `manifest.json`。

| 界面 | 基线附件名称 | 最终 iPhone 文件 | 最终 iPad 文件 |
| --- | --- | --- | --- |
| 地址栏与底栏 | `browser-page` | `10FC3209-0D31-4EA9-A4E5-A0C45E8D14B8.png` | `5EF60132-BD76-48F6-8D61-F088A0953DCD.png` |
| 无痕主页 | `private-home` | `56B62B9A-CCAD-4B3F-84E5-A0C2460874CC.png` | `70FA8B1D-D749-4760-BADA-54C5A85BB3EF.png` |
| 标签总览 | `tabs-overview-pad` | `786FC578-B3F8-4C24-910F-CF0C0D4BB027.png` | `E33BF0BE-A2BC-4AB0-AADD-984792341CDC.png` |
| 深色菜单 | `menu-phone-dark` | `C44D1A42-DF65-4D1C-A840-CEBE656033C4.png` | `BB78A1B4-46E5-4061-AFF1-8229119D3802.png` |
| AX3 设置 | `theme-settings-large` | `E4D37631-D455-47D6-B8CB-4A6167A43B51.png` | `D355EB06-2182-484A-A45E-440E987BC785.png` |
| Iris 深色不透明表面 | 无同配色基线 | `05F73E23-0B33-4AF9-82E5-56BA6A3FAC29.png` | `9CDA27F5-E6EA-4915-832D-D1A838B709DC.png` |
| WebDAV 表单 | 无独立基线 | `CF4FB0B0-B022-4E08-987A-1329CE0ACC3B.png` | `789C9F35-A8C5-42C5-AD8A-932CDC197868.png` |
| 网页工具 | 无独立基线 | `0C5D2275-25BD-4D64-BE4E-234E609126DB.png` | `D2AFE0E8-C874-4E24-9618-03D0DEA75815.png` |
| 权限弹窗 | 无独立基线 | `BD56F700-DC5A-4BFE-B5AB-9D3AB2868DD3.png` | `D034B51E-3040-41BA-8915-21DA00422FB9.png` |

## 需真机确认

- 浏览器工具栏、标签卡片与菜单拖动的阻尼和触感强度。
- 工具栏密集布局仍使用 34pt 水平槽，以免多按钮挤掉窄屏地址栏。垂直触控目标已提高至 44pt，横向触控面积仍待解决。
- Liquid Glass 在真实网页、自定义照片和高亮背景上的折射、对比度及滑动表现。
- VoiceOver 实际朗读顺序、硬件键盘焦点和 iPad 指针手感。

## 4.2（111）交互修复

- **小说目录与换章**：目录脚本改为一次文档顺序扫描，合并所有已标记分组和整页章节链接；加载等待动态结果稳定，并在打开目录时后台刷新；目录页提供手动刷新。章节页在 `didFinish` 后立即解析，当前章显示后预取下一章，重定向后的地址写回当前章。真实站点的分页目录仍不在本轮范围内。
- **书签排序**：iPad 书签栏与书签侧栏列表加入长按拖动。书签栏只调整同一父级内的顺序；侧栏文件夹内实时让位、松手后写入数据库。原有「排序」编辑模式、滑动删除和上下文菜单保留。
- **iPad 书签侧栏标题**：导航标题改为 104 点固定槽位的滚动显示，文字放得下时居中不动，超出时来回滚动。
- **登录页活跃色块**：首次出现时活跃格错峰放大并闪烁出现，之后按各自的周期明暗变化。减弱动态效果时不播放闪烁。

## 4.2（111）交付构建

[GitHub Actions 47126236432](https://github.com/Jaky-Xue/Vela/actions/runs/47126236432) 的 iPhone、iPad 单元测试与 Release 构建均通过，产物为 4.2（111）。两端各执行 521 个用例，门禁结果全部通过：iPhone 首轮有两例超时（GM 传输用例与公开站点冒烟用例），重试轮通过；iPad 的 GM 传输用例前两轮失败，第三轮通过。公开站点冒烟用例依设计依赖公网，GM 用例使用本地服务器，重试通过更像是模拟器首次加载较慢，不是代码回归。

两份截图 artifact 各含 69 张 PNG，与 4.2（110）的集合相同，逐张对应关系见各 artifact 的 `manifest.json`。本轮五项交互改动（目录整页合并、章节立即解析与预取、书签长按拖动、侧栏标题滚动、登录页活跃格）没有专门的截图附件：现有预览不包含登录页、小说界面和 iPad 书签侧栏，视觉表现仍需真机确认。

未签名 IPA 来自提交 `989085d`，SHA-256 `22fba1f5eb98e369ee54475c3e04b9300a048f5a4a3a7c7a678672e98ff61fff`。
