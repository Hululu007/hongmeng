# T4 Action 动态页面设计（设置中心 / 插件 UI 基座）

> 状态：已实施 ｜ 最后更新：2026-09-15 ｜ 关联版本：v0.3.0
> 参考实现：`<DrPlayer>\dashboard\src\components\actions\`（Vue3，6285 行）
> 关联文档：`docs/SOURCE-COMPAT.md` #8/#19、`docs/plugin/PLUGIN-DESIGN.md`、`docs/ui/UI-REDESIGN-PHASE3.md`

---

## 一、背景与目标

drpyS 的「设置中心」类 T4 源，其列表数据全部是 `vod_tag=action` 的**动作条目**——
点击后不是详情页，而是弹出源下发的**交互式 UI**（输入框/菜单/消息框…），用户提交后
结果回传源侧执行。这是 drpyS 生态的「源内设置面板 + 轻应用」机制。

DsPlayer 现状：action 条目只渲染了「动作」角标，点击进详情页被拦截（提示不可播）——
**设置中心源完全不可用**。

目标：

1. **P1**：设置中心源完全可用——DrPlayer 支持的全部 action 类型可渲染、可提交、
   响应可分发（链式/专项动作）
2. **P2（铺垫）**：沉淀 JSON → Widget 的动态表单公共组件，为后续插件开发调 UI 界面
   打底（插件下发同样的 JSON 即可出 UI）

## 二、DrPlayer Action 协议分析（逆向结论）

### 2.1 数据下发（列表层）

设置中心源 `ac=list` 返回的条目（本地 drpyS 实测）：

```json
{
  "vod_id": "{\"actionId\":\"thread\",\"type\":\"multiInput\",\"title\":\"设置播放代理线程数\",...}",
  "vod_name": "设置播放代理线程数",
  "vod_tag": "action",
  "vod_pic": "http://host/images/icon_cookie/xx.png",
  "vod_remarks": "..."
}
```

- `vod_tag == 'action'` 标记动作条目
- `vod_id` **两种形态**：
  1. **内联 JSON**（绝大多数）：action 配置直接内嵌，`JSON.parse` 成功即渲染，零请求
  2. **纯动作名**（如 `like`）：需请求 `ac=action&action=<名>` 拉取配置

### 2.2 配置 schema（按 `type` 分派）

| type | 用途 | 关键字段 |
|---|---|---|
| `input` / `edit` | 单项输入 | `actionId,id,title,tip,value,msg,width,button(0-4 按钮组),selectData(快选),imageUrl,imageHeight,imageClickCoord(点击取坐标),qrcode,timeout,keep,help` |
| `multiInput` / `multiInputX` | 多项输入表单 | `input: [{id,name,tip,value,selectData,inputType(0-8),multiLine,validation,help,quickSelect,onlyQuickSelect,multiSelect,selectWidth,selectColumn}], width,height,msg,button` |
| `menu` | 菜单选择 | `option: [{name,action,...}], column, selectedIndex` |
| `select` | 下拉/多选 | 同 menu + `selected,multiSelect` |
| `msgbox` | 消息框 | `title,msg,htmlMsg,imageUrl` |
| `webview` / `browser` | 内嵌网页 | `url,height,textZoom,header,keep` |
| `help` | 帮助页 | `title,content` |
| （无 type） | 专项动作 | `actionId` 以 `__` 包裹，见 2.5 |

`inputType` 枚举：0 文本 / 1 密码 / 2 数字 / 3 邮箱 / 4 URL / 5 选文件夹 / 6 选文件 /
7 日期 / 8 图片 base64。
`button` 枚举：0 确定+取消 / 1 仅确定 / 2 仅取消 / 3 自定义。

`selectData` 快选格式（DrPlayer `parseSelectData`）：
- `名称:=值,名称:=值`（主流，逗号分隔）
- 纯 JSON 数组 `[{"name":..,"value":..}]`
- `[folder]` / `[calendar]` / `[file]` / `[image]` 特殊选择器（P2 再支持）
- 旧格式 `名=值|名=值`

### 2.3 请求（提交回传）

```
GET {api}?ac=action&action=<actionId|动作名>&value=<提交值>[&extend=...]
```

- `value`：input = 输入字符串；multiInput = `{"<input的id>": "<值>", ...}` 的 JSON 串；
  menu/select = 所选项的 `action`（优先）或 `name`
- DsPlayer 的 `T4Client.action()` 已实现该请求（`value` 目前 String，multiInput 传
  JSON 串即可，无需改签名）

### 2.4 响应分发（DrPlayer `actionResponse.js` 逆向，核心状态机）

按序判定：

| 序 | 响应形态 | 行为 |
|---|---|---|
| 1 | `null` / 空 | 静默关闭 |
| 2 | **纯字符串** | toast（成功）+ 关闭 ← 设置中心最常见 |
| 3 | 对象 `.error` | 错误 toast，不关闭 |
| 4 | 对象 `.toast` / `.msg` | 先 toast，继续判定后续字段 |
| 5 | 对象 `.action`（对象或 JSON 串） | **渲染新 action UI**（链式导航） |
| 6 | 对象 `.actionId == '__keep__'` | **弹窗不关**：可更新 `msg`、`reset:true` 清空输入 |
| 7 | 对象 `.actionId` 其他 `__xxx__` | 专项动作（2.5） |
| 8 | 对象 `.code == 0/200` | 成功；`data.action` 存在则链式，否则关闭 |
| 9 | 其他对象 | 成功关闭 |

### 2.5 专项动作（`__` 系统动作）

| actionId | 行为 | DsPlayer 映射 |
|---|---|---|
| `__keep__` | 弹窗不关，更新 msg / reset 清输入 | 原地更新 |
| `__copy__` | 复制 `content` 到剪贴板 | Clipboard + toast + 关 |
| `__detail__` | 跳转播放（`id/vod_id` + 源内详情） | push 详情路由 |
| `__self_search__` | 源内搜索（`wd`） | 跳搜索页预填并发起 |
| `__refresh_list__` | 刷新来源列表 | pop 回列表 + reload |
| `__ktvplayer__` | KTV 播放（罕见） | P1 toast「暂不支持」 |

## 三、DsPlayer 现状与差距

| 能力 | 现状 | 差距 |
|---|---|---|
| action 条目识别 | `T4Vod.isAction`（vod_tag）✅ | — |
| action 请求 | `T4Client.action()` ✅ | — |
| 条目渲染 | 「动作」角标 ✅ | — |
| 点击入口 | 详情页拦截报「不可播」❌ | 网格点击直达 ActionPage |
| UI 渲染 | 无 | 全部 7 类组件 |
| 响应分发 | 无 | §2.4 状态机 |
| 链式/专项 | 无 | 导航栈 + 专项映射 |

## 四、总体架构

```
网格点击 vod(isAction)
  └─> ActionRoute（入口判别）
        ├─ vod_id 是 JSON → ActionPage(config)
        └─ vod_id 是动作名 → t4.action(name) → ActionPage(config) / toast
ActionPage（宿主，持 site + ActionConfig，栈式导航）
  ├─ 按 config.type 分派渲染组件（§五）
  ├─ 提交 → T4Client.action(actionId, value)
  └─ 响应 → ActionResultDispatcher（§2.4 状态机）
        ├─ toast → SmartDialog + pop
        ├─ 新 action → push 新 ActionPage（系统路由栈天然支持链式/返回）
        ├─ __keep__ → 原地更新 msg/reset
        └─ 专项 → 剪贴板/详情/搜索/回列表刷新
```

**关键决策**：

1. **链式用系统路由栈**（`Get.toNamed(Routes.action)`），不用 DrPlayer 的单例弹窗
   队列——Flutter 路由天然支持多层 action 叠放与返回，返回键语义正确
2. **`ActionConfig` 用容错解析**：未知 type 不抛错，渲染「原始 JSON 查看页」（调试
   友好，源生态字段超集常见）
3. **请求走 GET**（对齐 drpyS api.js 分发；DrPlayer 的 POST 是其代理层形态，直连
   源时 drpyS 只认 query）
4. **超时**：action 请求走 T4Client 统一超时 ×3（对齐 DrPlayer config.js 的
   actionTimeout 语义，动作常伴随源侧耗时操作）

## 五、UI 规格（放映手册设计语言）

> 全部使用 `AppColors` 令牌（日/夜双轨）、`AppBackground.glassSurface/glassGradient/
> glassBorder` 卡片玻璃、`PillButton` 胶囊。弹层统一 `showModalBottomSheet` +
> `AppBackground.glassSheet`（与换源/筛选面板一致）；全屏类（help/webview）走路由页。

### 5.1 ActionPage 宿主（底部弹层形态）

- 弹层结构：拖拽把手 + 标题行（15px w700 text1）+ 可选图片（圆角 12，宽满幅高
  `imageHeight` 上限 220）+ `msg`（13px text2，支持 `\n`）+ 内容区 + 按钮行
- 按钮行：`button` 枚举 → 确定（FilledButton 主题色）/ 取消（OutlinedButton text2）；
  `button=3 自定义` 时确定性提交（无取消场景罕见）
- `timeout > 0`：顶部细进度条倒计时（DrPlayer 有此语义，P1 实现倒计时自动取消）
- `keep=true`：提交成功后弹层不自动关（配合 `__keep__` 更新 msg）
- 高度：内容自适应，`multiInput` 项多时内容区 `ListView`（maxHeight 70% 屏）

### 5.2 input（单项输入）

- 输入框：玻璃填充胶囊（对齐搜索框语言：radius 24、outline 0.28、focus primary 0.55）
- `inputType` 映射：密码（obscure + 可见切换）/ 数字（keyboardType number）/
  邮箱/URL（对应 keyboardType）；5-8（文件/日期/图片）P1 降级为普通文本 + tip 提示
- **快选 `selectData`**：解析后渲染为输入框下方 Wrap 胶囊（PillButton 小号），
  点击填入输入框；`onlyQuickSelect=true` 时隐藏输入框只留胶囊
- `tip`：输入框下方 11px text3 帮助行
- `validation`：正则串，失焦/提交校验，错误红字（cs.error）

### 5.3 multiInput / multiInputX（表单）

- 每项一行：`name`（13px w600 text2）+ 输入框（同 5.2 语言）+ 可选 tip
- 项内快选同 5.2；`multiLine > 1` 用多行 TextField
- 提交：`{id/name: value}` JSON 串；`validation` 逐项校验，首错滚动定位
- `multiInputX` 与 multiInput 同 UI（X 为宽屏变体，width 更大，Flutter 侧同组件）

### 5.4 menu / select（菜单选择）

- `option` 列表：卡片行（玻璃面 + 按压 0.98），左名称 14px text1，行距 6
- `column > 1` 时网格（GridView shrinkWrap，列数 = column）
- **选中语义**：单选点击即提交；项携带 `action` 字段时以 `action` 为回调 action 名
- `select` 的 `multiSelect`：项前加选框（PillButton selected 态），底部确定按钮
  汇总提交（值 = JSON 数组串）
- `searchable=true`：面板顶部加过滤输入框（P1 支持，条目 >10 时价值大）

### 5.5 msgbox

- 纯展示：msg 文本（13px）或 `htmlMsg`（P1 剥标签显示纯文本；P2 评估 flutter_html）
- imageUrl 展示同 5.1；按钮行同 5.1

### 5.6 webview / browser

- Android：内嵌 WebView 路由页（复用嗅探的 webview_flutter 栈，带 `header` 注入、
  顶部标题 + 浏览器关闭/刷新）；`textZoom` 应用
- 桌面（Windows）：WebView 一期禁用（SOURCE-COMPAT 同款限制）→ 外部浏览器打开 +
  toast 引导
- `browser` 的 `width/height`（桌面弹窗尺寸）移动端忽略，全屏路由页

### 5.7 help

- 全屏路由页：标题 + `content` 纯文本滚动渲染（保留空行/缩进；P2 评估 markdown）

### 5.8 未知 type 容错

- 「源动作」页：标题 + 可滚动原始 JSON（monospace 11px 灰底卡）+ 关闭按钮——
  保证任何脏数据都不白屏，且方便调试新源

## 六、协议层设计（lib/services/t4/）

```dart
// action_config.dart —— 容错模型
class ActionConfig {
  final String actionId;      // 必需
  final String type;          // input/multiInput/menu/...；空=专项动作
  final String title, msg, tip, value, help, id;
  final int button;           // 0-4
  final List<ActionOption> option;      // menu/select
  final List<ActionInputItem> input;    // multiInput
  final String selectData;    // input 快选原始串（解析为 List<ActionQuickOption>）
  final String imageUrl, qrcode, url, htmlMsg, content;
  final int imageHeight, width, height, column, timeout;
  final bool keep, imageClickCoord, multiSelect, searchable;
  // fromJson 全字段缺省容错；type 不认识也构造成功（fallback 渲染）
}

class ActionQuickOption { name, value }   // selectData 解析产物
class ActionInputItem  { id, name, tip, value, selectData, inputType, multiLine, validation, help, onlyQuickSelect }
class ActionOption     { name, action, selected }

// action_result.dart —— §2.4 状态机
sealed class ActionResult {
  ToastResult(text) | NextAction(ActionConfig, toast?) |
  KeepResult(msg?, reset) | Special(kind, raw) | SuccessClose | ErrorResult(text)
}
ActionResult dispatchActionResult(dynamic response); // 纯函数，可单测
```

入口判别（网格/搜索/收藏点击处统一收口）：

```dart
// lib/pages/action/action_entry.dart
Future<void> openActionEntry(BuildContext context, T4Site site, T4Vod vod) async {
  // vod_id 是 JSON → 直接 ActionPage；否则 t4.action(vod_id) 拉配置：
  //   响应含 action → ActionPage；纯字符串 → toast；无响应 → 错误 toast
}
```

网格入口改造点：`VodCard.onTap` 调用方（home/vod/search/favorite 的 openDetail）
前置 `if (vod.isAction) return openActionEntry(...)`——收口在 `Routes.detail` 进入前。

## 七、分期计划

### P1：设置中心完全可用（本期）

1. 协议层：ActionConfig/ActionResult/入口判别（§六）
2. UI：input / multiInput(X) / menu / select / msgbox / help / 未知容错 + ActionShell
3. 专项：`__keep__` / `__copy__` / `__detail__` / `__self_search__` / `__refresh_list__`
4. 入口改造：home/vod/search/favorite 网格点击 action 条目 → ActionPage；详情页拦截
   保留为兜底
5. 测试：ActionResult 状态机单测（§2.4 全分支）+ ActionConfig 容错解析单测 +
   selectData 解析单测；真机验收 = 设置中心源全分类走查（推送/夸克/UC/阿里/百度/
   哔哩/网盘/system）

### P2：插件 UI 基座（后续）

- `[folder]/[calendar]/[file]/[image]` 特殊选择器（file_picker 已有依赖）
- `htmlMsg` 富文本渲染（flutter_html 评估）、help 的 markdown 渲染
- browser 的桌面 WebView 方案
- `__ktvplayer__` 及新增专项动作
- **动态表单基座沉淀**：ActionField/ActionShell 抽为 `lib/pages/common/form_kit/`，
  支持插件直接下发 ActionConfig JSON 渲染表单（与 action 源同协议，零新协议）

## 八、测试与验收

| 层 | 用例 |
|---|---|
| 协议 | dispatchActionResult 全分支（9 序 + code 分支 + keep/special） |
| 解析 | ActionConfig 缺字段/未知 type/字段类型漂移；selectData 四种格式 |
| 入口 | vod_id 内联 JSON / 纯动作名 / 非法 JSON 降级 |
| 真机 | 设置中心源：推送（input+快选+keep）、夸克/UC/阿里/百度（cookie multiInput）、
  system（auth_code input 链式）全走查 |

## 九、风险与对策

| 风险 | 对策 |
|---|---|
| 源生态字段超集（未 documented 字段） | 容错解析 + 未知 type 渲染原始 JSON，永不白屏 |
| `ac=action` GET 与部分源的 POST 期望不一致 | drpyS api.js 只认 query（直连事实标准）；
  DrPlayer POST 是其代理层私有，不对齐 |
| webview 桌面限制 | 外部浏览器降级（与嗅探同策略） |
| 链式 action 层数过深 | 系统路由栈天然有界（用户可返回），不加人为限制 |
| value 编码（中文/特殊字符） | 走 T4Client 统一 query 编码；multiInput JSON.stringify 后同 |
