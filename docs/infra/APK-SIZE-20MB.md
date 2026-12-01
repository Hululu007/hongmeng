# DsPlayer APK 极致精简调研报告（目标 ~20MB）

> 状态：已实施 ｜ 最后更新：2026-09-20
> 注：§4 附加项实质全部完成（iconfont 子树 2026-09-07 复发根治 / resConfigs / R8 full /
> shader 按需下载记为天花板——Flutter 资产不支持按变体条件打包，单包内无更小改法 / media_kit dart 层复核=非残留），明细见 §6 表。
> 结论先行：**Flutter 引擎 libflutter.so 11.2MB 是不可逾越的地板**。
> 在「保留双内核」前提下 36MB 已接近下限；要打进 20MB 档，
> 唯一可行组合是 **Exo-only 变体（移除 mpv）+ 依赖瘦身**，预估 20–22MB；
> MPV 需求由第二个包（MPV 版，35MB）或未来自编译精简 mpv（28–30MB）满足。

## 1. 现状解剖（arm64-release，压缩后实测）

| 组成 | 大小 | 性质 |
|---|---|---|
| libmpv.so | **14.18 MB** | media_kit 预编译 mpv+ffmpeg 全解码器 |
| libflutter.so | **11.20 MB** | Flutter 引擎（所有 Flutter 应用固定地板） |
| libapp.so | **6.88 MB** | Dart AOT（已 obfuscate；含 getx/material_ui/media_kit dart 层/dio/页面） |
| libmedia_kit_native_event_loop + helper | 0.96 MB | media_kit 配套 |
| mdi/fa 图标字体 | 0.73 MB | 已 tree-shake 过的残余 |
| classes.dex + resources.arsc + 其余 | ~0.9 MB | 插件 java 层/资源 |
| **合计** | **36.0 MB** | |

`--split-per-abi`（去 2 套 ABI，-67%）、`--obfuscate`、`--split-debug-info`、资产裁剪均已生效。

## 2. 体积的数学：20MB 档怎么凑出来

```
libflutter            ≥ 11.2  （不可减；换 engine 无意义）
libapp（裁剪后）      ≈  4.5   （移除 media_kit dart 层、图标库字体、未用大依赖）
ExoPlayer 插件        ≈  3.5   （video_player_android：dex + lib/exoplayer）
资源+manifest+arsc    ≈  1.0
─────────────────────────────
Exo-only 变体合计     ≈ 20.2 MB   ✅ 贴线达成
```

mpv 若要保留只能走并行包（见方案 C），或自编译精简压到 5–8MB 后合包 27–30MB。

## 3. 方案矩阵

| 方案 | 体积 | 工作量 | 内核能力 | 结论 |
|---|---|---|---|---|
| **A. Exo-only 变体**（拆出 media_kit 全部，播放仅 Exo） | **20–22MB** | 中（2–3 天）：kernel 接口已就绪，删 MpvKernel 注册 + flavor 条件依赖 + 裁图标库 | 直链/HLS/倍速/headers，无超分/截图 | **推荐，达标** |
| B. 自编译精简 mpv（裁 ffmpeg 解码器集 + strip） | 双内核 27–30MB | 大（1–2 周）：NDK 交叉编译 mpv/ffmpeg 全链，需长期维护脚本 | 保留 mpv 特性（少解码器） | 你已接受；建议 P2 单独立项 |
| C. 双 flavor 分发（`exo` 20MB 档 / `full` 36MB 档） | 按包 | 小（方案 A 完成后加 flavor 一键） | 按所选包 | **与 A 同一条路，交付形态** |
| D. 动态下发 libmpv（自建通道 + System.load） | 主包 20MB | 大：media_kit 不官方支持 side-load libmpv，需 hack | 双内核保留 | 风险高，不推荐 |
| E. 微优化集合（R8 full、resConfig、字体换内置 iconfont、shaders 按需下载） | -1~1.5MB | 小 | 无损 | **作为 A/B 的附加项** |

## 4. 方案 A 实施清单（达成 20MB 档）

1. **flavor 化依赖**：`pubspec.yaml` 拆 `dsplayer_exo` / `dsplayer_full` 两个入口或用 `--dart-define=KERNEL=exo` 条件注册内核；`media_kit*` 依赖在 exo 变体中通过条件 pubspec（` Masonry`：更直接的做法是保留依赖但 `--dart-define` 排除引用，**so 仍会进包** —— 所以必须用 **两个 pubspec_overrides 或 flutter_flavor 插件式裁剪**：
   - 最干净：`dart pub remove media_kit media_kit_libs_video media_kit_video canvas_danmaku` 出 exo 包（单独 git 分支/CI job），full 包走主分支
2. **libapp 瘦身**（-2~3MB）：
   - 图标：`font_awesome_flutter` + `material_design_icons_flutter`（0.73MB 字体）替换为**内置 iconfont 子集**（自建 ttf，只含 ~60 个图标，<30KB）
   - 移除 media_kit dart 层后连带 `canvas_danmaku` 保留（exo 也要弹幕 P3）
   - `re_highlight/fl_chart/uuid` 等确认零引用（已清）
3. **微优化**：
   - `android.defaultConfig.resConfigs("zh", "en")` 限定资源语言
   - R8 full mode + `shrinkResources true`
   - shaders（428KB）移至**首启按需下载**（超分是 MPV 内核功能，Exo 包直接不打包）
4. **验收**：`aapt` 确认单 ABI；`apkanalyzer` 复核 dex/so/assets 构成；实机安装可用

## 5. 交付形态建议

- `DsPlayer-<版本>-arm64.apk`（Exo 版，~20MB）→ 大众用户（实际产物名以 `pack/dist/` 为准）
- `DsPlayer-<版本>-full-arm64.apk`（双内核，~36MB）→ 进阶用户（现包改名即可）
- 桌面 Windows 恒为 MPV（29MB setup 不受影响）

## 6. 附加项执行结论（2026-09-01，阶段 B/C 复核）

| §4 附加项 | 状态 | 说明 |
|---|---|---|
| iconfont 子集替换 fa/mdi 字体（0.73MB） | ✅ 复发已根治（2026-09-07） | 首发 2026-09-01 移除后，MPV 内核把 fa/mdi 依赖带了回来——fa 仅用 lock 两图标、mdi 是零引用死重。第三方包字体**零引用时 icon tree shaker 不剔除、整包进 APK**（mdi 1.3MB，flutter#191733）。已换 `Icons.lock/lock_open` 并彻底移除两依赖；docs/RELEASE.md §四新增「构成复查」门禁防再次回包 |
| `resConfigs("zh","en")` | ✅ | `android/app/build.gradle.kts` `resourceConfigurations` |
| R8 full + shrinkResources | ✅ | release `isMinifyEnabled`/`isShrinkResources` + `proguard-rules.pro`（media_kit JNI 保守 keep）；已过 release 出包验证 |
| shader 资产随 MPV 插件化剥离 | ⏸ 天花板 | Anime4K glsl 仍被打进 assets：桌面 MPV 内核**在用**（`asset://` 加载），Flutter 资产不支持按变体条件打包；要剥需拆 flavor/双 pubspec（方案 C 交付形态），单包内无更小改法（ponytail 记录上限） |
| media_kit dart 层二次瘦身（§4.2） | ✅ 复核=无需动 | 插件化架构下 media_kit dart 层**不是残留**：MPV 内核经跨包 dlopen 后仍需 dart 层驱动（`KernelPluginManager.ensureMpvLoaded` → `MediaKit.ensureInitialized(libmpv:)`）。删除即砍掉 MPV 内核能力，与「本体 Exo-only + MPV 插件」前提冲突。维持现状 |
