# VOD-PUSH-ENTRY-DESIGN — 点播页主动推送入口设计

> 状态：已实施 ｜ 最后更新：2026-11-04
> 参考：DrPlayer 主动推送逻辑（`Breadcrumb.vue` 推送弹窗 + `Video.vue handlePush`）
> 与 DsPlayer 已有 push 被动链路（`docs/t4/PUSH-PROTOCOL.md`、`action_entry.dart
> __detail__`、`SiteService.pushAgent`）。

## 一、需求（30 秒版）

点播主界面顶栏（布局切换、搜索按钮之后）新增**纸飞机图标按钮**：点击弹出输入框，
用户输入直链/网盘分享/待嗅探链接等内容，确认后以 `push_agent` 源跳转详情页，
由详情页正常渲染选集并播放。对齐 DrPlayer 已有的主动推送功能。

## 二、DrPlayer 参考逻辑（锚点，照此语义移植）

| 环节 | DrPlayer 实现（锚点） | 语义 |
|---|---|---|
| 入口 | `Breadcrumb.vue` 推送按钮 + `Video.vue:30` 移动端按钮 | 点播页顶栏常驻按钮 |
| 弹窗 | 推送内容 Modal：多行 textarea，placeholder「支持多行输入，每行一个vod_id」 | 输入任意内容 |
| 确认 | `Breadcrumb.vue confirmPush`：取**第一行非空**内容；多行时 info 提示只用第一行 | 多行容错 |
| 校验 | `Video.vue handlePush`：`sites.find(key==='push_agent')`，无 → error「没有找到push_agent服务」 | 显式报错 |
| 跳转 | `router.push(VideoDetail)`：id=内容、临时源=push_agent（tempSiteKey/Api）、`name=推送内容-<id>`、无封面、fromPush=true | 详情页以 push_agent 拉 `ac=detail&ids=<内容>` |
| 反馈 | toast「正在推送内容: xxx」 | 轻提示 |
| 播放 | 详情页正常渲染选集，**用户手动点播**（不自动播） | 与普通详情一致 |

## 三、DsPlayer 适配设计

### 3.1 已有基建（全部复用，无新依赖）

- `SiteService.pushAgent` getter（宽松匹配 `push_agent` 后缀，docs/t4/PUSH-PROTOCOL.md）；
- `DetailArgs(siteKey, vod)` + `/detail` 路由（DetailController 会以该源发
  `ac=detail&ids=vodId`，与 DrPlayer 临时源语义等价）；
- `action_entry.dart` 已修的 detail 路由语义（含「当前在详情页时 offNamed
  替换」防同名叠栈——本入口从点播列表页发起，天然无叠栈）；
- vod_page `_headerBtn` 统一按钮样式。

### 3.2 入口按钮

`vod_page.dart _headerActions`：**搜索与收藏之间**插入（§七-Q1 可调）：

```dart
_headerBtn(Icons.send_outlined, '推送', _openPushSheet),
```

无 push_agent 源时**按钮仍显示**、点击时 toast 报错（对齐 DrPlayer；
改为动态隐藏需站点列表响应式依赖，见 §七-Q3）。

### 3.3 推送弹窗（居中 AlertDialog，2026-11-04 改版）

> 改版依据：原底部 sheet 在 `autofocus` 拉起 IME 后被 `viewInsets` 避让顶成
> 「半屏中间浮层」——观感是弹层先从底部弹起、再上跳一截（用户真机实锤）。
> 改用居中 AlertDialog：Dialog 自身按 viewInsets 收缩可用区，键盘弹出前后
> 弹窗始终居中于可视区，无二次位移。

```
┌─ 推送到播放器                [纸飞机 20px 主题色] ─┐
│ ┌────────────────────────────────┐ │
│ │ TextField（多行 2 行起，url 键盘）          │ │
│ │ hint: 粘贴直链 / 网盘分享链接 / 页面链接…      │ │
│ └────────────────────────────────┘ │
│ 支持直链 · 网盘分享 · 待嗅探页面链接（11px text3 说明行） │
│                        [取消]  [确认推送] │
└───────────────────────────────────┘
```

- 形态：`showModalBottomSheet`（对齐选集/设置面板族），圆角 12、drag handle；
- 输入框：`TextInputType.url`、`maxLines: 2`（可换行）、贴 `AppBackground`
  玻璃面样式（对齐 action 输入框质感）；
- 确认逻辑（照 DrPlayer 语义）：
  1. 取**第一行非空**文本；空 → toast「推送内容不能为空」；
  2. `SiteService.to.pushAgent == null` → toast「未找到 push_agent 源，请检查接口配置」；
  3. toast「正在推送…」→ `Get.toNamed(Routes.detail, arguments: DetailArgs(
     siteKey: pushAgent.key, vod: T4Vod(vodId: content, vodName: '推送内容')))`
     → 关弹层；
  4. 详情页按既有流程渲染：push_agent 返回选集 → 用户点播；无选集 →
     既有「暂无选集」态。
- 快捷感知（可选，§七-Q5）：打开弹层时若剪贴板为 http(s) 链接则预填输入框。

### 3.4 详情页呈现（推送态）

推送内容的详情卡显示「推送内容」标题 + push_agent 源 chip（无封面时用既有
占位封面）。历史记录按既有逻辑以 push_agent key + 内容为键记录（§七-Q6）。

## 四、实施清单

1. `lib/pages/vod/vod_page.dart`：`_headerActions` 加推送按钮 + `_openPushSheet`；
2. 新建 `lib/pages/vod/widgets/push_sheet.dart`：弹层 UI + 确认逻辑（校验/跳转）；
3. UiActions 注册 `vod.push` 语义 id（DebugAutomation 可驱动）；
4. 验收：直链（vdse mp4）/ 网盘（quark）/ 页面链接各推一次；无 push_agent
   配置时的报错路径；Push 后返回列表不残留弹层。

## 五、验收标准

- [ ] 点播页顶栏出现纸飞机按钮，tooltip「推送」；
- [ ] 推送 `https://vdse.bdstatic.com//628ca08719cef5987ea2ae3c6f0d2386.mp4`
      → 跳 push_agent 详情 → 第 1 集可播；
- [ ] 推送网盘分享链接 → push_agent 返回多集 → 选集正常渲染（服务端 cookie
      有效时播放）；
- [ ] 未配置 push_agent 的接口：点击 → 明确 toast，不崩溃不跳转；
- [ ] 普通源浏览/搜索/收藏/历史零回归。

## 六、设计说明（frontend-design 原则应用）

借 frontend-design 的「有意设计、贴合语境」原则：视觉令牌全部取
`AppColors`（禁止硬编码色）；「纸飞机」用 `Icons.send_outlined`（与顶栏
outlined 家族一致）；说明行用 `text3` 弱化——推送是高频轻操作，克制
优先于装饰。~~不做居中通用 Dialog，弹层与选集/设置面板同一族语言~~
（2026-11-04 用户拍板反转：带输入框的入口必须居中 Dialog——底部 sheet
被 IME 避让顶起是结构性缺陷，见 §3.3 改版依据）。

## 七、需求裁决记录（2026-09-07 用户确认，已按此实施）

- **Q1 位置**：搜索与收藏之间 ✓
- **Q2 确认后行为**：自动播放——与正常源进详情页机制一致（_fetchDetail
  拉完即 playEpisode，推送详情天然继承，零额外代码）✓
- **Q3 无 push_agent**：按钮直接隐藏（sites RxList 响应式）。
  **实现注意**：Obx 内判定必须先读 `sites.length` 注册依赖——
  `firstWhereOrNull` 迭代 RxList 不注册（AGENTS Obx 块①同款），
  站点装载完成后按钮才可靠出现 ✓
- **Q4 输入**：多行 TextField（长链接换行显示），提交取第一行非空 ✓
- **Q5 剪贴板预填**：开启，仅 http(s) 链接 ✓
- **Q6 历史**：推送详情走既有历史逻辑，进历史 ✓

## 八、实绩

- 真机全链路：顶栏纸飞机 → 弹层（剪贴板自动预填直链）→ 确认 →
  push_agent 详情自动播放（线路「推送」+ 集数标签 1/1）；
- `vod.push` 语义 id 可自动化驱动；
- 集数标签（详情页 EpisodeBoard 行尾 当前集/总集数）随本需求一并上线。
