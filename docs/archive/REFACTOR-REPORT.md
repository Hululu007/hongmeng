# DsPlayer 无人值守安全重构报告（refactor/auto-pass 分支）

> 状态：已实施 ｜ 最后更新：2026-10-12 ｜ 关联版本：v0.9.8 后开发态 ｜ 关联代码：refactor/auto-pass 分支 beadc8de..72aab8cd

## 〇、执行摘要

| 指标 | 数值 |
|---|---|
| 完成项 | **5 项**（A 档 3 + B 档 2），5 个独立可 revert 提交 |
| 跳过项（转入待决策） | **14 项**（命中高风险信号，见 §三） |
| 回退项 | **0 项**（2 次中途失败均当场修复：darken、MpvPlayerDataStatus 经 analyze 证实为活代码，恢复后零问题） |
| 净变化 | **17 文件，+8 / −457 = 净减 449 行** |
| 质量门 | analyze 全程 No issues found；pre-commit 门全过 |

**基线与验收对账**（口径 = 不新增失败，非全绿）：

| 时点 | analyze | 全量测试 |
|---|---|---|
| 基线（main @ e2ce785d） | No issues found | **+1435 / ~3 跳 / −4 失败**（全为 live 环境性：action_live×2、py_worker_live×1、t4_integration×1，本地 drpyS 未运行所致） |
| A 档锚点（a43d81db） | No issues found | +1435 / ~3 / −4，失败清单与基线**逐用例一致** |
| B 档锚点 + 收尾（72aab8cd） | No issues found | 见 §五（终验数据） |

已知存量 flaky（与本次无关，基线内已存在）：`custom_tab_scope_test`（verify 期间偶挂、单跑必过，记忆在案）、`source_profile` 两例。

---

## 一、已执行清单（每项可独立 revert）

### A 档（纯删除）

**A1 `beadc8de` — 删除 8 个全仓零引用的整文件（−361 行）**

早期移植基线期全量抠入但从未接线的残留。验证方法：类型名全仓 grep 仅定义处（refs=1）+ import 语句 grep 零命中 + export/part 终查零命中；基线 analyze 零问题保证「无人 import」（有 import 必有使用，否则 unused_import warning 早已爆出）。

| 文件 | 内容 |
|---|---|
| `lib/plugin/mpv_kernel/models/bottom_control_type.dart` | BottomControlType 枚举（18 行，底部控制栏旧形态残留） |
| `lib/plugin/mpv_kernel/utils/danmaku_options.dart` | DanmakuOptions（~60 行，弹幕选项实际走 Pref+设置面板直改） |
| `lib/plugin/mpv_kernel/support/utils/connectivity_utils.dart` | ConnectivityUtils.isWiFi（14 行） |
| `lib/plugin/mpv_kernel/support/utils/extension/context_ext.dart` | ContextExtensions（~70 行 Getx 便捷 getter 移植） |
| `lib/plugin/mpv_kernel/support/utils/extension/file_ext.dart` | tryDel/lengthGte（14 行） |
| `lib/plugin/mpv_kernel/support/utils/extension/iterable_ext.dart` | 3 个 extension（~60 行） |
| `lib/plugin/mpv_kernel/support/utils/extension/size_ext.dart` | SizeExt.isPortrait（6 行） |
| `lib/plugin/mpv_kernel/support/utils/cache_manager.dart` | CacheManager（~80 行，含零调用的 formatSize） |

验证：删除后全量 analyze No issues found（183.6s）。verify 命中集为空符合预期（死代码无依赖）。

**A2 `cd8415c0` — 删除 4 个全仓零引用成员（−76 行）**

| 成员 | 位置 | 行数 |
|---|---|---|
| `defDownloadPath` getter | `lib/utils/path_utils.dart` | 3 |
| `showLogConfirm()` | `lib/pages/log/log_root_context.dart` | 45（SmartDialog 确认框，实际走 log_confirm 通道） |
| `StringExt.subLength` | mpv_kernel `string_ext.dart` | 6（文件保留：NullableStringExt.http2https 被 image_utils 2 处在用） |
| `DurationExtension.label` | `lib/plugin/player_kernel/models/duration.dart` | 21（clamp 有 player_kernel:749 与 mpv_kernel/controller:1466 两处真实使用，保留） |

**A3 `a43d81db` — 删除 `num_ext.IntExt`（−5 行）**

`int?` 的 operator +/− 全仓零使用。同批曾拟删 `MpvPlayerDataStatus`（data_status.dart），analyze 报 mpv_kernel/view.dart:1312 `.loading` 在用——**恢复保留**（extension 成员隐式调用不出现类名，grep 盲区，analyze 才是权威判据）。

### B 档（收敛复用）

**B1 `6d4a1df5` — m3u8 判定口径单点化（2 文件，±4 行）**

`play_resolver._proxyTypeOf` 与 `detail_controller.setM3u8FixAd` 的手写 `.m3u8` 判定（toLowerCase+split('?')+contains/endsWith 三份同款口径）统一改调既有的 `FixAdService.isM3u8Url`。数学等价性：`isM3u8Url ≡ contains('.m3u8')`（endsWith 是 contains 子集），零行为差异。判定规则收敛单处，防 `.m3u8?query` 边界口径再度分叉（对应 CLAUDE.md 相关铁律的防回归价值）。

**B2 `72aab8cd` — 日志戳三胞胎归一（2 文件，+4/−11）**

`binary_plugin_manager._log` 与 `service_manager._log` 的 HH:mm:ss.SSS 手写时间戳（各 5 行）改调既有 `LogRecord.formatTime`（逐字符同款核对后）。`py_worker_client._log` 是**无毫秒版不同款**，归一会改变日志内容——保持不动（记入 §三 第 9 项）。

---

## 二、过程中回退/修复记录（非最终回退，均为当场修复）

| 事项 | 经过 | 结果 |
|---|---|---|
| darken 误删 | A2 中按 grep 证据删 `ColorExtension.darken`，analyze 报 theme_utils.dart 19 处在用（**早前 grep 被 head -5 截断漏检**） | 恢复 darken + Colors import，analyze 零问题后提交 A2 |
| MpvPlayerDataStatus 误删 | A3 中删除后 analyze 报 mpv_kernel/view.dart:1312 `.loading` undefined（extension 成员隐式调用绕过 grep） | 恢复原文件，仅保留 IntExt 删除 |
| verify 偶发失败 | A2 后 verify 报 custom_tab_scope_test 挂；单跑该文件 8/8 全过 | 坐实存量 flaky（记忆在案），非本次引入，未回退 |

**方法论教训（已吸收）**：extension 类名在调用点不出现，成员又是隐式调用——grep 两层都探不到。**extension 死活的唯一权威判据是 analyze（删了试）**；head 截断的 grep 结果不可作为删除依据。

---

## 三、待决策清单（14 项，给用户；每项已按高风险规则自动跳过）

| # | 位置 | 建议方案 | 拿不准的原因（命中信号） | 预期收益 | 建议 |
|---|---|---|---|---|---|
| 1 | `lib/pages/detail/widgets/cast_sheet.dart:580` `_fmtDur` | 删除改调 `DurationUtils.formatClock` | **UI 渲染结果变化**：_fmtDur 分位补零（`05:30`），formatClock 不补零（`5:30`）——投屏面板时间显示会变 | −8 行 | 若接受 `5:30` 形态则直接换；否则给 formatClock 加 padded 变体 |
| 2 | `num_ext.dart` formatBytes 补 GB 档 + 收编 9 处大小格式化散写（backup_center/restore_preview/sub_link_import/market_model/download_sheet/comic_reader/net_speed/global_actions/data_tab） | 扩展现有 formatBytes 后逐点替换 | **跨 9 文件联动（>3）**；且各点格式有差异（有无空格/小数位），统一必改 UI 显示 | −38 行 | 分批做，先统一格式口径再动手；backup 双胞胎 `_fmtBytes` 逐字符同款可最先收 |
| 3 | 8 份 `two()` 局部 helper + 日期格式化散写（source_check/site_trash/backup/data_tab/market_tab/action_views/restore_preview/log_exporter 等 11+ 文件） | 新建 `lib/utils/date_format.dart`（two/ymd/mdHm/clockHm/logTs/fileTs） | **跨 11+ 文件联动（>3）**；新建共享单元需人工确认现有层确实不够 | −21 行 + 消灭 8 份重复 | 收益主要是防漂移，值得做但要人工过一遍各点格式 |
| 4 | `t4_client._uri`/`cms_client`/`drpy3_host` 共 5 处 query 合并 idiom | url_normalize 加 `uriWithQuery(base, extra)` | **动 T4 协议层核心文件（与铁律边界模糊）**——CLAUDE.md 明文「必须合并自带 query，replace 会丢参」，现存 5 处全部正确，重构无行为收益 | −8 行（防回归为主） | 低优先；若做只动 helper 新增+调用点替换，不碰 _uri 注释语义 |
| 5 | `exo_kernel._formatHintOf`（877-887）手写后缀链与 `media_container.containerExtOf` 职责重叠 | 共享后缀表 | **exo 内核文件（内核切换链敏感区）**；且 `_formatHintOf` 是 CLAUDE.md 在案的实锤修复形状（直播 php 中转黑圈） | −4 行 | 建议不动（禁区边缘） |
| 6 | `lib/pages/source_check/source_check_page.dart:130` 全库唯一基座外 `showModalBottomSheet`（G1 闸门违规） | 改走 `showAppSheet` 基座 | **弹层结构改动**；且涉及 TV 焦点行为（补 DsFocusScope）非纯重构 | −20 行 + 消除闸门违规 + 圆角/焦点对齐全库 | **建议人工修**——这是真问题（违规+隐患），但属于行为修复不是纯重构 |
| 7 | CircularProgressIndicator 散写 ~51 处（16-30 文件） | 新建 DsSpinner（size/strokeWidth 参数）收敛 | **跨大量文件（>3）**；新建共享组件需人工拍板 API | −120~165 行 | 收益最大的一项 UI 收敛，建议单开任务做 |
| 8 | ErrorRetry/EmptyState 扩展收编（4+13 处散写） | 给 states.dart 现有组件加 subtitle/action/icon 参数 | **跨文件多（>3）**；改公共组件 API 签名 | −130 行 | 同上，单开任务 |
| 9 | `py_worker_client._log` 日志戳（无毫秒版） | 归一到 formatTime | **改变日志内容**（加毫秒）；日志文本属外部可观察 | −4 行 | 无所谓对错，看你要不要统一毫秒 |
| 10 | danmaku_pool_sheet/sleep_timer/kernel_control_layer 的分补零 mm:ss | formatClock 加 padded 变体收编 | **跨 4 文件（>3）**+ 分补零显示差异 | −8 行 | 与 #1 合并决策 |
| 11 | 平台 OR 组合 6 处（drpy3_service/market_manager/service_manager/main/asset_utils） | PlatformUtils 加语义档（isMobile 档已有） | **跨 5 文件（>3）**；asset_utils 的 `isWindows\|\|isLinux` 是刻意子集不能动 | −6 行 | 收益太小，不值得 |
| 12 | 确认对话框 11 处散写（downloads/parse_manage/file_tree/plugins_page/binary_sheets/music×2 等） | 扩展 confirmAction（+title/双文案/危险色/三钮）+ confirmSmart | **跨 11 文件（>3）**+ 改公共 API；SmartDialog 版需独立（悬浮层环境限制在案） | −135~150 行 + 顺带补齐 UiActions 自动化绑定 | 收益大，建议单开任务（顺带补 id 一举两得） |
| 13 | 弹层自写头部条（danmaku_search_sheet:56/sub_search_sheet:309/kernel_switch_sheet:198） | AppSheetScaffold 加 trailing 参数收编 | **弹层结构改动**（CLAUDE.md 有 sheet 结构改动的红屏实锤史） | −35~40 行 | 建议人工做，改完冷启动验证 |
| 14 | `play_resolver.hlsBySuffix` 与 `exo_kernel._formatHintOf` 形状相近 | 共享后缀表 | 同 #5（内核敏感区） | −5 行 | 建议不动 |

---

## 四、回退清单

无最终回退项。两次中途失败（darken、MpvPlayerDataStatus）均为「删除 → analyze 报错 → 当场恢复 → 复验零问题」的修复闭环，未进入 revert 流程，对应成员已确认保留在代码中。

## 五、收尾验证数据

- `flutter analyze --no-pub`：**No issues found**（全程每笔提交 pre-commit 门亦通过）。
- `dev.ps1 test -Full` 终验（B 档锚点 @ 72aab8cd + REFACTOR-REPORT）：**+1436 通过 / ~3 跳过 / −3 失败**——相对基线 +1435/−4 零新增失败，且 py_worker_live 的七猫用例（外部网络依赖）本轮环境波动通过；失败清单全为 live 环境性（action_live×2、t4_integration×1，本地 drpyS 未运行）。
- 真机抽查：**跳过（待人工验收）**——执行期间 adb 无设备在线。本次改动面（8 个死文件删除 + 6 个死成员删除 + 3 处等价改写）均不触 UI 渲染/内核/Hive/路由，真机回归风险极低；如需抽查，建议走 首页→分类→详情→播放→投屏面板（cast_sheet 时间显示）→ binary 插件服务日志（时间戳形态）。

## 六、遗留问题（过程中看到但未动）

1. **source_check_page:130 G1 闸门违规**（见 §三 #6）——全库唯一基座外 showModalBottomSheet，建议人工修复。
2. **存量 flaky 双子星**：custom_tab_scope_test、source_profile 相关两例，长期轮换挂，单跑必过——建议排查时序依赖（与本任务无关，仅登记）。
3. **grep -F 死代码扫描的两类盲区**（供未来同类任务参考）：extension 成员隐式调用不出现类名；head 截断会造假阴性。权威判据永远是 analyze。
4. `danmaku_options.dart` 虽已删，但其引用的 `Pref.danmaku*` 系列字段与 `box_ext.putAllNE` 等依赖仍被其它在用代码消费，无连带清理必要（已核实）。
