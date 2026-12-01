# WebView 嗅探深化设计（SNIFFER-DESIGN）

> 状态：已实施 ｜ 最后更新：2026-09-20 ｜ 关联代码：lib/services/t4/sniffer.dart
> 注：资源级嗅探已于本轮核实为**已实现**（`sniff_runner.dart` 的 onLoadResource 资源级监听
> + fetch/XMLHttpRequest 注入上报 + 噪音过滤 priorityOf + m3u8 #EXTM3U 校验），此前元信息滞后。
> Windows 桌面端按一期决策继续禁用（desktop_webview_window native 崩溃，见 §一）。
> 现状：`lib/services/t4/sniffer.dart` —— Android 用 webview_flutter 全屏嗅探页
> （导航拦截 + fetch/XHR 注入上报），**Windows 一期禁用**（desktop_webview_window
> 回调栈内 close 触发 native 崩溃）。本文档覆盖：桌面端重选型、资源级嗅探、
> 站点自定义规则、超时重试。

## 一、桌面（Windows）方案重选型

| 方案 | 评估 | 结论 |
|---|---|---|
| A. flutter_inappwebview 6.1+（Windows WebView2 后端） | 与 Android 同一套 shouldOverrideUrlLoading/onLoadResource API，一套代码双端；需 WebView2 Runtime（Win10 21H2+ 自带；缺失时提示装 Evergreen）；需 nuget（`tools/nuget.exe` 已就位） | **首选** |
| B. desktop_webview_window 复活 | 崩溃根因未定位（native 回调时序），再投入产出比低 | 备选 |
| C. 外部嗅探服务（drpyS `snifferUrl`） | 依赖用户自建服务，仅作兜底 | 保持为设置项兜底 |
| D. webview_windows（社区 WebView2 包） | 已停维护，Dart 层 API 老旧 | 否 |

实施要点：
1. pubspec 加 `flutter_inappwebview`（**移除** `desktop_webview_window` 依赖，插件工程不受影响）；
   注意 AGP 9 兼容——`flutter_inappwebview_android` 需要的 proguard 文件问题曾被迫换库，
   若复装后 gradle 报 `proguard-android.txt` 缺失：在 `android/app/build.gradle.kts`
   显式指定 `-dontobfuscate` 版 proguardFiles 或用其 fork 版（以实测为准，卡住超半天直接退回方案 C 兜底并记录）。
2. `SnifferService.webSniff` 按 `defaultTargetPlatform` 分派：Android/iOS 走现有
   webview_flutter 路径；Windows 走 InAppWebView headless（`HeadlessInAppWebView`，
   不弹窗）+ `shouldOverrideUrlLoading` + `onLoadResource` 同规则匹配；命中 `dispose()`。
3. WebView2 缺失检测：初始化失败 → toast「需要 WebView2 运行时」+ 复制下载链接。
4. 回归后再删 sniffer.dart 里 desktop 禁用注释分支。

## 二、候选 URL 治理（双端共用）

现状 `isMediaUrl` 只做特征匹配，取首个命中。改进（命中质量）：

1. **优先级**：`.m3u8` > `.mp4/.flv/.mkv` > 其他（`type=m3u8` 等模糊特征）。
   收集窗口期（首个命中后继续监听 1.5s）内多候选时按优先级取最高；同级取**最后出现**（正片通常后到）。
2. **过滤噪音**：排除 URL 含 `/ad/`、`preroll`、长度 < 30 的资源；m3u8 命中后可用
   HEAD/GET 首行校验 `#EXTM3U`（可选，超 500ms 放弃校验直接用）。
3. **嗅探中遮罩**：全屏嗅探页改为沉浸遮罩（页面仍在加载但用户看到的是「正在解析播放地址…」
   + 取消按钮 + 已捕获候选计数），不再是裸 WebView 页——观感与防误触。
   实现：`_SniffPage` 外层 Stack 加半透明遮罩层即可，WebView 保留在下层。

## 三、站点自定义嗅探规则

- 存储：`GStorage.site` 新 key `sniffRules`：`Map<siteKey, List<String>>`（正则字符串列表）。
- 匹配顺序：站点自定义规则（任一命中即取）→ 内置特征 `isMediaUrl`。
- UI：设置页「嗅探」分组 → 「站点规则」列表页（源名 + 规则编辑对话框，正则合法性即时校验
  `RegExp(...)` try-catch）。
- 读取：`webSniff(pageUrl, {String? siteKey, List<String> customRules})`，
  调用方（detail_page 嗅探分支）传入 `SiteController.to.current.value?.key`。

## 四、超时与重试

- 超时（`Pref.snifferTimeoutMs` 已有，默认 15s）未命中 → 遮罩显示「未捕获到播放地址」+
  双按钮：「重试」（重载页面再嗅探，最多自动 1 次后需手动）、「换线路」（pop 并回 detail 触发
  `playEpisode(line+1)`）、「取消」。
- 外部嗅探服务路径（`Pref.snifferMode == 'external'`）不变：`GET <snifferUrl>?url=...&mode=0...`
  解析 `data[0].url`；`parse_extra` 追加参数逻辑保留。

## 五、验收

1. Android：3 个 parse=1 源实测（嗅探命中率 2/3 以上）；自定义规则对特定站点优先于内置特征。
2. Windows：WebView2 环境下 1 个 parse=1 源嗅探成功；无 WebView2 机器给出明确提示。
3. 超时重试链路完整；嗅探期间无裸 WebView 闪现。
4. `flutter analyze` 0 error；真机回归直链源不受影响。
