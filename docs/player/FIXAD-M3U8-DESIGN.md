# m3u8 智能去广告（fixAdM3u8Ai 接入）

> 状态：已实施（真机验收待做） ｜ 最后更新：2026-10-10 ｜ 关联代码：lib/services/gateway/fixad_m3u8.dart

drpy 生态的 fixAdM3u8Ai 算法（URL 差异检测 + 逐段时长指纹 + DISCONTINUITY 孤岛/SSAI 后备四级流水）
接入 DsPlayer：依托 QJS 引擎插件执行，清单清洗经本机网关代理路由完成，播放内核零改动。

## 一、总体链路

```
开关（三点面板「智能去广告」/ 设置页播放行为，Pref.m3u8FixAd 全局持久）
  → playEpisode 各解析出口统一走 PlayResolver.applyPlayRewrites
      = applyFixAd(applyProxy(result, siteApi))        ← 顺序：代理模板在内、fixad 在外
      守卫：direct + http + 上游（rawUrl ?? url）显式 .m3u8 + 网关端口就绪
      命中 → url 包成 http://127.0.0.1:<port>/fixad?url=<enc>&headers=<enc json>
             rawUrl/rawHeaders 存档（不覆盖已有，保持指向最原始直链）
             headers 保留注入播放器（ts 分片播放器直连上游）
  → 内核 setDataSource(fixad URL) → LocalGateway /fixad → FixAdService.handle
      GET：LRU 缓存（32 项 / 10min TTL）命中 → 200 清洗清单
      未命中 → QjsRunnerPool.evalScript(assets/qjs/fixad_m3u8.js + 调用串)
      任何失败（qjs 不可用/JS 异常/结果非法/非 GET）→ 302 /mediaProxy 透传
```

## 二、JS 资产（assets/qjs/fixad_m3u8.js）

源文件 `tmp/todo/fixAdM3u8Ai.js`，**算法逻辑零改动**，仅做 eval 档宿主适配：

| 原版写法 | 适配后 | 原因 |
|---|---|---|
| `request(u,{headers})` | `req(u,o)?.content ?? ''` | 宿主 req 同步返回 `{code,headers,content}` 对象；drpy 的 request 在 drpy2.min.js 模块作用域，eval 档全局不可见 |
| `redirect:false, withHeaders:true` | `redirect:0` + 遍历 `resp.headers` 找小写 location | `_asInt` 对 bool 会抛；宿主响应头直接是对象属性无需 JSON.parse |
| `urljoin/urljoin2` | 内联 `new URL(u,base).href`（so 内置 URL 类） | 同上，模块作用域不可见 |
| `log()` | `console.log()` | evalScript 收集 console 回传 Dart 侧打日志 |
| `ss.toReversed()` | `ss.slice().reverse()` | ES2023 API，tvbox_native 引擎不支持 |
| （无） | 前置守卫 `#EXTM3U`/`#EXTINF` 缺失即原样返回 | php 中转误判 / master playlist 防误处理 |

另加两处空值防御（`last_url`/`firststr` 为 null 不崩，不影响算法路径）。
调用串由 Dart 侧拼接：`'…资产…\nfixAdM3u8Ai(jsonEncode(url), jsonEncode(headers));'`
——JSON 串即合法 JS 字面量，**永不裸拼接**（网关 0.0.0.0 可达，注入防御）。
req 为同步 FFI，全函数同步执行；池 callTimeout 60s，JS 内 req 默认 10s/次。

## 三、降级矩阵（去广告永不阻断播放）

| 层级 | 场景 | 处置 |
|---|---|---|
| UI 闸 | qjs 未装/停用 | 三点面板开关置灰 + availability 原因副文案（复用 Drpy3Service.availability 同闸判定） |
| 收口闸 | 开关关/非 direct/非 http/非 m3u8/网关未起 | applyFixAd 原样返回（判定用 rawUrl：代理模板 URL 的 base64 query 不含明文 .m3u8） |
| 路由闸 | qjs 不可用/JS 异常/超时/结果非 m3u8/非 GET | 302 `/mediaProxy?url=&headers=` 流式透传 |
| 终端兜底 | 内核 error | `_onDataStatusChanged` rawUrl 直连自愈（放带广告原片）——条件已放宽为「raw 非空即自愈」（原依赖 proxyPlayEnabled 单开关） |

边界：电视/音乐/本地 file:// 由 direct+http+m3u8 三重判定天然隔离；IDM 下载链路不套（下载器行为不可控，仅 applyProxy）；投屏经既有「回环地址→LAN mediaProxy 包装」链路天然兼容；qjs eval 与源 worker 互斥杀的交替 spawn 各几百 ms 可接受（缓存命中后不重跑）；PC 桌面 qjs-win/内置 dll + 网关均可用自动生效。

## 四、UI 与持久化

- **拦截感知 toast**：JS 尾部头尾对比统计（处理前后 ts 行数差 + `#EXTINF` 时长差，
  统一覆盖所有删除路径），经 `globalThis.__fixadStat` + IIFE 包装 `{m3u8, stat}` JSON 带回
  Dart；网关计算成功且 `stat.ts > 0` 时 toast「智能去广告：拦截 N 条，共 S 秒」
  （每条被拦截 ts 片段算一条；缓存命中/降级透传不提示，inflight 去重防并发双弹）。
- **三点面板**（player_settings_sheet 片源节）：SwitchListTile「智能去广告」，副文案「m3u8 点播去除贴片广告；可能影响弹幕时间轴」（用户拍板告知弹幕错位代价）；内嵌/全屏/三内核共用面板一处生效；`sheet.fixad` UiActions id（不可用态不注册）。
- **设置页**（player_tab 播放行为组）：同 Pref 只写状态（toast 下次播放生效）；播放中切换用面板（即时重载）。
- **DetailController.setM3u8FixAd**：写 Pref；在播 m3u8（rawUrl ?? url 判定）时 `playEpisode(keepPosition:true)` 保进度重载，重解析出口按新开关值自然收口。
- Key：`SettingBoxKey.m3u8FixAd`（默认关）。
- debug_automation：`action fixad`（arg on/off/空=toggle）。

## 五、涉及文件

- `assets/qjs/fixad_m3u8.js`（新）+ `pubspec.yaml` assets 声明
- `lib/services/gateway/fixad_m3u8.dart`（新，FixAdService：脚本加载/路由/缓存/URL 构造）
- `lib/services/gateway/local_gateway.dart`（`/fixad` 路由分支）
- `lib/services/play_resolver.dart`（applyFixAd/applyPlayRewrites，内部 7 处出口替换）
- `lib/pages/detail/detail_controller.dart`（嗅探/jx 出口替换、自愈条件放宽、setM3u8FixAd）
- `lib/pages/detail/widgets/player_settings_sheet.dart`、`lib/pages/settings/tabs/player_tab.dart`
- `lib/utils/storage_key.dart`、`storage_pref.dart`、`lib/services/debug_automation.dart`
- `test/fixad_m3u8_test.dart`（新，11 用例：纯函数/收口矩阵/路由 400+302/资产完整性）

## 六、验证

- 单测：`flutter test --no-pub test/fixad_m3u8_test.dart`（CI 无 so 正好覆盖 302 降级分支）。
- 真机配方：`dev.ps1 run` → 播放带广告 m3u8 源 → `am broadcast -a com.dsplayer.DEBUG --es action fixad --es arg on`
  → logcat `[fixad]` 看 JS 日志（差异广告总时间/处理耗时）+ 总时长缩短对比；
  qjs 停用态验证开关置灰与透传播放正常。

## 七、已知限制

- 无后缀 php 中转 m3u8（302→m3u8）不套：仅显式 .m3u8（保守起步，JS 前置守卫双保险，后续可放宽）。
- 去广告后总时长变短，弹幕时间轴错位（固有代价，副文案已告知）；续播进度可能被内核 clamp。
- 嵌套 master playlist 仅跟进「最后一行含 .m3u8」的子清单（原算法语义，多码率选择由源侧 qualities 承担）。
