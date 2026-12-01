# TV 键盘与手机推送输入设计

> 状态：部分实施（P0 键盘+搜索 TV 化、P1 推送链路已完成并 tv34 验收，2026-09-24；键盘已过 2026-09-26 盒子真机验收（`3be8d2b` 实施记录含 MAX1 键盘 sheet 录入回填）且键帽全走 DsFocusable（isTv 焦点视觉已落）、词区跨区 D-pad 可达（`499c87f` 几何遍历）；**词区显式导航与 §六待议协议项（do=danmaku/control 等）待后续**） ｜ 最后更新：2026-10-01 ｜ 关联代码：lib/pages/search/ · lib/pages/common/tv_keyboard.dart · lib/services/gateway/push_router.dart ｜ 原型：[prototype/20-tv-keyboard-push.html](prototype/20-tv-keyboard-push.html)

## 一、背景与口径反转

- **旧口径（已反转）**：2026-09-24 前，TV 搜索输入按「IME 优先」处理、九宫格键盘暂不做（见 ROADMAP 阶段 L 末条）；原型 19 的 05 搜索屏画有「拼音九宫格右置」布局，同样未实施。
- **新口径（本设计，2026-09-24 用户指示）**：照 **FongMi/TV**（`<FongMi-TV>`）范式做 Flutter 版——**TV 自绘键盘 + 手机推送输入全面补齐**，「缺啥都做啥」。原型 19 · 05 屏作废，由**原型 20** 取代（布局从「右置九宫格」改为 FongMi 同构「左置全键盘 + 右侧历史/热词词区」）。
- **为什么 TV 必须自绘键盘**：真盒子普遍没有遥控器友好的系统 IME（无预装输入法 / 焦点跳进 IME 后出不来 / 无法用 D-pad 打字），「弹系统 IME」在 TV 形态下等于不可用。FongMi leanback 版的做法就是搜索页完全弃用系统 IME、全自绘键盘。
- **中文输入的现实**：FongMi 用注音→拼音→爱奇艺 suggest 联想接口选中文词（台湾生态）；大陆**没有稳定公开的拼音→汉字联想 API**，注音方案不可移植。本设计的中文输入主力路径是：**搜索历史 / 热搜词点选**（TV 上最高频的输入替代）+ **手机推送搜索**（手机网页打中文推给 TV）。自绘键盘本身提供拼音/英文/数字字面直搜（部分源支持）。此预期管理写进 UI 文案。

## 二、参考实现调查结论（FongMi/TV，leanback flavor）

| 能力 | FongMi 实现 | 关键文件 |
|---|---|---|
| 自绘键盘 | 7 列 RecyclerView 网格：功能键行 7 图标 + A-Z/0-9 字符区；键帽 40dp | `leanback/.../adapter/KeyboardAdapter.java` · `custom/CustomKeyboard.java` |
| 键盘功能键 | 推送 / 光标← / 光标→ / 退格（触摸长按清空）/ 搜索 / 注音切换 / 切站 | 同上 |
| 搜索页布局 | 左列（输入框+键盘 ~330dp）+ 右侧 NestedScrollView（历史 + 热/联想词，Flexbox chip 流） | `leanback/res/layout/activity_search.xml` |
| 焦点流 | Activity 层 `dispatchKeyEvent` 按焦点区域统一分派：键盘第一行↑回输入框、键盘边界吃键防逃逸、跨区按 X 坐标就近对齐、`onResume` 焦点还输入框 | `leanback/.../SearchActivity.java` |
| 热词/联想 | 空输入→360kan 热榜；有输入→爱奇艺 suggest 联想（注音先转拼音） | `SearchActivity.getWord()` |
| 推送服务器 | NanoHTTPD 9978 起顺延被占递增；`/action?do=` 协议；EventBus 投 UI | `server/Server.java` · `server/process/Action.java` · `event/ServerEvent.java` |
| /action 协议 | `do=search(word)`/`push(url)`/`setting(text,name)`/`danmaku`/`control`/`file`/`cast`/`sync`/`refresh` | `Action.java` |
| 推送行为 | 推词→拉起搜索页**自动搜索**；推 URL→`push_agent` 伪站直链**立即播放**；推配置→弹窗开着才填充 | `HomeActivity.onServerEvent` · `SiteApi.detailContent` |
| 推送引导页 | 二维码（内容 `http://IP:port/?tab=N`）+ 地址文本 + 「推剪贴板」按钮；无已推列表 | `leanback/.../PushActivity.java` |
| 手机 Web 面板 | 纯静态 assets `index.html`（5 tab：搜索/推送/弹幕/設定/本地），`$.post('/action')` | `assets/index.html` · `js/script.js` |
| 低频输入场景 | 接口配置/UA/弹幕 API/MPV 配置等弹窗全部**系统 IME + Web 设定推送填充**；自绘键盘**只有搜索页一处** | `dialog_config.xml` 等 |

## 三、差距清单与决策

| # | FongMi 能力 | 我方现状 | 决策 |
|---|---|---|---|
| 1 | 搜索页自绘键盘 | TextField + 弹系统 IME | **P0 做**（§5.1/5.2） |
| 2 | 搜索历史/热词焦点化 | 已有历史（20 条）+ 热搜榜，未接焦点视觉 | **P0 做**（§5.2） |
| 3 | 推送服务器 `/action` | LocalGateway 已在 9978 起顺延 0.0.0.0 监听（主 isolate），无推送路由 | **P1 做**（§5.3） |
| 4 | 推送引导页（二维码） | 无；`qr_flutter: ^4.1.0` 已在依赖 | **P1 做**（§5.4） |
| 5 | push 伪站直链播放 | 无（播放链接弹窗仅展示） | **P1 做**（§5.5） |
| 6 | 手机 Web 面板 | 无 | **P1 做**，3 tab（搜索/推送/设定）（§5.6） |
| 7 | 键盘光标移动/重复删除 | — | 随键盘做：光标←→、KeyRepeat 连删（§5.1） |
| 8 | 注音/拼音联想接口 | 无 | **不做**（§六） |
| 9 | 语音搜索 | 无 | **不做**（§六） |
| 10 | do=danmaku / do=control / 本地文件 / 投屏同步 | 无 | **待议**（§六），协议路由预留 |
| 11 | 低频输入场景 | 设置各表单/弹幕搜索弹 IME | 照 FongMi：**保持系统 IME（OK 显式唤起）+ Web「设定」推送填充接口配置**（§5.7） |

## 四、总体架构

```
手机浏览器 ──GET /push──▶ LocalGateway(主 isolate, 9978+) ──伺服 assets/web/push/index.html
    │                          │
    └─POST /action?do=… ──────▶ PushRouter（网关新路由）
                                   │ PushInbox（主 isolate 事件出口）
                                   ├─ do=search ─▶ 搜索页（自动搜索）
                                   ├─ do=push   ─▶ push 伪站直链播放
                                   └─ do=setting─▶ 接口添加页预填

TV 端：TvKeyboard（通用组件）─▶ 搜索页（左键盘右词区）
        推送引导页（二维码）◀── 键盘「推送」键 / 我的页宫格
```

- **零跨 isolate 复杂度**：`LocalGateway.start()` 在主 isolate 直绑 HttpServer（mediaProxy 才是子 isolate 转发层），推送路由收到请求后直接经 `PushInbox` 回调进 UI 层，无需消息通道。
- **协议与 FongMi 同名同参**（`/action?do=`），第三方网页/遥控工具生态零成本兼容；手机面板放 `/push` 路由。
- **端口**：沿用 LocalGateway 9978 起顺延（≤9998），二维码内容 `http://<LAN-IP>:<port>/push`。

## 五、详细设计

### 5.1 TvKeyboard 通用键盘组件

新文件 `lib/pages/common/tv_keyboard.dart`（无业务依赖，纯受控组件）：

- **布局**：7 列网格（FongMi 同构），总 7 行：
  - 行 0 功能键 7 枚：`推送` / `←` / `→` / `⌫` / `搜索(⏎)` / `清空` / `IME`；
  - 行 1–5：`A–Z + 0–8`（35 键，5 行排满）；
  - 行 6：`9` + 空格键（跨 6 格）。
- **键帽**：DsFocusable 包装（TV 焦点视觉/OK 三键激活全形态统一结构）；方向遍历走 SDK 几何策略（网格天然支持，无需自写 traversal policy）。
- **文本操控**：外部传入 `TextEditingController` + `onSearch` 回调。插入在光标处（保留 `controller.selection`）；`←/→` 移动光标；`⌫` 删光标前一字符，**长按连删**用 `Focus.onKeyEvent` 的 `KeyRepeat` 事件（遥控器按住 OK 持续重发，比 FongMi 触摸长按清空更适合遥控）；`清空` 一键全清；输入上限 50 字符（FongMi 20，我方放宽）。
- **IME 键**：显式 `requestKeyboard()` 弹系统 IME 的回退通道（有可用 IME 的盒子/触摸设备用）。
- **推送键**：回调 `onPush`（由宿主页决定行为，搜索页里=打开推送引导页）。
- **不弹系统 IME 的抑制**：TV 形态下输入框 OK 键由宿主页 Shortcuts 接管（见 §5.2），键盘自身不管 IME 策略。

### 5.2 搜索页 TV 化（横屏形态）

`lib/pages/search/search_page.dart` 横屏分叉（`isLandscapeUiForm`）：

- **布局**（原型 20 · 屏 A）：壳 Rail 右侧内容区左右分栏——左列固定 ~330dp（输入行 + TvKeyboard），右列弹性（搜索历史卡 + 热搜榜，均为 DsFocusable chip 流，复用 `TagChipFlow`/热搜现有布局档）。
- **键盘显隐状态机**：无结果时恒显示；发起搜索后**键盘收起**（结果网格占满右列+左列），输入行常驻顶部（显示关键词）；BACK / 点输入行 / 顶部「改关键词」→ 键盘重新展开。（FongMi 是搜索跳独立聚合页；我方保持单页搜索行为，收起键盘等价达成「结果最大化」。）
- **焦点流**（对齐 FongMi dispatchKeyEvent 语义，用 Flutter 焦点机制表达）：
  - 输入框 TV 形态下 OK = 跳到键盘首键（Shortcuts 覆盖 ActivateIntent，**不弹系统 IME**）；
  - 键盘行 0 ↑ = 回输入框；键盘区边界方向键吃掉（DsFocusable `onDirection` 拦截，防焦点逃出键盘）；
  - 右列词区 ↔ 左列：几何遍历自然跨区（ReadingOrderTraversalPolicy 带宽相交+就近对齐，即 FongMi `findNearestInLastRow` 的 SDK 等价物）；
  - 页面进入时焦点落输入框（对应 FongMi `onResume` 还焦点）。
- **词区点选** = 填入关键词并立即搜索（历史/热词同行为）；历史长按删除在 TV 上由词卡焦点态内的删除入口承担（触摸长按保留）。
- **竖屏形态完全不动**（tap 弹系统 IME 照旧）。
- **tv34 验证通道**：tv34 是手机镜像（`isTv` 恒 false），tap 仍会弹软键盘；加 DebugAutomation `action tvkb --es arg 0/1` 调试开关强制 TV 键盘语义（抑制 IME + OK 跳键盘），模拟器可完整验收键盘链路。

### 5.3 推送服务器（网关 `/action` 路由）

`lib/services/gateway/` 新增 `push_router.dart` + `push_inbox.dart`：

- **路由**：LocalGateway `_handle` 挂 `/action`（GET/POST 均收，POST 表单或 query 同参等价）与 `/push`（§5.6）。响应带 CORS `Access-Control-Allow-Origin: *`（任意网页可推，FongMi 同款）。
- **协议一期**：
  - `do=search&word=<词>` → `PushInbox.onSearch(word)`；
  - `do=push&url=<文本>` → 嗅探 `extractUrl` 提取真实 URL（http/https/磁力/电驴/thunder 同 FongMi 正则口径）→ `PushInbox.onPush(url)`；
  - `do=setting&name=<名>&text=<接口URL>` → `PushInbox.onSetting(name, text)`；
  - 其余 `do=` 值返回 501 + 提示（协议已预留位，§六待议项）。
- **PushInbox**：主 isolate 单例，UI 层（main.dart 初始化）注册三个回调；未注册时网关直接 202 接受丢弃。行为：
  - `onSearch` → `Get.toNamed(搜索页, arguments: PushSearchArgs(word))` 自动搜索（已有搜索结果页时复用该页发起新搜索）；
  - `onPush` → push 伪站直链播放（§5.5）；
  - `onSetting` → 跳接口添加表单并预填名称+地址（比 FongMi「弹窗开着才收」更主动；已在表单页则直接填充）。
- **安全口径**：网关 0.0.0.0 绑定（媒体代理语义既定），`/action` 无鉴权=局域网信任模型（FongMi 同款，暴露面=推词/推 URL 播放/填接口表单，低危）；**配对码（PIN）列为待议增强**，一期不做。

### 5.4 推送引导页（TV 端 UI）

- 新路由 `Routes.push` 全屏页（不进壳）：居中 **二维码 220dp**（`qr_flutter`，内容 `http://<LAN-IP>:<port>/push`）+ 地址文本 + 提示文案（「手机浏览器扫码或输入地址 → 打字搜索 / 推链接给电视」）+ `推剪贴板` 按钮（读本机剪贴板提 URL 电视——FongMi 同款捷径）。LAN IP 取网关既有的本机地址解析。
- 入口两处：搜索页键盘功能键「推送」；「我的」页宫格新增「手机推送」项。
- 页面控件接 DsFocusable（遥控器可达），进页焦点落剪贴板按钮。

### 5.5 push 伪站直链播放

- 照 FongMi `push_agent` 模式：内存伪 site（`key='push'`，`name='手机推送'`，不进源列表/不持久化），detail/play 全直链特判——`vod_id` 即播放 URL，`play_url` 原样返回给内核（headers 空）。挂 `SiteService`/T4 分流处的 push 特判 + `DetailController` 宿主打开播放器。
- 播放中再推新 URL：复用换源/切集链路直接 `setDataSource`（不新开页面，优于 FongMi 的再开实例）。

### 5.6 手机 Web 面板（`/push`）

- 静态资源 `assets/web/push/index.html`（+内联 CSS/JS，零依赖零构建），网关读 assets 伺服；`?tab=` 直达面板（FongMi 同款）。
- **一期 3 tab**：
  1. **搜索**：输入框 + 确定 → `POST /action {do:'search'}`；
  2. **推送**：链接输入框 + 确定 → `do:'push'`；
  3. **设定**：名称 + 接口地址 → `do:'setting'`。
- 弹幕发送 / 本地文件 / 播放遥控 tab 不做（§六）；页面顶部显示 TV 端应用名与连接状态文案。
- 资产声明：`pubspec.yaml` assets 增加 `assets/web/push/`。

### 5.7 其余输入场景（照 FongMi「低频走 IME + Web 兜底」）

| 场景 | TV 行为 |
|---|---|
| 接口添加/编辑表单、电视地址、UA、agent 配置等设置页输入 | OK 显式唤起系统 IME（Flutter D-pad 聚焦 TextField 不自动弹 IME，OK 的 ActivateIntent 才 requestKeyboard——天然即「显式唤起」语义，无需改动）；无 IME 盒子用 Web「设定」推送填充接口配置 |
| 弹幕搜索 sheet | 同上，保持 IME |
| 童锁密码 | 已是自绘七段格子，不动 |
| 手机推送的设定填充 | §5.3 `do=setting` |

## 六、不做与待议

- **不做**：注音/拼音→汉字联想接口（无稳定公开 API）；语音搜索（GMS 依赖，国产盒子不可用）；T9 九宫格（原型 19 · 05 作废的理由——汉字引擎不可行，字母全键盘信息密度更高）。
- **待议（协议路由已留 501 位）**：`do=danmaku` 弹幕发送（依赖播放中状态+我方弹幕体系扩展）、`do=control` 手机遥控播放、本地文件浏览/上传、设备间同步/投屏、网关配对码 PIN。

## 七、实施计划

- **P0 键盘与搜索 TV 化**：`TvKeyboard` 组件 + 搜索页横屏分叉（布局/焦点流/键盘状态机/词区焦点化）+ DebugAutomation `tvkb` 开关。验收：tv34（tvkb=1）全键盘链路 + 手机横屏不回归。
- **P1 推送链路**：网关 `/action` + `/push` 路由 + `PushInbox` + push 伪站 + 推送引导页 + Web 面板 3 tab + 我的页入口。验收：手机浏览器推词→TV 自动搜索、推 URL→直接播放、设定→表单预填；tv34 + 真盒子各一轮。
- **P2（随批次收尾）**：焦点视觉缺口顺带统一（详情按钮排/控制栏等补 DsFocusable，见 ~~TV-LANDSCAPE-IMPLEMENTATION §八遗留~~，交接单已删除）；`do=` 待议项按用户排期。

每批 `flutter analyze --no-pub` + `flutter test --no-pub` 门禁 + 模拟器截图验收，纪律同阶段 L。

## 七A、实施记录与设计偏差（2026-09-24，P0+P1 完成）

- **BACK 唤回键盘 → AppBar「键盘」按钮**：TV 形态壳无 PopScope 返回链（既有事实），BACK 语义挂不上；结果态 AppBar 加「键盘」钮（UiActions `search.keyboard`）等价实现。
- **push 伪站 → 复用 push_agent 源机制**：项目已有完整 T4 推送协议（push_sheet + `SiteController.to.pushAgent` + PUSH-PROTOCOL.md），`pushContentViaAgent` 抽共享后 PushInbox.onPush 直达；无 push_agent 源时 toast 报错。未新建伪站。
- **do=push 的 URL 提取未做**：与 push_sheet 口径一致直接传原文（push_agent 源/详情页自己处理嗅探）。
- **IME 抑制靠 readOnly 而非 Shortcuts**：TextField 内层 DefaultTextEditingShortcuts 的 ActivateIntent 先于外层覆盖命中，Shortcuts 覆盖拦不住 IME——readOnly 是唯一可靠抑制位（tv34 实锤）；IME 键临时解锁。
- **已知限制**：①键盘→词区 D-pad 几何跨区不可达（键盘行内消费 RIGHT；词区点选暂依赖触摸，真机 isTv 焦点视觉后定显式导航方案）；②连删 KeyRepeat 未真机验证（adb 无法模拟长按 repeat，SingleActivator includeRepeats 语义保证）；③`do=push` 播放依赖 push_agent 源可达。

## 八、验收清单

1. ✅ tv34（2026-09-24 实测，tvkb=1）：键盘态布局/方向遍历/OK 插字符/键盘↑回输入行/首键 autofocus 落位/推送键→引导页/搜索后键盘收起+「键盘」钮唤回全通过。
2. ✅ tv34：竖屏模式推词搜索与现状一致（无键盘，回归红线过）；词区历史/热搜渲染正常（D-pad 跨区进入为已知限制见 §七A）。
3. tv34 部分✅：tvkb 语义 IME 抑制生效（readOnly 修复后结果态 OK 不再弹 IME）；真盒子无 IME 环境全程搜索待真机。
4. ✅ tv34（宿主浏览器代手机）：`/push` 三 tab 渲染+连接探测正常；推中文词「狂飙」→TV 搜索页自动搜索（含已在搜索页同步）；推接口→「接口配置·添加接口」对话框名称/地址预填（2026-09-27 纠偏：原落成手动添加源对话框，按用户需求改回设计原意——推的是接口配置非单条源）；推直链→到达详情页（出画面依赖 push_agent 源可达，tv34 环境宿主服务未跑，登记）。
5. `analyze`/`test` 全绿；新增 Web 面板资源不增打包体积焦虑（单 html <30KB）。
