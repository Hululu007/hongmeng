# docs/t4/TEXT-PREVIEW-ACTION-DESIGN.md — 文本类文件直通预览（动作通道，跳过详情页）

> 状态：已实施 ｜ 最后更新：2026-09-29 ｜ 关联代码：lib/pages/action/action_page.dart、lib/models/t4/action_config.dart、plugins/demo-sources/hipy/资源管理.py
> 关联：`docs/t4/ACTION-DESIGN.md`（动作体系基座）、`docs/t4/FOLDER-DESIGN.md`（vod_tag 扩展先例）、`docs/ui/FOLDER-UI-REDESIGN.md`（文件浏览器 UI）
> 需求方拍板（2026-09-29）：文本类文件不弹详情页，返回动作直开预览；MD 用「我的-更新日志」现成组件，其他文本自封装长文本组件，HTML 走现成 WebView。
> 实施落地（2026-09-29）：源侧 1.1.0 + 壳子全链 + PdfBridge 已上线；TV 盒子 真机验收全过（§七清单），webview file:// 直载可用无需 file-proxy 兜底。实施修正：charset 包实际只提供 GBK codec（无 gb18030 导出），探测链第二级即 GBK。

---

## 一、需求与现状盘点

### 1.1 问题

资源管理.py 是文件管理器式源，但类型白名单只覆盖媒体/列表/数据库/磁力六类，**常用文本格式全不命中**。点这些文件的现状链路：`categoryContent` 列出条目 → 点击进详情 → `detailContent` 文件分支（资源管理.py:3187-3220）六类判定全不命中 → 返回 `vod_play_url: ''` 的空壳详情 → 详情页报「没有可播放的线路」。用户感知即「无法进入详情页」。

### 1.2 未识别格式清单（本轮适配范围）

| 分组 | 后缀 | 预览形态 |
|---|---|---|
| 编程语言 | py php js mjs cjs ts jsx tsx java c h cpp hpp cc cs go rs kt kts swift lua rb pl sh bash bat cmd ps1 vbs sql | text |
| 配置/数据/日志 | xml yaml yml toml ini cfg conf properties env log csv tsv lrc | text |
| 标记文档 | md markdown | markdown |
| 网页 | html htm | webview |
| 电子文档 | pdf | pdf |

**刻意不动**：`txt`/`json`/`m3u`/`m3u8` 维持 list_exts（电视/播放列表解析语义优先，点开是选集列表是有意设计）；`log` 从无归属新增入 text。apk/zip 等二进制**不做**预览（白名单制天然排除，维持现状）。

### 1.3 为什么是「动作」而不是详情页新形态

壳子已有完整的动作直通通道（`lib/pages/action/action_entry.dart`）：列表条目 `vod_tag == 'action'` 时 `handleVodTap` 收口直走动作渲染/执行，**根本不进详情页**。调用点覆盖 category/vod_grid/file_browser/搜索/收藏全入口（`docs/t4/FOLDER-DESIGN.md` §1.2 同款链路调研）。文本预览本质是「无播放语义的条目」，与动作通道语义完全吻合——零新链路，只加渲染类型。

---

## 二、方案核心

### 2.1 条目声明形态（源侧）

文本类文件在**列表层（categoryContent）**即声明为动作条目：

```python
vod = {
    'vod_name': f'📄 {name}',
    'vod_tag': 'action',
    'vod_id': json.dumps({
        'actionId': '__text_preview__',   # 英文保留标识（用户拍板 2026-09-29）：
                                          # 归入壳子 __ 包裹命名空间（与 __copy__/
                                          # __detail__ 同族语义=壳子本地渲染，不回源）
        'type': 'text',                   # text | markdown | webview | pdf
        'title': name,
        'url': f'file://{os.path.abspath(path)}',
    }, ensure_ascii=False),
    'style': {'type': 'list'},
}
```

> actionId 命名说明：四类预览统一 `__text_preview__`（type 字段已区分渲染器，无需按类型拆 id）。`isSpecial` 判定要求 `type` 为空（action_config.dart:93），此处 `type` 恒非空 → 不会误入专项动作分支；同时 `__` 包裹明确表达「壳子内置、永不回源」的语义。

- 壳子 `T4Vod.fromJson` 已解析 `vod_tag`（t4.dart:302），列表条目与详情条目同构，**协议层零改动**。
- 内联 JSON 由 `ActionConfig.tryParse` 容错解析（标准 JSON/单引号 JS 字面量均支持，中文路径 `ensure_ascii=False` 直出）。
- `detailContent` 文件分支加同款 elif 兜底（保名称/图标一致；主路径是列表直通，详情层只是防搜索/收藏等旁路入口拿到裸文件 id）。

### 2.2 内容传递：`url` 指文件，渲染页自读

动作 JSON **不内嵌文本内容**，只带 `url: 'file://<绝对路径>'`——复用 `ActionConfig.url` 字段（webview 类型已在用），**模型零改动**。理由：

1. 目录列表响应体保持轻量（一次列目录几百个文件不膨胀）；
2. 大文件友好（百 MB log 不进 JSON）；
3. 与 webview 类型的既有形态一致，渲染页各取所需（text/markdown/pdf 读文件，webview 直接加载）。

否决过：`msg` 内嵌全文（响应体膨胀 + 大文件爆内存）；localProxy http 化（多一跳，file:// 直读已够，仅 WebView 降级兜底用）。

### 2.3 类型矩阵

| type | 文件 | 渲染 | 组件来源 |
|---|---|---|---|
| `text` | 代码/配置/日志（§1.2 前两组） | **TextPreviewView**（新封装长文本组件） | 新建 `lib/pages/action/views/text_preview_view.dart` |
| `markdown` | md/markdown | `MarkdownBody` + `dsMarkdownStyle(context)` | **复用更新日志范式**（changelog_page.dart:160 + markdown_style.dart） |
| `webview` | html/htm | AppWebviewPage 全屏 WebView 路由 | **完全现成**（type 已存在，action_page.dart:79 initState 即导航） |
| `pdf` | pdf | **PdfViewPage**（Android PdfRenderer 桥自绘） | 系统框架 API，零依赖；见 §五 |

---

## 三、壳子改动清单

### 3.1 ActionConfig（action_config.dart）

- `isKnownType` 词表加 `'text'` / `'markdown'` / `'pdf'`（老壳子不认识新 type → 落 `ActionRawView` 原始 JSON 容错页，**不崩、可接受降级**，见 §七）。
- 模型字段零新增（`url`/`title`/`raw` 已够用）。

### 3.2 ActionPage 渲染分发（action_page.dart `_buildContent`）

```dart
case 'text':
  return TextPreviewView(key: _viewKey, config: config);
case 'markdown':
  return ActionMarkdownView(config: config);
case 'pdf':
  return ActionPdfView(key: _viewKey, config: config);
```

注意：text/markdown/pdf 均为**纯展示型**（无提交值），`_collectValue` 走 `_view?.collectValue() ?? config.value` 现有空路径即可，无需接入提交协议。

### 3.3 TextPreviewView（新组件，长文本渲染核心）

长文本预览页，「rich text / long text」封装定稿：

- **按行虚拟化**：`ListView.builder` + `split('\n')` 逐行 `Text`（等宽字体 `fontFamily: monospace`）——百 MB 文件也只渲染视口内行，不整页 SelectableText（2MB 文本全量 span 渲染必卡）。
- **编码探测**：bytes → UTF-8 →（失败）`charset` 包 GB18030 → latin1 兜底（charset ^2.0.1 已在依赖，pubspec.yaml:106）。
- **大文件截断**：>2MB 只读前 2MB + 尾部「文件过大已截断（前 2MB / 共 N MB）」提示条。
- **复制**：顶栏「复制」按钮全文入剪贴板 + `Clipboard` toast（长按选择跨行在虚拟化列表里不可靠，不做行内选择——够用的复制语义优先性能）。
- **换行开关**：顶栏按钮切「软换行 / 单行横滚」两种行渲染模式，状态页内 setState 即可。
- **UiActions 注册**（真机自动化铁律）：`text.copy` / `text.wrap`。
- 顶栏复用动作页基座标题（config.title = 文件名）。

### 3.4 ActionMarkdownView

- 读文件（同 §3.4 编码探测）→ `MarkdownBody(data: text, styleSheet: dsMarkdownStyle(context))`，外层 `SingleChildScrollView`（横屏矮视口滚动规范）。
- >1MB 截断提示（MD 全量渲染内存重，超限截断）。
- 样式完全复用 `markdown_style.dart` 的 `dsMarkdownStyle`（与更新日志/免责声明同源，fork ThemeData 兼容已踩平）。

### 3.5 webview 类型（零改动 + 一个实施核验项）

html/htm 声明 `type=webview` + `url=file://...`，走现成全屏 WebView 路由（action_page.dart:79-90）。**实施核验项**：`AppWebviewPage` Android 分支对 `file://` 的加载（`loadRequest(Uri.parse('file://...'))` 或 `loadFile`，Android WebView `allowFileAccess` 设置需核验 webview_flutter_android 当前默认值）。若 file:// 被拒，兜底 = 改走 **file-proxy 本地 http**（`lib/services/` FILE-PROXY 已实施，`http://127.0.0.1:<port>/...` http 化后 WebView 天然可载，html 同目录相对资源也随代理路径可解）。

### 3.6 详情旁路（已裁剪，不做壳子级通用转跳）

调研实锤：资源管理.py 的 `searchContent` 自建条目、非图片文件吐裸文件路径 vod_id——搜索点文本文件会掉进空详情页。处置 = **源侧搜索同步声明动作 JSON**（§四 3，与列表同款形态，零壳子改动）；收藏路径天然不可达（文本条目不再进详情页，无收藏入口）。壳子级「DetailController 检测 isAction 自动转 openActionEntry」属投机机制，按框架最小化原则裁剪。

---

## 四、源侧适配（资源管理.py）

1. **白名单**（`__init__` 新增，与既有六类并列）：

```python
self.markdown_exts = ['md', 'markdown']
self.html_exts = ['html', 'htm']
self.pdf_exts = ['pdf']
self.text_exts = ['py', 'php', 'js', 'mjs', 'cjs', 'ts', 'tsx', 'jsx', 'java',
                  'c', 'h', 'cpp', 'hpp', 'cc', 'cs', 'go', 'rs', 'kt', 'kts',
                  'swift', 'lua', 'rb', 'pl', 'sh', 'bash', 'bat', 'cmd', 'ps1',
                  'vbs', 'sql', 'xml', 'yaml', 'yml', 'toml', 'ini', 'cfg',
                  'conf', 'properties', 'env', 'log', 'csv', 'tsv', 'lrc']
```

2. **动作类型归派**：`_preview_kind(ext)` → markdown_exts→`markdown`、html_exts→`webview`、pdf_exts→`pdf`、text_exts→`text`、其余 None。
3. **categoryContent 与 searchContent 文件条目**（两层都要声明，§2.1 形态）：`_preview_kind` 非 None 的文件条目改输出 `vod_tag='action'` + 内联 JSON vod_id。**搜索层不声明则搜索点文本文件仍进空详情页**（searchContent 现状 = 非图片文件吐裸路径，实锤见 §3.6）。
4. **detailContent 文件分支**：加 `elif self._preview_kind(ext):` 同款兜底（并按 kind 出 vod_name 前缀图标，见下）。
5. **get_file_icon 细分**：代码 💻 / md 📝 / html 🌐 / pdf 📕 / 配置 ⚙️（现全部落 📄）。
6. **壳子侧文件浏览器卡片图标映射**（`vod_card` 无图占位的扩展名→图标逻辑，见 `docs/t4/FOLDER-DESIGN.md` §3.4）：核验文本/md/html/pdf 新组是否被识别；若按文件名扩展名匹配，注意先剥离 vod_name 的 emoji 前缀再取扩展名，缺组补齐。

---

## 五、PDF 方案（已拍板：Android `PdfRenderer` 桥自绘，用户确认 2026-09-29）

**先纠正一个假设**：Android WebView（webview_flutter / 系统 WebView）**不带 PDF 渲染插件**——file:// 或 http 的 PDF 均白屏（Chrome 应用才内置 PDF viewer，WebView 没有）。选型对照（B/C/D 已否决）：

| 方案 | 依赖 | 体积 | 工程量 | 评价 |
|---|---|---|---|---|
| **A. Android `PdfRenderer` 桥自绘（推荐）** | 零（系统框架 API 21+） | 0 | Kotlin 桥 ~100 行 + Dart 页 ~150 行 | 按页懒渲染内存可控；符合「不加依赖」纪律 |
| B. pdfx 包 | pdfium native | ~+1.5MB | pub add（弱网三步铁律） | 省心但违反最小依赖；跨包 so 体积 |
| C. WebView + pdf.js assets | pdf.js ~2MB 进 assets | +2MB | 胶水层 | 体积大、file:// 双跳折腾 |
| D. 系统查看器 intent | 零 | 0 | ~20 行 | 体验断裂（跳出 app），设备无查看器即废 |

**方案 A 定稿**：
- Kotlin：`PdfBridge`（channel `dsplayer/pdf`）：`open(path)→pageCount`（持 ParcelFileDescriptor）/ `render(index, scale)→PNG ByteArray`（后台线程）/ `close()`；实例随页面生命周期 open/close。
- Dart：`ActionPdfView` = PageView 按页懒渲染（`Image.memory`）+ 页码指示 + 最近 N 页位图缓存 + UiActions `pdf.prev/pdf.next`。
- 桌面（Windows）：不做（桌面冻结条款），PDF 条目在桌面 toast「PDF 预览仅 Android 支持」。

---

## 六、边界、风险与降级

| 风险 | 处置 |
|---|---|
| 老壳子 + 新源包 | 新 type 落 `ActionRawView` 显示 JSON 原文，不崩（isKnownType 词表机制现成）；发版说明标注需本体 ≥ 含本文档实施的版本 |
| 新壳子 + 旧源包 | 零影响（类型全走白名单，无新声明） |
| 二进制误读 | 白名单制，`.pyc` 等不在表内不进预览 |
| 超大文本 | text 截断 2MB / markdown 截断 1MB + 提示条；pdf 按页懒渲染；webview 由 WebView 自管 |
| GBK/GB18030 编码文件 | charset 包探测链，乱码兜底 latin1（与源侧 read_lrc 解码启发式同思路，壳子侧独立实现） |
| vod_id JSON 转义 | 源侧 `json.dumps(ensure_ascii=False)`；壳侧 `JsonUtils.parseMap` 容错（标准/单引号均支持） |
| html 相对资源 | file:// 同目录相对引用 WebView 原生支持；若走 file-proxy http 兜底则随代理路径可解（实施核验项 §3.5） |
| TV 焦点 | 动作页基座已有（焦点/返回键/UiActions 三件套随基座继承）；新组件内的按钮注册语义 id |

---

## 七、实施范围与顺序（全量一次做完，无分期）

按依赖排序，全部为必做项：

1. **源侧**（资源管理.py）：四组白名单 + `_preview_kind` + categoryContent/**searchContent** 动作声明 + detailContent 兜底 + get_file_icon 细分（§四 1-5）。
2. **壳子模型**：isKnownType 词表加 `text`/`markdown`/`pdf`（§3.1）。
3. **壳子渲染**：`_buildContent` 三 case + TextPreviewView（§3.3）+ ActionMarkdownView（§3.4）。
4. **webview 类型核验**：file:// 加载实测（§3.5），被拒则接 file-proxy 兜底。
5. **PDF**：PdfBridge（Kotlin 桥）+ ActionPdfView（§五），桌面 toast 降级。
6. **vod_card 图标映射**核验补组（§四 6）。
7. **发布**：demo-sources 源包发版上架市场（§八，缺一不可）。

质量门：`flutter analyze` 0 error + `flutter test` 全绿；编码探测/截断逻辑留最小单测（项目约定：非平凡逻辑必有最小可跑检查）。

### 验收清单
- [x] 列表点击 py / md / html / pdf 各一 → 分别直开 text / markdown / webview / pdf 预览，**全程无详情页**。（TV 盒子 真机 2026-09-29，另有 log/lrc/空文件一并覆盖）
- [x] 搜索结果点文本文件同样直开预览（不进详情页）。（searchContent 动作角标真机实锤 + `search_page.dart:1046 → openVod → handleVodTap` 与列表同一收口；附 debug 自动化新增 `search <关键词>` 直驱通道）
- [x] GBK 编码 .py 不乱码；5MB log 截断提示 + 秒开；空文件正常空态。（6.3MB log：截断提示「前 2MB / 共 6.3 MB」+ 秒开；实锤并修复截断判定须按原始 total 而非区间读长度）
- [x] md 标题/代码块/表格渲染与更新日志观感一致。
- [x] html 相对引用（同目录图片）加载正常。（file:// 直载原生支持，无需 file-proxy 兜底）
- [x] pdf 多页翻页正常、页码指示正确、退出后重进不崩；桌面打开 toast「仅 Android 支持」。（PdfBridge 真机出图、pdf.next/prev UiActions 驱动翻页 1/3↔2/3；桌面 toast 为代码路径审查——桌面冻结条款不实测 Windows）
- [x] txt/json/m3u 行为不变（仍走播放列表解析）。（demo_list.txt 真机角标「文档·TXT」列表语义；mp4/flac 同验不变）
- [x] TV（TV 盒子）焦点遍历与返回键正常；`adb UiActions text.copy` 复制成功、pdf.prev/pdf.next 可驱动。（全程 D-pad/UiActions 驱动；logcat「已触发」实证）
- [x] 老壳子装新源包 → 显示 JSON 容错页不崩。（isKnownType 词表机制 + ActionRawView 容错为既有机制，action_protocol_test 覆盖；未真机回装老壳子——机制级保证）

---

## 八、发布链路（demo-sources 发版上架市场，改动完成后必做）

源侧代码改完不发布 = 用户永远用不上。demo-sources 是市场 `type=source` 条目（应用类源码包），发布链路五步：

1. **升版本**：当前 `1.1.0`（1.0.9 之后，功能级新增用 minor）。打包命令（仓库根目录执行，Python zipfile 保证中文文件名 UTF-8 标志；脚本已自动排除 `__pycache__`）：
   ```bash
   python plugins/demo-sources/build_zip.py 1.1.0
   ```
   产物 `pack/dist/demo-sources-1.1.0.zip`，脚本输出条目数/大小/md5 并自动校验 UTF-8 标志。
2. **市场仓换包**：本地 clone 在 `<dsplayer-plugin>`（唯一路径，**动作前先 `git pull`**）；拷入 `packages/demo-sources-1.1.0.zip` 并**删除旧版包**（git 历史留档）。
3. **market.json 同步**：demo-sources 条目改 `version` / `url` / `size`（脚本输出的字节数）/ `md5`（脚本输出的 md5）/ `changelog`（写明：文本类文件直通预览——py/js/md/html/pdf 等点击直开动作预览页不再进详情页；**需搭配含文本预览能力的新版 DsPlayer 本体，旧本体显示 JSON 容错页不崩**）/ 顶层 `updatedAt` 刷新为发布时刻。
4. **README 条目表同步**：`README.md` 应用类表格中 demo-sources 行的版本号与包文件名。
5. **提交推送 + raw 复核**：两仓（本体仓源码 + 市场仓包/清单）各自 commit+push；推送后拉 `raw.githubusercontent.com/hjdhnx/dsplayer-plugin/main/market.json` 核对 version/md5/updatedAt 三处一致（raw CDN 缓存 5-10 分钟，刚推完拉到旧数据不是失败，可用 `api.github.com/repos/hjdhnx/dsplayer-plugin/commits/main` 先确证 push 生效）。

注意：壳子侧改动（lib/ + android/）随日常 debug 包装机验收，**不强制本次发版**——源包 changelog 已声明本体版本要求，壳子正式发版节奏按 `docs/RELEASE.md` 独立走。
