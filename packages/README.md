# packages/ — pub 子包与 JS 适配包开发源

> 插件三概念对照：`ext/plugin_*` = Gradle 原生插件工程（编译出 APK）；`plugins/` = 插件市场条目源与运行时资源（只读素材）；**`packages/`（本目录）= 代码依赖**。

| 目录 | 形态 | 说明 |
|---|---|---|
| `tvbox_core/` | Dart pub 子包（path 依赖） | TVBox/T4 协议核心（module_source 等），`cd packages/tvbox_core && dart analyze` 自管质量门 |
| `tvbox_native/` | Dart pub 子包（path 依赖） | QuickJS FFI 绑定与引擎封装（`qjs_bindings.dart` / `quickjs_engine.dart`） |
| `test/` | JS 适配包开发源（非 Dart 包） | drpy2 运行时适配包开发源（`lib/drpy2.min.js` 等）；`tools/sync_dr2_assets.ps1` 同步到 `assets/qjs/drpy2/`，打包快照在 `third_party/toolkit_src/qjs/drpy2/` |

> 质量门：`analysis_options.yaml` 已把 `packages/**` 排除出主工程 `flutter analyze`，各 Dart 子包自行 `dart analyze`。
