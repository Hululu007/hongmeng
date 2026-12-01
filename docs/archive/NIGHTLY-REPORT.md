# 敏捷地基工程 · 夜间批次实施报告（2026-10-02 凌晨，无人值守）

任务书：`docs/infra/AGILE-FOUNDATION-PLAN.md`。本次实施 B0→B4 五个批次（B5 按「时间余量不足做到哪算哪」条款跳过），全部过静态门禁 + tv34 运行时验证。

## 一、批次状态总览

| 批次 | 状态 | 提交 | 核心产出 |
|---|---|---|---|
| B0 测试提速 | ✅ 完成 | `40d0978` | live 标签排除（默认全量 40s，原分钟级尾延迟）+ `dev.ps1 verify` 受影响选择器 + 口径更新 |
| B1 冗余清理 | ✅ 完成 | `fa33df9`（净减 1725 行） | 内核 support 重复层 18 文件删除 + utils 去重 + 裸 key 收口 28 常量 |
| B2 弹层收敛 | ✅ 完成 | `12bbea0` | 29 处裸 showModalBottomSheet 迁 showAppSheetBox + G1-G4 闸门挂 pre-commit |
| B3 测试基建 | ✅ 完成 | `491a35f` | helpers 扩容（resetBoxes/spawnMockServer）+ 14 文件迁移 + parser_manage 拆 4 文件 |
| B4 结构收敛 | ✅ 完成 | `9794974` | bootHeal 退避归一 + AppHttpClient/BrowserUa 收敛 + debug_automation 116 case 注册表化 |
| （附）闸门修正 | ✅ | 后续提交 | code_check G2-2 豁免 browser_ua.dart 自身 |
| B5 大文件拆分 | ⏭️ 跳过 | — | 见「跳过与原因」 |

每批收尾门禁全过：`flutter analyze --no-pub` 0 issue + 快速全量（排除 live）1060 用例全绿。

## 二、tv34 运行时验证结果

模拟器 tv34（emulator-5554，isTv 恒 false 已遵守——未下任何 TV 焦点行为结论）。

### M1 强验证：action list 前后对比
- 改造前基线：`build/m1_action_list_before.txt`（72 个 UiActions id）
- 改造后采集：`build/m1_action_list_after.txt`
- **结论：id 集合 diff 为空**（唯一中间差异 `vod_cats.cat.0` 为点播分类动态 id，依赖页面加载时机；切 tab 1 等数据加载后复采，集合完全一致）。116 action 注册表化行为等价确认。

### 三核心通道
- `action dump`：✅ 正常输出 route/tab/kernel/site/gateway/music 等全量状态行
- `action tab 1` / `tab 0`：✅ 响应正常（分类 chips 动态 id 注册验证）
- `action theme dark`：✅ 深色切换生效（截图 `build/tv34_dark.png`）

### B2 弹层抽查（截图 `build/tv34_sheet.png`）
- `tap home.site` 触发换源面板（site_picker_sheet，B2 迁移面）：拖柄 + Ds.r4 圆角 + 深色形态正常，「选择首页源 · 共 3 个源」+ 搜索框 + chips + 当前使用高亮，无渲染异常。

### 未验项（转真机/联调待验）
- 依赖源数据的（site 切换实际拉流/play 播放链路）：tv34 只有本地 py 测试源（无内容）、本机 drpyS :5757 未运行——按任务约束转待验。

## 三、真机待验清单（醒来后按单验收）

1. **R1 MPV 进度条**：MPV 内核播放中拖拽进度条 / hit-test（MPV 内核视图已切 common 版 progress_bar——带 hit-test 修复 + headSkip/tailSkip setter，拖不动即回退信号）。
2. **R3 断源自愈**：`action site` 切到无效源 → 观察首页/点播 3/6/12s 退避重试与成功恢复（bootHeal 收敛后行为等价复核）。
3. **M1 automation 全通道**：抽 5-10 个日常用的 action（play/ep/line/quality/svc/tap）真机过一轮（注册表化后回执文本应逐字不变）。
4. **B2 弹层真机目检**：选集面板（episode_panel）/ reader 设置 / 音乐队列三处圆角与拖柄形态；reader/music 系 8 处弹层**从无拖柄变有拖柄**（基座统一，预期变化非 bug）；agent_tab 模型选择器从 M3 默认圆角变 12+拖柄。
5. **B1 显示细节变化点**（收敛统一产生，属预期）：岛胶囊时间 05:03→5:03；音乐播放器负进度取整从四舍五入变截断；profile 图片缓存 KB 显示带一位小数。
6. **tv34 未验的源数据项**（需 drpyS 在跑）：site/play/actiontest/srcaction 链路。

## 四、跳过项与原因（保守纪律）

| 项 | 原因 |
|---|---|
| B5 全部（plugins_page/site_manage/appearance/main 拆分） | 四文件均为「State 实例方法依赖显式化」的**改写而非纯移动**（每张卡引用 3-8 个 state 成员），任务书自估每文件半天且需逐步冷启动验证——夜间无人值守 + 无真机，风险超限。任务书明示「时间余量不足按此顺序做到哪算哪」。 |
| R3-2 vod `_siteSeq` 复用基座 `_reloadSeq` | 自增点不同：`_initFromSite` 尾部调 `reload()` 会使基座 seq 二次自增，直接替换令「await reload() 后的 seq 校验」恒真 → 行为变化。需白盒重设计，非机械等价。 |
| R3-3 SiteSearchState extends PagedController | 非 GetxController、loadMore(keyword) 参数化翻页与基座 fetchPage 签名不匹配、status 枚举被 UI 直接消费——改造非等价替换。 |
| R4 三个私有 Dio（image_cache/music_download/market） | 注释载明的有意特化（bytes+并发对齐 / 10min 超时+绕 decoder / plain+10s），合并即回归。G2 闸门已挡新增绕行。 |
| R5 drpy3_host._decodeLarge → JsonUtils.parseLarge | 语义不等价：parseLarge 失败吞成 null（容错），drpy3 错误通道要求坏 JSON 照抛 FormatError——换即吞错。 |
| T3 storage_quarantine_test 迁移 | 专测损坏 box 隔离自愈，用例体内反复 GStorage.init 真删真建目录——迁移即破坏测试对象。 |
| T3 存量 7 处手写 mock server 迁 spawnMockServer | 已工作良好，重写有回归风险；spawnMockServer 已就位供新增测试用。 |
| M1 域拆分（tab/site/music/… 独立 handler 文件） | 单文件注册表化已获「新增 action = map 加一行」的结构收益（116 case 收敛）；域拆文件是锦上添花，留日间。 |
| M1 `Get.put(SearchController(), permanent: true)` 挪回页面侧 | 涉及搜索 tab 生命周期语义，夜间不动。 |
| T4 GStorage 按需开 box | 任务书「不做」清单项，未启动。 |

## 五、遇到的问题与处置

1. **dart_test.yaml tags 段不支持 `concurrency`**（任务书示例笔误）——PS5.1 解析报错即改：串行改在 dev.ps1 `-Live` 分支 `--concurrency=1` 实现，tags 段只留 timeout。
2. **ps1 必须 BOM**：code_check.ps1 由 Write 工具产出无 BOM，PS5.1 把中文字符串按 GBK 读炸解析——PowerShell 重写为 UTF-8 BOM（既有实锤重演，内容零变化）。
3. **M1 转换的 switch 无 default**：任务书说「未知 action 报错（现有行为保持）」与实际不符（原 switch 静默）——按行为等价原则保持静默，仅补 logcat `[DSDEBUG] 未知 action` 提示（不动 `_lastResult` 回执语义）。
4. **automation_catalog_test 对账正则**：源码文本对账测试抓 `case '...'`，注册表化后失配红灯——正则改抓 map key 行（四空格缩进 `'name':`），对账语义保持。
5. **debug_automation 双标签 case**（music_ball_toggle/music_widget_form 共享 body）：map 单 key 限制 → `_buildActions()` 工厂方法 + 别名补写。
6. **git add -A 三次误带 test/cntv_local_repro.js**（上会话调试遗留的未跟踪杂项）：三次 amend 移除；文件本身未删（非本任务产物不动用户文件），仍在工作区未跟踪。
7. **shell 输出中文乱码**（Git Bash 管道 GBK 显示问题）：经 `git show` 核实提交对象实际为正确 UTF-8，纯终端回显假象，未处理。
8. **AppHttpClient.idleTimeout 赋 null 报错**：HttpClient 的 setter 类型非空——改条件赋值。
9. **静态门禁期间 debug_automation 残留一处 `_bootRetry = 0` 漏改**（reload 尾部补拉链）：编译错误定位后补改 resetBootHeal()。

## 六、遗留观察项

- debug_automation 注册表 map 内容缩进为 4 空格（方法内标准 6）——不影响编译与 analyze，下次触达该文件时顺手 `dart format`。
- B2 的 reader/music 系 8 处弹层统一拖柄后的视觉接受度，待用户真机目检反馈（不接受可给 showAppSheetBox 加 `showDragHandle` 参数分档）。
- verify 命中集包含 live 两文件但执行时被 exclude——行为正确且保守，无需改。

## 七、复验命令速查

```bash
powershell -File tools/dev.ps1 test          # 快速全量（排除 live，~40s/1060 用例）
powershell -File tools/dev.ps1 test -Live    # live 两文件（需 drpyS :5757）
powershell -File tools/dev.ps1 verify        # 改动面验证（自动选受影响测试）
powershell -File tools/code_check.ps1 -Mode enforce   # G1-G4 闸门
git log --oneline -8                          # 本夜提交链
```
