# DR3 换核迁移：fjs → qjs_ultra（DR3-QJS-ULTRA-MIGRATION）

> 状态：已实施 ｜ 最后更新：2026-10-01 ｜ 关联：qjs_ultra Release `build-20260927-28a79e3`（worker 化配套升 `975e55b3`，qjs 1.0.5）、
> DsPlayer commit `e99c254`（换核）+ `2424fb9`（引擎 worker isolate 化）、dsplayer-plugin commit `d40fc01`（+ `86013e8` qjs 1.0.5）
> 本文取代 DRPY3-PLUGIN-DESIGN.md 成为 drpy3 运行时的权威设计文档；
> DR2-DR3-ARCHITECTURE-FAQ.md 中关于「双引擎/双 so」的问答已被本文 §二 取代。

## 一、结论速览（TL;DR）

1. **drpy3 源的执行引擎从 fjs（Rust rquickjs + frb）换成 qjs_ultra（自研魔改 QuickJS +
   高性能 C 扩展）**，与 drpy2 共用同一个 `libquickjs_bridge.so` 和「QJS 爬虫引擎插件」
   （plugin_qjs）。`plugin_fjs` / `libfjs.so` / `drpy3_fjs_host` / `fjs`（flutter_rust_bridge）
   全部退役。
2. **drpy3-fjs bundle 零改包**：bundle 对引擎的唯一依赖是 `globalThis.fjs.bridge_call`
   一个异步函数。`QuickjsEngine.installDrpy3Shim` 在装载 bundle 前提供该桥 + timers +
   atob/btoa 兜底；六环节导出经 `loadModuleToGlobals` 挂为 `__drpy3*` 全局函数，
   Dart 侧 `callAsync('__drpy3Call', ...)` 调度。
3. **异步桥**（qjs_ultra 新增）：JS 调异步宿主函数时同步返回 pending promise（JS await
   让出），Dart Future 完成后经 `qjs_settle_pending` settle 并泵微任务推进 await 链；
   前台 `evaluateAsync/callAsync` 泵循环等待 in-flight 调用与 Timer（fjs「前台等待 +
   后台兜底」两层模型的单 isolate 同步宿主移植版）。
4. **引擎 worker isolate 化（2026-10-01 `2424fb9`，qjs ≥ 1.0.5 前提）**：QuickjsEngine
   同步泵模型下纯 CPU 段（央视频 wasm 代理解密）同步占死主 isolate UI 线程——引擎池
   （每源一个 Drpy3Host）整体搬进独立 isolate（`drpy3_worker.dart`），主 isolate 经
   `Drpy3Service` 门面 SendPort 收发，执行模型与 cat 对齐。配套：so 新增
   `qjs_update_stack_top` 导出（根治 isolate 线程迁移后 quickjs 栈检查基线漂移的
   假爆栈，pubspec git ref 钉 `975e55b3`）；网关端口漂移经 `setGatewayPort` 消息
   动态同步（`QjsPluginManager.onPortChanged` 回调）。**ABI 约束不变**：worker 化
   本体（下版起）必须配 qjs 插件 ≥ 1.0.5。

## 二、双模式共存机制（dr2 同步 / dr3 异步）

兼容不在"一个引擎里"，而在"so + Dart 包"上，**模式跟着引擎实例走**：

| | dr2（tvbox_native 绑定） | dr3（qjs_ultra 绑定） |
|---|---|---|
| so | `libquickjs_bridge.so`（同一个） | 同左 |
| 宿主函数 | `registerFunction`：同步 trampoline，JS 阻塞等 Dart 返回 | `registerAsyncFunction`：同步返回 promise，Dart Future 完成后 settle |
| 执行位置 | worker isolate（`Isolate.spawn`，req 同步阻塞无所谓） | worker isolate（2026-10-01 `2424fb9` 起，引擎池整体搬离主 isolate；此前主 isolate 异步桥模型对纯 CPU 段（wasm 解密）无效） |
| req 语义 | 同步 HTTP | `await req()` → 桥 → Dart HttpClient |

同实例内两种注册可混用（dr3 bundle 内部即同步函数 + 异步桥共存）。隔离根基三层：
per-context 回调表（防跨 isolate SIGABRT，2026-09-20 补丁）、QuickJS 多 runtime 天然
隔离（独立内存池/GC）、so 进程级单实例。交叉验证测试 `dual_mode_test.dart`
（同 isolate 交错 + 跨 isolate 并发）两拓扑全绿。

## 三、兼容性矩阵

| 组合 | 结果 |
|---|---|
| 新 so + 旧本体 | ✅ ABI 只增不改（51 旧符号签名零变化），旧绑定不查找新符号 |
| 新 so + 新本体（本体 ≥ drpy3 换核版） | ✅ dr2/dr3 都正常 |
| 旧 so + 新本体 | ❌ 禁止——新绑定启动时查找 `qjs_alloc_buffer` 等新符号失败，dr2 一并不可用 |

发布纪律：**QJS 插件 so 先行升级或与本体同升**。

## 四、变更清单（2026-09-27）

- qjs_ultra：新增导出 15 个（异步桥 pending promise/alloc buffer + 超时中断 ctl +
  结构化异常 + promise settle + Date/BigInt + rejection 管道 + gc threshold），
  `abi/exports.txt` 至 66 符号；CI 37 测试全绿（含 drpy3 冒烟六环节 + 双模式交叉验证）
- DsPlayer：`drpy3_host.dart` 重写（qjs_ultra 版，handlers 与六环节接口不变）、
  `drpy3_service.dart` so 来源改 `QjsPluginManager`、pubspec 删
  fjs/drpy3_fjs_host/flutter_rust_bridge
- plugin_qjs：so 升级 + pluginVersion 1.0.2（市场 qjs 条目同步）
- 插件整合包 1.1.0：移除 fjs 子插件（build_bundle.ps1 清单 + 安装器 ITEMS）
- 市场：下架 fjs 条目；README 收录数/引擎要点同步

## 五、已知差异（fjs → qjs_ultra）

- 栈配置：fjs 名义 64MB 被 rquickjs clamp 到 6MB；qjs_ultra 按「≤ 宿主线程栈 3/4」
  护栏取 4MB（stackSize 超线程栈会段错误而非可捕获异常，契约见 JsEngineConfig）
- capabilities：`wasm: native` 两边都报，但 qjs_ultra 是真 wasm3（fjs 是 quickjs-ng 内建）
- TextDecoder：qjs_ultra 支持全部命名编码（含 gbk，C 层 textcodec），fjs 依赖源侧处理
- 未处理 rejection 语义：qjs_ultra 队列为「曾处于未处理状态」的诊断记录（不做 fjs 的
  身份撤单——同步模型无重放问题）
