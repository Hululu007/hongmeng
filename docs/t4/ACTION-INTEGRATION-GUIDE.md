# T4 Action 对接完整指南（壳子无关）

> 状态：设计稿 ｜ 最后更新：2026-09-15
> **读者**：任何尚未支持 action 的播放器壳子（Flutter/原生/任意框架）+ AI agent。
> 按本文档可独立完成 action 的**协议对接、逻辑与 UI 开发**，无需参考其他实现。
> 本文档由 DsPlayer 完整实战（设置中心源全量走查 + DrPlayer 逐行比对）沉淀，
> 所有「坑」均为真实翻车案例。
> 协议基准：drpyS `api.js` 分发约定 + 设置中心源（`设置中心.js`）+ DrPlayer
> `dashboard/src/components/actions/`（Vue 参考实现）。

---

## 一、这是什么

drpyS T4 源支持一种「源内动作」机制：源可以下发**交互式 UI 描述**（JSON），
壳子渲染成输入框/菜单/消息框等页面，用户操作后结果回传源执行——即「源内设置
面板 / 轻应用」。典型载体是「设置中心」源：其列表数据全部是动作条目
（cookie 管理、扫码登录、推送、AI 对话、后台管理等）。

数据流全景：

```
┌────────┐  ac=list   ┌────────┐  vod_tag=action 条目
│  壳子   │ ─────────> │  源(drpyS) │  vod_id = action 配置 JSON（内联）
│        │ <───────── │          │  或纯动作名
│        │            └────────┘
│  用户点击动作条目
│        │  ac=action&action=<名>            ← 若 vod_id 是纯动作名：先拉配置
│        │ ─────────> ┌────────┐
│        │ <───────── │          │  响应 = action 配置（JSON 对象或 JSON 字符串）
│  渲染 action 页面（按 config.type）
│  用户填写/选择 → 确认
│        │  ac=action&action=<actionId>&value=<提交值(恒为合法 JSON)>
│        │ ─────────> ┌────────┐
│        │ <───────── │          │  响应 = 文本 toast / 新 action（链式）/ 专项动作
│  按响应分发：toast 关闭 / 渲染下一层 / 弹窗保留 / 复制跳转刷新…
└────────┘
```

---

## 二、数据层协议

### 2.1 动作条目识别（列表层）

`ac=list` / `ac=wd` / `home` 返回的条目中：

```json
{
  "vod_id": "{\"actionId\":\"thread\",\"type\":\"multiInput\",...}",
  "vod_name": "设置播放代理线程数",
  "vod_tag": "action",
  "vod_pic": "https://host/icon.png",
  "vod_remarks": "可选角标文案"
}
```

- **`vod_tag == "action"`** 是唯一标记。此类条目**不得进详情页**（无播放数据）。
- `vod_id` 双形态（**必须同时支持**）：
  1. **内联 JSON**（主流，绝大多数条目）：本身就是 action 配置，解析即渲染，零请求。
     判别：`vod_id.trimLeft()` 以 `{` 开头。
  2. **纯动作名**（如 `like`、`set-cookie`）：先请求
     `ac=action&action=<vod_id>`（不带 value）拉取配置。
- 注意 vod_id 可能是**几百字节的 JSON**，别做长度截断或转义假设。

### 2.2 请求规范（提交/拉配置）

```
GET {api}?<源自带query如pwd>&ac=action&action=<actionId|动作名>&value=<提交值>
```

- **GET query**，不是 POST（drpyS api.js 只认 query；DrPlayer 的 POST 是其
  Web 代理层私有形态，勿模仿）。
- `value` 必须是**合法 JSON**（源侧实现统一 `JSON.parse(value)`，裸文本会报
  `xxx is not valid JSON`——真实翻车）。各类型提交值：

| 类型 | value |
|---|---|
| input / edit | `{"<config.id 或 'value'>": "<输入文本>"}` —— **对象包一层，key 是 config.id** |
| multiInput / multiInputX | `{"<每项id>": "<每项值>", ...}` |
| menu（单选，点击即提交） | 所选项的 `action` 值（无则 `name`），**同样 JSON 字符串编码**（`"menu3"`） |
| select（多选，点确定提交） | 全量选项状态数组 `[{"name":..,"action":..,"selected":true},...]` 的 JSON |
| msgbox | `{"<config.id 或 'value'>": ""}` 或 config.value（多数无 actionId 不回传） |

**通用安全编码**：组装出的 value 若不以 `{`/`[`/`"` 开头，包一层
`jsonEncode(value)` 变成合法 JSON 字符串。
- action 请求超时应为普通请求的 **3 倍**（动作常伴随源侧耗时操作，如网盘 API）。
- 别忘了源自带 query（如 `pwd=`）与 `extend` 参数照常携带。

### 2.3 响应分发状态机（核心，必须逐序实现）

响应可能是 `null` / **纯文本字符串** / JSON 对象（也可能是「JSON 字符串」——
先尝试 `jsonDecode` 解包一层再判定，**源常直接 stringify 返回**）。按序：

| 序 | 形态 | 行为 |
|---|---|---|
| 1 | `null` | 静默关闭 |
| 2 | **字符串**（解包后仍是字符串） | toast 显示（成功语义）+ 关闭。**设置中心最高频响应** |
| 3 | 对象 `.error` 非空 | 错误 toast，**不关闭** |
| 4 | 对象 `.toast` / `.message` / `.msg` | 先 toast，**继续**判定后续字段 |
| 5 | 对象 `.action`（对象或 JSON 串） | 若 `actionId` 以 `__` 包裹 → 走专项动作（§2.5）；否则**渲染新 action 页**（链式） |
| 6 | 对象 `.actionId == '__keep__'` | **弹窗不关闭**：`msg` 更新提示文案、`reset:true` 清空输入（连续对话/多次输入场景） |
| 7 | 对象 `.actionId` 其他 `__xxx__` | 专项动作（§2.5） |
| 8 | 对象 `.code`：0/200 = 成功（`data.action` 存在则链式，否则关闭）；其他 = 错误 | |
| 9 | 仅 `.toast/.msg` 的对象 | toast + 关闭 |
| 10 | 其他未知对象 | 成功关闭（容错，别白屏） |

**伪代码**：

```text
function dispatch(resp):
    r = tryJsonDecode(resp)          # 字符串能解析就解析为对象
    if r == null:                    return CLOSE
    if r is String:                  return r.isEmpty ? CLOSE : TOAST(r)
    if r is not Object:              return CLOSE
    if r.error:                      return ERROR(r.error)
    toast = r.toast ?? r.message ?? r.msg ?? null
    if r.action:
        cfg = parseActionConfig(tryJsonDecode(r.action))
        if cfg.actionId.startsWith('__') && cfg.type.isEmpty:
            return SPECIAL(cfg.actionId, cfg字段, toast)
        return NEXT_ACTION(cfg, toast)
    if r.actionId == '__keep__':     return KEEP(r.msg, r.reset, toast)
    if r.actionId:                   return SPECIAL(r.actionId, r, toast)
    if r.code != null:
        if r.code in (0, 200):
            data = tryJsonDecode(r.data)
            if data.action: 回到 action 分支
            if data.actionId: 递归 dispatch(data)
            return TOAST(toast ?? '操作成功')
        return ERROR(toast ?? '操作失败，错误码: code')
    if toast:                        return TOAST(toast)
    return CLOSE
```

### 2.5 专项动作（`actionId` 以 `__` 包裹、无 `type`）

| actionId | 附加字段 | 壳子行为 |
|---|---|---|
| `__keep__` | `msg`、`reset` | 当前页不关：`msg` 更新提示区；`reset` 清空所有输入 |
| `__copy__` | `content` | 复制到剪贴板 + toast + 关闭 |
| `__detail__` | `skey`(源key，可空=当前源)、`ids`(vodId)、`name` | 跳转该源详情页播放 |
| `__self_search__` | `tid`(分类id)、`skey`、`name`(「搜索: xxx」) | **源内动态分类导航**：打开独立结果页，请求 `ac=list&t=<tid>`。**注意：不是关键词搜索**——实测同一源 `wd=push` 0 条而 `t=push` 3 条；且**传不存在的 tid 也照传**（源自己分发处理，这是一种动态分类操作） |
| `__refresh_list__` | — | 关闭 action 栈，刷新来源列表 |
| `__close__` | `msg` | toast(msg) + 关闭 |
| `__ktvplayer__` | — | 罕见；不支持时明确提示 |

---

## 三、配置 schema（逐类型全字段）

通用字段（多数类型）：`actionId`(必需)、`type`、`title`、`width/height`（桌面
弹窗尺寸，移动端全屏可忽略）、`timeout`（**秒**；>1000 视为毫秒兼容）、`keep`、
`canceledOnTouchOutside`、`button`。
`button` 枚举：0=确定+取消（默认）/ 1=仅确定 / 2=仅取消 / 3=CUSTOM=确定+取消+
**重置**。**枚举外值（如 4）按 3 归一**——真实源存在 `button: 4`，不归一会导致
按钮行全消失。

### 3.1 input / edit（单项输入）

| 字段 | 说明 |
|---|---|
| `id` | 提交键（缺省 `"value"`） |
| `tip` | 输入框提示（placeholder 语义） |
| `value` | 初始值 |
| `msg` | 主体说明文案 |
| `help` | 校验**正则**（非帮助文案！失焦/提交校验） |
| `selectData` | 快选项，见 3.9 |
| `imageUrl` + `imageHeight` + `imageClickCoord` | 顶部图；`imageClickCoord=true` 时点击图记录坐标（换算为**原图像素坐标** `x,y` 填入输入框） |
| `qrcode` | 非空时进入**纯展示形态**：只渲染二维码+内容文本+msg+倒计时，**无输入框无按钮**（扫码场景） |
| `keep` | 提交成功后不自动关（配合 `__keep__`） |

### 3.2 multiInput / multiInputX（多项表单，X=宽屏变体，UI 可同实现）

`input: [项...]`，每项：`id`(提交键)、`name`(标签)、`tip`、`value`、`selectData`、
`inputType`、`multiLine`(>1 多行)、`validation`(正则)、`help`(**简单 HTML**)、
`onlyQuickSelect`(true=无输入框只有快选)、`quickSelect`(输入框+快选)、
`multiSelect`(快选为多选弹窗，值=逗号分隔)、`selectColumn`(弹窗列数)。

`inputType`：0 文本 / 1 密码 / **129 也是密码**（Android InputType 位组合
TEXT|TEXT_VARIATION_PASSWORD，真实源存在）/ 2 数字 / 3 邮箱 / 4 URL /
5 文件夹 / 6 文件 / 7 日期 / 8 图片 base64。

### 3.3 menu（单选菜单）/ select（多选菜单）

- `option` 数组，**混合形态**：对象 `{name, action, selected}` 或字符串
  `"名称$action"`（`$` 分隔；无 `$` 则 name=action=自身）。**必须两种都支持**，
  只处理对象会丢掉大部分选项（真实翻车）。
- `column`：列数（网格布局）；`selectedIndex`：menu 预选项；`searchable`：过滤框。
- `select` 类型**语义即多选**（源可以不写任何 multiSelect 字段——按 type 判定，
  真实翻车：多选菜单被当单选）。
- 单选：点击项**立即提交**（value = 该项 action）。
- 多选：初始选中 = 各项 `selected`；右侧操作列**全选/全清/反选/确定**；确定提交
  全量状态数组（§2.2）。

### 3.4 msgbox / help / webview / browser

- msgbox：`msg` 或 `htmlMsg`（**简单 HTML**：`<font color=red>` `<b>` `<i>` `<u>`
  `<br>` `<h1>-<h6>`，自写迷你解析即可）；标题颜色可取 htmlMsg 首个显式 color。
- webview / browser：`url` 打开内嵌网页；`textZoom`；`header`（如
  `{"Authorization": "Basic xxx"}`——直接作为请求头）。HTTP Basic Auth 页面见 §六.4。

### 3.5 未知 type 容错

**永不白屏**：渲染「原始 JSON 查看页」（等宽字体滚动展示 config 原文）。

---

## 四、UI 实现规格（经真机验收的形态）

容器建议**全屏路由页**（非弹窗）：链式 push 天然支持返回键回上一层 action；
表单键盘不遮挡。页面结构：标题栏（title + timeout 倒计时秒数显示于右侧 +
细进度条）→ 滚动内容（imageUrl → msg → 控件 → tip）→ 底部按钮行。

1. **按钮行**：按 §三 button 规则渲染 确定/取消/重置（重置=清空输入），
   **居中排列**，固定宽（如 88dp）。
2. **timeout**：右上角显示剩余秒数 + 标题栏下细进度条倒计时；归零自动关闭。
3. **input 快选**：解析 `selectData`（§3.9）渲染为输入框下方胶囊；点击填入；
   **当前值等于快选值时该胶囊显示选中态**（高亮）；`onlyQuickSelect` 无输入框。
4. **图片坐标**：图 fit=contain 固定高；点击按 **contain 缩放换算原图像素坐标**
   （offset = (显示尺寸 - 原图×scale)/2，坐标=(点击点-offset)/scale，越界回落
   显示坐标）。**显示高度必须用固定值**——在无界滚动容器里取约束高度会得到
   Infinity，换算出负坐标被静默拒掉（真实翻车）。
5. **图片渲染统一单点**：一个页面里图片只渲染一次（宿主或控件二选一），
   双渲染会出现两张图（真实翻车）。
6. **多选快选弹窗**：标题+计数 + 网格复选（**Wrap 自适应宽度**，固定 aspect 的
   GridView 会重叠，真实翻车）+ 全选/全清/反选/确定。
7. **HTTP Basic Auth**（webview 打开管理页等）：WebView 框架需支持 auth 挑战
   回调（如 flutter_inappwebview 的 `onReceivedHttpAuthRequest`）；webview_flutter
   无此回调且 header 只对主文档生效（SPA 子资源 401 → 白屏，真实翻车）。
   凭证按 host 持久化。
8. **源内搜索结果页**：独立页面，顶部「← 返回 + 源名 chip + 搜索: 关键词 chip」，
   结果网格 + 分页；结果中的 **action 条目同样走动作流程**（可链式再开搜索页）。

---

## 五、对接实施步骤（给 agent 的任务分解）

1. **模型层**：ActionConfig 容错模型（全字段缺省安全；未知 type 保留原文；
   selectData 四格式解析：`名:=值,` 逗号 / JSON 数组 / `[folder|calendar|file|image]`
   词表 + `[提示]项,项` 前缀 / 旧 `名=值|名=值`。**注意**：`:=` 分支中无 `:=`
   的裸项保留为 name=value=自身——真实源存在 `7:=HOHO,HELLO,world`，
   过滤裸项会丢选项）。
2. **分发器**：§2.3 状态机实现为纯函数 + 单测（**每个分支都要有用例**）。
3. **请求层**：action 请求封装（GET、恒 JSON value、3× 超时、源 query/extend 照带）。
4. **组件层**：§四逐类型实现；未知 type 容错页。
5. **宿主页**：config 分派渲染；提交校验；响应分发执行（toast/链式 push/
   keep 原地更新/专项/关闭）；timeout 倒计时。
6. **入口收口**：所有网格/搜索/收藏的条目点击处前置 `isAction` 判别
   （内联 JSON 直渲染；纯动作名先拉配置）。详情页保留兜底拦截。
7. **导航**：action 页注册路由；链式 push **必须关闭 preventDuplicates**
   （action→action 是同名路由，GetX 等框架默认拦同名导航 → 静默无反应，
   真实翻车）；`__refresh_list__`/`__self_search__` 以**结构化信号**从 action
   栈冒泡回来源页执行。
8. **自测**：§八验收清单。

---

## 六、必守规则（真实翻车清单，每条都踩过）

1. **value 恒为合法 JSON**：源侧统一 `JSON.parse(value)`；裸文本报
   `xxx is not valid JSON`。input 是 `{"id": "文本"}` 不是裸文本。
2. **响应先解包再分发**：源常直接 `JSON.stringify({action:...})` 返回字符串。
3. **`.action` 里嵌 `__` 专项**（如 `__self_search__`）必须转专项分发，
   否则被当未知 type 渲染成 raw JSON 页。
4. **链式同名路由关 preventDuplicates**，否则第二层 action「毫无反应」。
5. **menu option 字符串 `名$action` 格式**必须解析，只处理对象丢一半选项。
6. **`type=select` 默认多选**（源不写 multiSelect 字段）。
7. **button 枚举外值（4）按 CUSTOM 归一**，否则按钮行全空。
8. **timeout 单位是秒**（20 = 20 秒；>1000 兼容毫秒），当毫秒会「秒退」。
9. **qrcode 非空 = 纯展示形态**：无输入框无按钮，只有码+倒计时。
10. **`__self_search__` 是动态分类**：一律 `ac=list&t=<词>`（不存在的 tid 照传），
    落 `ac=wd` 会 0 结果。
11. **State 构造函数里不得触碰引用 `widget` 的 late 字段**（Flutter）：
    `State.widget` 构造期为 null，`Null check operator used on a null value`
    红屏（crash.log 定位 `State.widget ← late 字段 ← 构造函数`）。
12. **Flutter：inherited 依赖（MediaQuery）不得在 initState/didChangeDependencies
    经 `createLocalImageConfiguration(context)` 注册**——依赖变化重入
    didChangeDependencies 与子视图挂载冲突 → dependOnInherited before
    initState completed 红屏；用 `ImageConfiguration.empty`。
13. **列表内点击坐标换算不得用约束 maxHeight**（无界 = Infinity → 负坐标
    被静默拒，点击无反应）；用固定容器高。
14. **多 tab 同款 FloatingActionButton 必须置 `heroTag: null`**，否则 Hero
    冲突刷 FLUTTER-FATAL。
15. **mixWithOthers 在 Android 是死参数**（video_player 的 Dart 层从不调用
    setMixWithOthers）——别指望它关音频焦点。
16. **Rx/响应式框架**：Map 的 `entries/isNotEmpty` 等成员可能不经 value 拦截
    （逐框架验证），Obx/响应式订阅必须读被拦截的取值口。
17. **调试断言**：动作页一律先看 logcat/console 的请求与分发日志再定位；
    完整堆栈在应用侧 crash.log（framework 帧会被 elide）。

---

## 七、验收清单（设置中心源全走查）

| 条目 | 验收点 |
|---|---|
| 推送视频播放 | input+快选+keep+button=4 → 三按钮；提交选链 → `__detail__` 跳播放 |
| 查看青少年模式/查看线程数等 get_* | input(id=auth_code) → 提交 `{"auth_code":"drpys"}` → 链式带值输入页显示环境变量值 |
| 设置线程数等 set_* | multiInput 两项表单 → toast「设置成功」 |
| 夸克/UC/阿里/百度/哔哩/天翼/迅雷 | cookie multiInput；迅雷含验证码链式 input |
| 后台管理 / DS仓库 | browser（Basic Auth）→ 登录框 → 页面完整渲染（SPA 不白屏） |
| 连续对话 | 图+msg+快选按钮+三按钮；`__keep__` 清输入不关窗 |
| 夸克扫码 | 纯展示：二维码+倒计时秒数+超时自动关 |
| 单选/多选菜单 | 全部选项显示（含 `$` 字符串项）、预选高亮、多选操作列、全量状态数组提交 |
| 消息弹窗 | HTML 红字渲染、标题同色 |
| 图片点击坐标 | 单图、点击填原图坐标 |
| 源内搜索 | 输入/快选确定 → 独立结果页（chips + 3 卡片）；结果内 action 可再触发 |
| 单项快速输入 | 快选含 HELLO/world（裸项不丢） |
| 未知构造 | 显示原始 JSON 页不白屏 |

---

## 八、DsPlayer 实现索引（对照阅读）

| 模块 | 路径 |
|---|---|
| 配置模型/解析 | `lib/models/t4/action_config.dart` |
| 响应状态机 | `lib/services/t4/action_result.dart` |
| 请求 | `lib/services/t4/t4_client.dart` `action()` |
| 宿主页 | `lib/pages/action/action_page.dart` |
| 类型组件 | `lib/pages/action/action_views.dart` |
| WebView | `lib/pages/common/webview_page.dart`（`AppWebviewPage` 全局共用，2026-09-16 起 action webview 与服务「打开 Web」同页） |
| 入口/专项 | `lib/pages/action/action_entry.dart` |
| 源内搜索页 | `lib/pages/action/self_search_page.dart` |
| 协议测试 | `test/action_protocol_test.dart`（状态机全分支）、
  `test/action_live_test.dart`（真实源链路） |
