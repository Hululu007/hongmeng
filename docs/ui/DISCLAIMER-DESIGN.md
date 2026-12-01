# 免责声明功能设计（「我的」入口 + 阅读页 + 已读记忆）

> 状态：已实施 ｜ 最后更新：2026-09-20 ｜ 关联代码：lib/pages/profile/profile_page.dart

## 一、背景与目标

- 仓库根目录已落库 [DISCLAIMER.md](../../DISCLAIMER.md)（十三条完整条款，README 已关联），但 App 内没有任何入口让用户读到它。
- 参考成品 app（peekpro）的既有形态：设置列表「免责声明」条目（图标 + 标题 + 副标题「使用前请阅读完整条款」+ 箭头）→ 阅读页（AppBar 居中标题 + 滚动正文 + 底部「✓ 我已阅读并理解」描边胶囊按钮）。
- 目标：在 DsPlayer「我的」页提供同功能入口与阅读页，视觉走「放映手册」令牌（纸白底 + 影院朱红），交互最简。

## 二、功能定义

| 能力 | 说明 |
|---|---|
| 入口行 | 「我的」页底部「更 多」菜单组内、「设置」行上方新增「免责声明」行；双行结构（标题 + 副标题「使用前请阅读完整条款」）+ 箭头 |
| 阅读页 | 全屏二级页：AppBar 返回 + 居中标题「免责声明」；正文按「章节标题 + 编号条款」滚动展示全部十三条 |
| 确认按钮 | 正文末尾描边胶囊按钮「我已阅读并理解」（前置 ✓ 图标）；点击写 Pref 记录已确认 + toast「感谢确认」+ 返回 |
| 已读记忆 | 已确认后再进入：按钮转为已确认态（主色填充、文案「已确认」、不可再点）；底部副文案显示确认状态 |

## 三、交互与状态

- **未确认**（默认）：按钮描边态（主色描边 + 主色文字），可点。
- **已确认**：按钮填充态（`bg: primary` / `text: white`）、文案「已确认」、`onTap: null` 禁用；入口行样式不变（不做未读红点，保持与参考 app 一致的克制）。
- **条款升版**：条款数据带版本常量 `kDisclaimerVersion`（初始 `1`）；Pref 存「确认时的条款版本」。条款内容实质性修订时手动 +1，二者不等即视为未确认，按钮回到可点态。升级已确认用户的重新提醒**不做主动弹窗**（下次自行进入时自然看到可点按钮）。
- **返回**：系统返回 / AppBar 返回随时可走，不强制读完（阅读页是展示性质，非门禁）。

## 四、UI 规格

### 入口行（profile_page 底部菜单组）

```
┌──────────────────────────────────────────┐
│ [🛡]  免责声明                        ›  │
│       使用前请阅读完整条款               │
├──────────────────────────────────────────┤  ← 上邻「清理图片缓存」行，下邻「设置」强调行
```

- 位置：`_buildMenuGroup` 的「更 多」组，插在 `_cacheRow` 与「设置」强调行之间。
- 图标：`Icons.verified_user_outlined`（合规感，与现有行一致的 30×9r 灰底图标盒）。
- 结构：现有 `_menuRow` 增加可选 `subtitle` 参数（null 时维持现单行高度 52，有副标题时高度 ~60、标题 14px + 副标题 11px `cs.outline`）；「清理图片缓存」行不受影响。

### 阅读页（DisclaimerPage）

- AppBar：标题「免责声明」**居左紧跟返回键**（全 App 二级页惯例，不用 centerTitle）。
- 正文：`ListView`（章节 = 13px w600 `text1`，条款 = 14px/1.7 `text2`；段间距 10，节间距 22）；首行顶部放一段居中的说明引导（13px `text3`：「请在使用本软件前仔细阅读以下全部条款」）。
- 底部按钮：`StadiumBorder` 描边胶囊，高 44，左右边距 20，底部 SafeArea padding；✓ 图标 + 文案「我已阅读并理解」。
- 按钮上方一行居中灰字（12px `text3`）：未确认「使用即表示您已理解并同意受其约束」/ 已确认「您已确认阅读《DsPlayer 免责声明》」。

## 五、技术方案

| 项 | 方案 |
|---|---|
| 渲染 | `flutter_markdown_plus`（官方 flutter_markdown 的指定延续 fork，活跃维护，2026-07 仍在发版；SDK `^3.4.0` 兼容 Dart 3.13）。依赖仅 markdown/meta/path 纯 Dart 包 |
| 条款数据 | **单一来源**：根目录 [DISCLAIMER.md](../../DISCLAIMER.md) 直接声明为 pubspec asset（`- DISCLAIMER.md`，仓库展示与 App 内阅读同一份文件，零人工同步）。页面 `FutureBuilder` 读 asset 文本交 Markdown 渲染 |
| 页面 | `lib/pages/profile/disclaimer_page.dart`：`DisclaimerPage`，`MarkdownBody`（可选样式表映射「放映手册」令牌：标题 `text1`、正文 `text2`）+ 底部确认按钮 |
| 路由 | `Routes.disclaimer` + GetPage，从 profile 入口 `Get.toNamed` |
| 已读存储 | `StoragePref` 新 key `disclaimerAckVersion`（int，默认 0 = 未确认）；确认时写 `kDisclaimerVersion` |
| UiActions | `profile` scope 增 `profile.menu.disclaimer`；新 `disclaimer` scope 注册 `disclaimer.ack`（自动化禁坐标铁律） |

### 体积评估（flutter_markdown_plus）

markdown 解析器 + 渲染层均为纯 Dart，AOT 后合计约 **0.15–0.3 MB**（libapp.so 未压缩口径），APK zip 压缩后净增约 **0.1–0.2 MB**，相对 arm64 本体 20.8MB **<1%**。实施时以前后两次 `flutter build apk --release --no-pub` 对比 libapp.so 实测回填本节数字。

### changelog 复用（引入 md 渲染的第二消费点）

后续「更新日志」页复用同一渲染器：发版三件事顺手多一步——把 `docs/changelog/v<版本>.md` 拷入 `assets/changelog/`，页内按版本倒序列表 + MarkdownBody 展示。届时免责声明与更新日志共享同一套渲染样式表，本次引入的依赖即摊薄。

## 六、明确不做（边界）

- **首次启动强制同意弹窗**：参考 app 无此交互，强打扰；若日后合规需要，在启动流程加 `Pref.disclaimerAckVersion == kDisclaimerVersion` gate 即可，本设计不预埋。
- **入口未读红点 / 强制滚动到底才能确认**：均为加戏，不做。
- ~~不引 Markdown 渲染库~~（2026-09-17 反转）：更新日志确定入壳后，免责声明 + changelog 两个消费点摊薄依赖成本，改走 `flutter_markdown_plus`，条款数据同步升级为 asset 单一来源（见 §五）。

## 七、验收清单

1. 「我的」页「更 多」组出现「免责声明」行（双行、副标题正确），点击进入阅读页。
2. 阅读页十三条章节完整、排版与原型一致；底部按钮未确认态可点。
3. 点击确认 → toast「感谢确认」→ 返回；再次进入按钮为「已确认」填充禁用态。
4. 杀进程重进已读态保持（Hive/Pref 持久化生效）。
5. `profile.menu.disclaimer` / `disclaimer.ack` 两个语义 id 可经 DebugAutomation 触发。
6. 深色主题下阅读页排版与对比度正常（正文 `text2`、按钮夜场用提亮主色）。
