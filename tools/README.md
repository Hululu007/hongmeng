# tools 开发工具

> 两个 PowerShell 脚本，封装 CLAUDE.md 里的环境铁律与高频命令。
> 均需 UTF-8 BOM（PS 5.1 中文兼容）；在仓库根目录或任意位置执行均可。

## 目录布局

| 位置 | 内容 |
|---|---|
| `tools/*.ps1` / `*.py` | 开发工具主入口（本 README 描述的就是这些） |
| `tools/dart-scripts/` | 杂项 Dart 脚本（`seed_sites.dart` / `test_client.dart` / `qjs_crash_probe.dart` / drpy3 基准源），原根级 `tool/` 并入此处（2026-11-04 架构收敛，消除 `tool/` 与 `tools/` 一字之差混淆）；运行方式 `dart run tools/dart-scripts/<name>.dart` |
| `tools/qjs_native/` | QuickJS so 重编与 ABI 闸门脚本 |
| `ext/plugin_*/` | Gradle 原生插件工程（不在本目录，见根 `ext/`） |

## dev.ps1 — 开发 CLI

环境（钉 Flutter 3.47.2 SDK、清镜像变量）自动处理，子命令：

| 命令 | 作用 |
|---|---|
| `analyze` | flutter analyze --no-pub（质量门） |
| `test [-File 名字]` | 离线单测；`-File sniffer_test` 跑单个文件（.dart 后缀可省） |
| `build-debug [-Abi arm64/arm32/x64]` | debug 包（默认 arm64） |
| `build-release` | 出包：split-per-abi + 混淆 + 符号表 + 拷 `pack/dist` + SHA256SUMS |
| `build-plugin` | MPV 插件 `gradlew assembleRelease` + 拷 dist |
| `install -Pkg debug/release/plugin` | adb install 对应产物（默认自动选真机） |
| `devices` / `connect <ip:port>` / `disconnect` | adb 设备管理 |
| `log [-Grep 关键字]` | logcat -s flutter（-Grep DSDEBUG 等） |
| `shot [-Out 名.png]` | 截图拉到 `build\`（已处理 PowerShell 重定向损坏 / MSYS 路径转换坑） |
| `ds <action> [-Arg xxx]` | **DebugAutomation 通道**：tab / site / play / fs / repeat / seekend / ep / line / quality / speed / danmu / pip / fav / live / channel / source / tap / list / dump / back / reload / nav / exit |

设备选择：`-Device <serial>` 指定；缺省自动选第一台真机（排除本机模拟器）。

```powershell
# 常用组合示例
.\tools\dev.ps1 analyze
.\tools\dev.ps1 build-debug; .\tools\dev.ps1 install -Pkg debug
.\tools\dev.ps1 ds site -Arg 红果
.\tools\dev.ps1 ds play; .\tools\dev.ps1 ds tap -Arg player.next
.\tools\dev.ps1 ds dump; .\tools\dev.ps1 log -Grep DSDEBUG
.\tools\dev.ps1 build-release; .\tools\dev.ps1 build-plugin
```

## stats.ps1 — 代码量统计

正式代码（lib/、Android kotlin、插件 stub、Windows 壳）与测试代码（test/）分开计量，
输出 文件数 / 总行 / 代码 / 注释 / 空行：

```powershell
.\tools\stats.ps1              # 汇总表
.\tools\stats.ps1 -Detail      # 每文件明细
.\tools\stats.ps1 -Top 15      # 最大的 15 个 Dart 文件
```

最近一次统计（2026-09-04）：正式 Dart 190 文件 / 25,501 行代码；
测试 943 行代码；Android Kotlin 204 行；合计 212 文件 / 27,035 行代码。

## keep-awake.ps1 — 真机防锁屏保活

**主力手段 `svc power stayon true`**（充电时不熄屏，System 的
`STAY_ON_WHILE_PLUGGED_IN`），每轮再补发一次 WAKEUP 键作兜底（已熄屏时点屏）。

> ⚠️ 2026-11-04 实测（Android 14 / 小米）：`input keyevent 224` 在屏幕已亮时
> 是空操作，**不重置无操作计时器**——`dumpsys power` 的 lastUserActivityTime
> 连发两次完全不变，屏幕照常按 `screen_off_timeout` 熄灭。只靠它防锁屏无效；
> 且 stayon 只在**充电供电**时生效，未充电脚本会黄色警告。

设备选择与 dev.ps1 同优先级（数据线 > 无线真机 > 仅剩模拟器则拒绝）；
ip:port 形态掉线自动重连，mdns/TLS 形态掉线需到手机「无线调试」页看新端口。
Ctrl+C 停止；停 stayon：`adb shell svc power stayon false`（该设置持久化）：

```powershell
.\tools\keep-awake.ps1                          # 自动选真机，5 分钟一轮
.\tools\keep-awake.ps1 -Device 192.0.2.20:37649
.\tools\keep-awake.ps1 -IntervalMinutes 3
```

## gen_launcher_icons.py — 桌面图标全套生成

从图标原图（`assets/icons/logo2.png`，1024 高清、需与 `assets/images/app_icon.png` 同画面）
一键生成 Android 桌面图标与 Windows EXE 图标全套：5 档密度 `ic_launcher.png`（bg 色底+图标铺满）、
5 档 `ic_launcher_foreground.png`（图标占画布 66% 居中，照抄 adaptive 布局）、`colors.xml` 的
`ic_launcher_bg`（自动取图标主色压暗 80%）、`windows/runner/resources/app_icon.ico`（RGBA 六帧）。
改动图标后重跑一次即可；Android 需重装包、Windows 需重新构建后 ico 才生效。
预览（圆形遮罩 adaptive + 传统方形）输出到 `tmp/launcher_preview.png`。

```powershell
python tools/gen_launcher_icons.py    # 依赖 PIL + numpy
```
