# 输入框统一 Clearable（清除按钮）设计文档

> 状态：已实施 ｜ 最后更新：2026-09-15 ｜ 关联代码：lib/pages/common/clearable_text_field.dart
> 关联：`docs/ROADMAP.md`（任务调度）；实施前请先在本文件确认方案后再排期。

---

## 1. 背景与目标

项目中输入框（搜索框、过滤框、表单字段）共 **33 处**，全部为裸 `TextField`（`TextFormField` / `SearchAnchor` 均为 0 处），散落在 15 个文件中，无任何共享封装。其中仅 4 处手写了「有值时显示清除按钮」，且图标、尺寸、着色、点击行为互不一致。

目标：提供统一的 clearable 能力——**输入框内有值时显示清除按钮，点击一键清空并联动刷新**，行为与观感全站一致（对标网页组件的 `clearable` 属性）。

非目标：不重构表单校验体系，不改动各页面的过滤/搜索业务逻辑。

---

## 2. 现状盘点

### 2.1 类型分布

| 类型 | 定义 | 数量 | 说明 |
|---|---|---|---|
| **A 实时过滤/搜索型** | 输入即触发列表过滤或搜索 | ~12 处 | clearable **核心收益区**：一键复位列表 |
| **B 表单录入型** | 弹窗/编辑表单字段，提交时才取值 | ~21 处 | 部分启用（见 §4 决策表） |
| **C 命令/动作型** | 如 webview 执行 JS、脚本输入 | 0 处 | 当前不存在 |

**关键陷阱**：A 类中有 10 处**没有 controller**，仅靠状态变量（`_keyword` / `_query` / `_searchOnline` / `_searchLocal` / `_filter` 等）+ `onChanged` 驱动过滤。清除时若只清文本不同步重置状态变量并刷新，**列表不会复位**——这是统一 clearable 最容易踩的坑，组件设计必须内建解决（见 §3.3）。

### 2.2 全量清单（33 处）

> 行号为 2026-09-10 盘点值，实施时以实际代码为准。

#### A 类：实时过滤/搜索型（clearable 必改）

| # | 位置 | 功能 | controller 情况 | 已有清除 | 清除时需联动 |
|---|---|---|---|---|---|
| 1 | `pages/action/global_action_sheet.dart:125` | 动作/站源搜索 | 无 controller，`_keyword` 状态变量 | 无 | 重置 `_keyword` + setState + 写回 `Pref` |
| 2 | `pages/action/action_views.dart:970` | 多选项弹窗-搜索选项 | 无，`_filter` 状态变量 | 无 | 重置 `_filter` + setState |
| 3 | `pages/common/site_picker_sheet.dart:280` | 站点选择器-搜索源 | `_searchCtrl`（StatefulWidget 字段） | 无 | 重置 `_keyword` + `Pref.setSitePickerKeyword` + setState |
| 4 | `pages/shelf/shelf_page.dart:220` | 书架搜索（AppBar 内 inline） | `_searchCtrl` | 无 | `clear()` + setState（body 按 text 过滤） |
| 5 | `pages/plugins/py_sources_page.dart:670` | 在线源搜索 | 无，`_searchOnline` 状态变量 | **有**（Icons.clear 16） | 重置 `_searchOnline` + setState |
| 6 | `pages/plugins/py_sources_page.dart:721` | 本地源搜索 | 无，`_searchLocal` 状态变量 | **有**（Icons.clear 16） | 重置 `_searchLocal` + setState |
| 7 | `pages/search/search_source_sheet.dart:93` | 搜索源选择 sheet | 无，`_query` 状态变量 | 无 | 重置 `_query` + setState |
| 8 | `pages/search/search_page.dart:95` | 搜索页主关键词 | `_textController` + GetX `keyword` | **有**（Icons.close_rounded 18） | `clear()` + `controller.clearKeyword()` |
| 9 | `pages/reader/widgets/chapter_picker_sheet.dart:162` | 下载选章-搜章节名 | `_searchCtrl` | 无 | `clear()` + setState |
| 10 | `pages/reader/widgets/reader_chapter_sheet.dart:101` | 阅读器章节跳转搜索 | `_ctrl` | 无 | `clear()` + setState 经 `_filtered` |

#### B 类：表单录入型（按 §4 决策选择性启用）

| # | 位置 | 功能 | multiline | 已有清除 |
|---|---|---|---|---|
| 11 | `pages/action/action_views.dart:531` | 动作单字段输入（ActionInputView） | 否 | **有**（Icons.cancel_rounded 18，连带清 `_error`） |
| 12 | `pages/action/action_views.dart:684` | 动作多字段表单第 i 项 | 视 `item.isMultiLine` | 无（suffix 被「选择」按钮占用） |
| 13 | `pages/action/action_webview_page.dart:99` | Basic Auth-用户名 | 否 | 无 |
| 14 | `pages/action/action_webview_page.dart:104` | Basic Auth-密码（obscureText） | 否 | 无 |
| 15 | `pages/vod/widgets/push_sheet.dart:65` | 推送链接输入 | 是（3 行） | 无 |
| 16 | `pages/plugins/py_sources_page.dart:254` | 编辑本地源-源名称 | 否 | 无 |
| 17 | `pages/plugins/py_sources_page.dart:280` | 编辑本地源-ext 配置 | 否 | 无 |
| 18 | `pages/settings/sniff_rules_page.dart:73` | 嗅探规则-多行正则 | 是（6 行） | 无 |
| 19 | `pages/settings/parse_manage_page.dart:244` | 一键探活-超时秒数 | 否 | 无 |
| 20 | `pages/settings/parse_manage_page.dart:318` | 导入解析器-粘贴 JSON | 是（10 行） | 无 |
| 21 | `pages/settings/parse_manage_page.dart:554` | 解析器-名称 | 否 | 无 |
| 22 | `pages/settings/parse_manage_page.dart:565` | 解析器-URL | 否 | 无 |
| 23 | `pages/settings/parse_manage_page.dart:617` | 解析器-自定义平台标识 | 否 | 无 |
| 24 | `pages/settings/parse_manage_page.dart:636` | 解析器-请求头 JSON | 是（4 行） | 无 |
| 25 | `pages/reader/widgets/chapter_picker_sheet.dart:129` | 下载选章-起始章 | 否 | 无 |
| 26 | `pages/reader/widgets/chapter_picker_sheet.dart:144` | 下载选章-结束章 | 否 | 无 |
| 27 | `pages/settings/tabs/site_manage_tab.dart:594` | 接口名称+地址-地址 | 是（3 行） | 无 |
| 28 | `pages/settings/tabs/site_manage_tab.dart:605` | 接口名称+地址-名称 | 否 | 无 |
| 29 | `pages/settings/tabs/site_manage_tab.dart:678` | 手动添加源-名称 | 否 | 无 |
| 30 | `pages/settings/tabs/site_manage_tab.dart:682` | 手动添加源-T4 地址 | 否 | 无 |
| 31 | `pages/settings/tabs/player_tab.dart:208` | 自定义 User-Agent | 是（2 行） | 无 |
| 32 | `pages/settings/tabs/player_tab.dart:237` | 代理模板 | 是（3 行） | 无 |
| 33 | `pages/settings/tabs/player_tab.dart:435` | 数值项（_numberTile） | 否 | 无 |

### 2.3 已有 4 处清除实现——样式全面不一致（反面教材）

| 位置 | 图标 | 尺寸 | 颜色 | density | 清除行为 |
|---|---|---|---|---|---|
| action_views.dart:564 | `Icons.cancel_rounded` | 18 | `cs.outline` | compact | 清 `_text` + 清 `_error` |
| py_sources_page.dart:676 | `Icons.clear` | 16 | 默认 | 无 | `setState(=> _searchOnline='')` |
| py_sources_page.dart:727 | `Icons.clear` | 16 | 默认 | 无 | `setState(=> _searchLocal='')` |
| search_page.dart:132 | `Icons.close_rounded` | 18 | 默认 | compact | `clear()` + `clearKeyword()` |

三套图标、两种尺寸、着色时有时无。统一组件落地后这 4 处全部替换删除。

---

## 3. 设计方案

### 3.1 方案比选

| 方案 | 思路 | 结论 |
|---|---|---|
| A. 逐处手写 suffixIcon | 现状模式的推广 | ❌ 33 处 × 值监听/刷新联动，重复代码量最大，且无 controller 的 10 处每处都要手写状态复位，必然继续漂移 |
| B. 统一包装组件 `ClearableTextField` | 新建共享组件，内部封装「值监听 → 显隐清除按钮 → 清除回调」 | ✅ **采用**。一处收敛显隐逻辑、样式、无障碍；调用方迁移成本 = 换个类名 |
| C. 全局 InputDecorationTheme | 主题层全局注入 suffixIcon | ❌ 不可行：清除按钮显隐依赖**每个输入框各自的 controller 值**，主题层无法感知；且会污染所有装饰字段 |

### 3.2 组件设计：`ClearableTextField`

位置：`lib/pages/common/clearable_text_field.dart`（与 VodCard/ErrorRetry 等业务共享组件同层）。

```dart
class ClearableTextField extends StatefulWidget {
  const ClearableTextField({
    super.key,
    // —— 核心两种用法（二选一）——
    this.controller,        // 用法一：外部传入 controller（B 类表单 / 已有 controller 的 A 类）
    this.initialValue,      // 用法二：无 controller 的状态变量字段，组件内部自持 controller
    // —— 联动 ——
    this.onChanged,         // 与原 TextField.onChanged 语义一致
    this.onClear,           // 清除按钮点击的额外副作用（可选）；不传时自动补偿调 onChanged('')
    this.onSubmitted,
    // —— 显隐控制 ——
    this.clearable = true,  // 总开关；false 时退化为普通 TextField
    // —— 其余透传 TextField 常用参数 ——
    this.decoration, this.obscureText, this.maxLines, this.minLines,
    this.keyboardType, this.textInputAction, this.autofocus,
    this.prefixIcon, this.style, this.enabled, this.focusNode,
  };
}
```

**内部行为**：

1. `initState` 监听 controller（用法二自建并负责 dispose），值由空 ↔ 非空翻转时重建显隐（用 `ValueListenableBuilder` 或 controller listener + 局部 setState，避免整页 setState）。
2. 清除按钮点击：
   - `controller.clear()`（保持光标位置逻辑简单化：清空后光标归零）；
   - **统一走 `onChanged('')`** ——保证无 controller 的 A 类字段「状态变量重置 + 列表复位」自动复现，与手输删空的路径完全一致；
   - 再回调 `onClear()`（如 search_page 需额外 `clearKeyword()`、action_views 需清 `_error` 的场景）。
3. 显隐条件：**有值即显示**（移动端无 hover，不做 focus/hover 条件），无值时以 `SizedBox.shrink()` 占位避免宽度跳动。

### 3.3 两种用法的迁移范式

**用法一（有 controller）**——B 类及 #3/4/8/9/10：

```dart
// 迁移前
TextField(controller: _searchCtrl, onChanged: (_) => setState(() {}))
// 迁移后：仅换类名，行为不变
ClearableTextField(controller: _searchCtrl, onChanged: (_) => setState(() {}))
```

**用法二（无 controller 的状态变量字段）**——#1/2/5/6/7：

```dart
// 迁移前：onChanged 里 setState 状态变量
TextField(onChanged: (v) => setState(() => _searchOnline = v))
// 迁移后：组件内自持 controller，每次变化回调出去；清除时组件自动走 onChanged('')
ClearableTextField(initialValue: _searchOnline,
    onChanged: (v) => setState(() => _searchOnline = v))
```

> 注意：用法二中外部状态变量是唯一事实来源时（如 `initialValue` 只在首次生效），若外部还会反向重置（如「重置筛选」按钮），需让组件暴露 `GlobalKey` 或改传 controller。**盘点范围内 10 处均无外部反向重置场景**，用法二已够用；若实施中发现例外，升级为用法一即可。

### 3.4 视觉与交互规范（统一目标值）

| 项 | 规范 |
|---|---|
| 图标 | `Icons.cancel_rounded`（Material 3 填充圆，语义最贴近「清空」） |
| 尺寸 | 图标 18，IconButton `visualDensity: compact` + `constraints: BoxConstraints(minWidth: 32, minHeight: 32)`（保证点击区 ≥ 32px） |
| 颜色 | `Theme.of(context).colorScheme.onSurfaceVariant`（替代现在一部分用的 `cs.outline`，对比度更好） |
| 语义 | `tooltip: '清除'` + `Semantics(label: '清除')`，读屏可用 |
| 动效 | 无需动画；显隐用占位切换即可（避免 suffix 宽度抖动） |
| 外壳兼容 | 组件只接管 `suffixIcon` 槽位；`decoration` 其余部分由调用方透传，三种现有外壳（填充胶囊 / OutlineInputBorder 表单框 / shelf 的 inline 无边框）天然兼容 |
| 密码框 | `obscureText: true` 时**同样显示清除按钮**（2026-09-10 用户拍板：全量覆盖，见 §4；点击清除同时清空明文缓存，无额外风险——值本来就在内存 controller 里） |
| multiline | `maxLines > 1` 时**同样启用**（同上，全量覆盖；suffix 挂在首行右侧，多行正文照常换行滚动，无需特殊处理） |

### 3.5 清除语义汇总

| 场景 | 清除动作 |
|---|---|
| 通用 | `controller.clear()` + `onChanged('')` |
| search_page:95 | 上述 + `onClear: controller.clearKeyword()`（重置结果区） |
| site_picker_sheet:280 | 上述（onChanged 内已含 `Pref.setSitePickerKeyword`，自动覆盖持久化） |
| global_action_sheet:125 | 上述（onChanged 内已含 `Pref` 写回） |
| action_views:531 | 上述 + `onClear: 清 _error` |

---

## 4. 改造范围决策表（33 处逐点结论）

> **2026-09-10 用户拍板：全量覆盖——33 处全部启用 clearable，无例外。**

| 处理 | 明细 | 数量 |
|---|---|---|
| ✅ 必改（A 类过滤/搜索） | #1–10 | 10 |
| ✅ 替换已有手写清除 | #5、#6、#8、#11（删旧代码，行为并入组件） | 4 |
| ✅ 启用（B 类短文本） | #13、#16、#19、#21、#22、#23、#25、#26、#28、#29、#30、#33 | 12 |
| ✅ 启用（B 类 multiline，全量覆盖） | #15、#18、#20、#24、#27、#31、#32 | 7 |
| ✅ 启用（密码框，全量覆盖） | #14（Basic Auth-密码，obscureText） | 1 |
| ⚠️ 特例：#12 多字段表单 | suffix 已被「选择」按钮占用；仅当 `special/multiSelectData` 为空时显示清除按钮，实现为条件组合 | 1 |

> 合计：**33 处全覆盖**（约 25 处调用点替换 + 1 个新组件文件）；删除 4 处手写清除代码。

---

## 5. 实施步骤（建议顺序）

1. **新增组件** `lib/pages/common/clearable_text_field.dart`（含 §3.2 全部参数与 §3.4 样式）。
2. **Widget 测试** `test/clearable_text_field_test.dart`：初始无值无按钮 / 输入后有值显示 / 点击清除触发 `onChanged('')` 与 `onClear` / `clearable:false` 退化 / obscureText 与 multiline 下同样显示（全量覆盖用例）。
3. **先迁 A 类 10 处**（收益最大、含删除 3 处手写旧实现）。
4. **再迁 #11 与 B 类启用清单**（纯机械替换，删除最后 1 处手写实现）。
5. 每步 `flutter analyze --no-pub` + `flutter test --no-pub`；涉及 UI 变更的页面走 `tools/dev.ps1 reload` + `shot` 截图验证（见 CLAUDE.md 调试流程，禁止 release 包验证）。

## 6. 验收标准

- [ ] A 类 10 处搜索/过滤框：有值即出现统一清除按钮，点击后**列表立即复位**（含 Pref 持久化字段）；
- [ ] 全项目 `Icons.clear|cancel_rounded|close_rounded` 在输入框 suffix 中的手写实现归零（仅组件内一处）；
- [ ] `flutter analyze` 0 error，`flutter test` 全绿（含新增 widget 测试）；
- [ ] 真机抽查：书架搜索（inline 外壳）、搜索页（胶囊外壳）、站点编辑弹窗（OutlineInputBorder 外壳）三种外壳下按钮对齐、无宽度抖动。

## 7. 附注（盘点中发现的顺手隐患，不阻塞本设计）

1. **player_tab.dart #31/32/33 在 `build` 中每次新建 `TextEditingController` 且不 dispose**——潜在泄漏 + 光标异常。迁移到 `ClearableTextField` 时建议顺手改为 State 字段生命周期管理（与 #33 的 `ctrl` 同理）。
2. `pages/common/` 现无任何输入类共享组件，本组件是第一个；后续若出现 `TextFormField`（带校验）需求，可在本组件基础上加 `validator` 透传，不必另起炉灶。
