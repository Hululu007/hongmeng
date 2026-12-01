# Web 源多开挂机窗口设计

> 状态：已实施（v2 真机验收核心全过：ds 桥转发链路/BACK 分层/独立任务栈；沉浸视觉细节留用户日常确认） ｜ 最后更新：2026-10-14 ｜ 关联代码：android/.../WebWindowActivity.kt、lib/services/web/web_window_bridge.dart、lib/pages/web/web_pane.dart

## 〇、一句话定位

**把一个 Web 源页面挪进独立任务栈的原生 WebView 全屏窗口**——最近任务独立卡片、可多开（上限 3）各挂不同源；窗口形态与能力对齐主窗全屏页（沉浸 + `#fs=1` 锚点 + ds 桥全能力），Cookie/localStorage 与主窗互通（登录态免登）。灵感来源：智能安装双任务 bug（ImportGateActivity 独立 taskAffinity 裂栈机制）的反向刻意利用。

> v1（3ba3b31a）曾按「纯挂机残血版」实现（常驻顶栏 + ds/fm no-op 桩），用户实锤两点不满——无全屏查看效果、失去 ds 桥能力——v2 重做为完整形态。

## 一、机制链路（v2）

```
WebUrlChip 菜单「新窗口打开」（onNewWindow，Android-only）
  → WebPane._openInNewWindow():
      url = 当前页面（剥 fragment 拼 #fs=1——页面自行进全屏布局，主窗全屏页同款锚点）
      env = _buildEnv() 快照（fullscreen:true / scope:'win'）
  → WebWindowBridge.open: ext=WebBooster.sourceOf + ds.js=dsJsSource(env)
  → MethodChannel webwin {url,name,ext,ds} → MainActivity:
      上限 3 拦截（aliveCount）→ ext/ds 存静态表（Intent extra 有 1MB Binder 上限）
      → NEW_TASK|MULTIPLE_TASK 启动 WebWindowActivity（分配 winId）
  → WebWindowActivity（taskAffinity=${applicationId}.webwin，独立卡片可多开）：
      沉浸全屏（IMMERSIVE_STICKY）+ 右上浮钮（PopupMenu：刷新/复制链接/关闭）
      注入 shim（flutter_inappwebview.callHandler 假体 + __dsResolve 回程表
      + __dsEval Promise-aware 远端求值）+ ds.js + ext（onPageStarted/
      p>=10/onPageFinished/doUpdateVisitedHistory 多时机幂等补注）
      BACK 三层：__dsBack 征求（250ms 超时兜底）→ 网页历史 → 关窗
      onResume/onStop 直发 dsforeground/dsbackground
```

## 二、ds 桥全能力（v2 核心）

页面信封 `__dsNative.call` → 原生 JS interface（主线程）→ `webwin` 通道
`onBridgeCall{winId,callId,args}` → **主引擎** `WebWindowBridge` →
`DsBridge.forWindow(siteKey, scope='win', hook)` 分发（req/store/openVod/
nav/sys 全命名空间）→ 结果 `bridgeResult` 回程 → `__dsResolve` resolve 页面
Promise。真机实锤：歪比巴卜源页面在窗口内自发 `ds.store.get`/`ds.req.req`
全部 ok（JS→原生→主引擎→回程全链路）。

- **toast**：主引擎 SmartDialog 在主任务（窗口盖着看不见）→ hook 转**原生
  Toast**。
- **nav.back / fullscreen(false)**：hook 转 `winBack`/`winExit`（窗口自身
  后退/关窗）。
- **openVod/fmplay/fmvod**：主引擎开详情页（主壳导航栈）+ `focusMain`
  拉主任务前台（REORDER_TASKS，moveTaskToFront）——「用 DsPlayer 播放」
  跳壳子体验闭环。
- **webresolve 哨兵**：`WebResolveRegistry.registerRemote(owner, ep,
  remoteResolve)`——回查时经 `evalJs` 通道在窗口页面执行
  `__dsResolver(ep)`（`__dsEval` 包装 Promise-aware，结果
  `__dsNative.evalResult` 回传主引擎）；窗口销毁 `onWindowGone` →
  detach 全部哨兵（「源页面已关闭」语义与主窗一致）。

## 三、关键决策与理由

1. **原生 WebView + 桥转发主引擎，不用 Flutter 多引擎**：WebPane/DsBridge
   能力依赖 GetX/Hive 进程级全局态（第二引擎打不开同一 Hive box 是硬阻塞）；
   每引擎 +50~100MB vs 原生 WebView 40-60MB；能力留在主引擎经通道转发，
   两全。`flutter_inappwebview` Android 底层就是 `android.webkit.WebView`，
   全局 CookieManager/WebViewDatabase 进程级唯一——**登录态天然互通**。
2. **MULTIPLE_TASK 多开**：同 affinity 下 NEW_TASK 只会复用既有任务，
   `NEW_TASK|MULTIPLE_TASK` 禁用查重复用、每次必新建——即多开语义。
3. **脚本走静态表**：ds.js/ext 文本（KB 级）Intent extra 有 1MB Binder
   上限；id 键控，onCreate 取走不删（recreate 可再取），onDestroy 清。
4. **注入时机多点位幂等**：原生 WebView 无 AT_DOCUMENT_START——
   onPageStarted + p>=10 + onPageFinished + doUpdateVisitedHistory 全幂等
   守卫补注（__dsWinShim/__dsInjected/__dsBooster）；ds.js 自带桥就绪
   100ms 轮询（3s 上限），shim 晚注入亦自愈。**已知局限**：页面 head
   第一行同步探测 window.fm 的极端时序可能 miss（onPageStarted 的
   evaluateJavascript 可能落旧文档）——此类源在窗口内自行降级，主窗完好。
5. **configChanges 全家桶**：防旋转销毁 WebView 重载页面——挂机大忌。
6. **初始 URL = 当前页面**（用户拍板）：挂的是正在看的页；file:// 本地源
   的 `_url` 已是网关 URL，窗口与主壳同进程可达，主壳活=网关活=窗口活。

## 四、已知局限

- 页面内下载链接无响应（onDownloadListener 未做）。
- Android 8+ 后台 JS timer 系统级节流，熄屏长时间挂签到类脚本可能延迟。
- 系统内存紧张时后台窗口可能被回收（卡片保留、Activity 重建后桥自动恢复——见二·isFinishing 区分）。
- 换源/嗅探测试不在窗口内提供（窗口定位=单源挂机+播放推送）。
- head 第一行 polyfill 探测的极端注入时序（见三·4）。

## 四b、关窗行为（2026-10-14 用户实锤根修）

用户实锤两问题：①浮钮「关闭窗口」回桌面而非主窗口（裸 finish 落到「栈下方任务」，用户中途回过桌面即落桌面）；②关窗后最近任务卡片残留，点空卡片复活窗口但 ds.js/ext 已清 + Dart 桥条目已摘 = 无桥空壳。修法三条：

1. **closeToMain 统一关窗出口**（浮钮菜单/BACK 终点/nav.back 无历史/winExit 全走它）：先 `moveTaskToFront(mainTaskId)`（MainActivity onCreate 注册）再 `finishAndRemoveTask()`（卡片一并移除）。
2. **payloadStore 不在 onDestroy 清**：进程级会话缓存（每窗 KB 级 × 上限 3，泄漏可忽略），残留卡片复活窗口仍有 ds.js/ext。
3. **sendWindowGone 仅 isFinishing 时发**：用户主动关窗才摘 Dart 桥条目/哨兵；系统回收（isFinishing=false）条目保留，重建 onCreate 后桥立即恢复可用（live 表 onCreate 重注册）。

## 五、验收清单

- [x] analyze 零问题 + dev.ps1 verify（web_bridge/web_resolvers/web_pane 改动面 186 用例）
- [x] 独立任务栈卡片 + MULTIPLE_TASK 多开（v1 实测 3 窗 3 任务并存，v2 沿用同机制）
- [x] 上限 3 拦截（第 4 次无新任务，v1 实测，v2 沿用 aliveCount 同逻辑）
- [x] ds 桥转发链路（页面真实 ds.store.get/ds.req.req 全 ok；wineval 通道就位）
- [x] BACK 三层（重开窗实测：窗口关→回主任务）
- [x] openVod 推壳子 + focusMain 拉主任务前台（机制就位，随桥链路同路径）
- [ ] Cookie 登录态互通（机制必然：同一 android.webkit 全局存储；留用户日常确认）
- [ ] 沉浸全屏视觉 + `#fs=1` 页面全屏布局（留用户日常确认）

## 六、自动化通道

- UiActions `web.newwin`（WebPane 开窗）
- DebugAutomation `wineval <js>`：对最近窗口 Promise-aware 求值（桥链路/
  ds.js 注入/resolver 的真机验证口，结果打 logcat `[DSDEBUG] wineval`）
