# 童锁（启动验证）设计文档

> 状态：背景资料 ｜ 最后更新：2026-12-01
> 注（2026-12-01 鸿蒙批）：该机制（DS 开屏验证）已按用户令整段删除、归档备查，代码侧见鸿蒙 REPORT_SPLASH；本文件仅作历史记录，勿按此恢复。
> 注：2026-09-20 模拟器全链验收通过（拦截/拼图/通过进软件/拼错退出/关闭二次验证）；
> TV/盒子真机动线已三轮修复实锤（`2d4ea3f` 横屏重排 / `b9fcfb2` 遥控可用性根修 / `3be8d2b` 焦点六问题含童锁，盒子实锤见 `9f53e48`）。
> 原型图见同目录 `child-lock-prototype.html`（可交互演示，答「怎么操作」）与 `child-lock-prototype-flutter.html`（M3 组件还原稿，答「渲染成什么样」，几何值可直接照抄进 Dart）。
> 关联：`docs/ROADMAP.md`（已登记文档索引行，2026-09-11）。

## §1 需求

设置里提供「童锁」开关。开启后，**每次冷启动**都卡在启动页，直到通过验证才能进入主界面：

1. 启动页出现一个**七段 LED 数码管**，同时给出一个 0–9 的随机目标数字；
2. 用户**用手逐段点亮** LED，拼出目标数字，再点「确认」；
3. 拼对 → 进入软件；拼错 → **应用直接退出**（不给重试，防瞎蒙）。

设计意图：数字是明摆着的，但「点亮哪几段」这个认知只有家长有——小孩看得懂数字却拼不出段形，且拼错即退出、没有穷举机会。这是比 PIN 码更天然的低龄童锁：不识字/不识数的孩子完全无法通过，家长 2 秒解锁。

## §2 现状结合（落点分析）

| 现状 | 位置 | 与本特性的关系 |
|---|---|---|
| 启动入口 `initialRoute: '/'`（ShellPage） | `lib/main.dart` `MyApp.build` | 拦截点：童锁开启时把 initialRoute 换成童锁页 |
| 设置页 5 Tab | `lib/pages/settings/settings_page.dart` | 开关落「数据」tab，顶部新增「安全」卡片 |
| 持久化 `GStorage` + `Pref` + `SettingBoxKey` | `lib/utils/storage*.dart` | 新增 `childLockEnabled` 键，模式照抄 `pluginMpvEnabled` |
| 桌面全局 ESC → `_onBack` | `lib/main.dart` `_onKeyEvent` / `BackDetector` | 童锁页需吞掉返回（PopScope + 页内自拦），按返回=不进软件 |
| DebugAutomation / `DS_SELFTEST=detail` 自测 | `lib/main.dart` | 自测路径必须绕过童锁，否则发布自测全挂 |
| 生命周期兜底 `SiteBackup.save`（onHide/onPause） | `lib/main.dart` | 无冲突：童锁页停留期间退出同样触发快照，无害 |

## §3 交互流程与状态机

```
冷启动 main()
  │  GStorage/Pref 就绪（童锁键读取无额外时序问题）
  ▼
Pref.childLockEnabled ?
  ├─ false ─────────────► initialRoute '/'（现状不变）
  └─ true ──► initialRoute '/child-lock'（Get.offNamed 语义，不可回退）
                    │
                    ▼
            ChildLockPage 装配
              · Random().nextInt(10) 生成目标数字（每次启动独立）
              · 7 段全灭初始态
                    │
              用户点段（可反复切换亮/灭）
                    │
              点「确认」
              ├─ 点亮集合 == 目标段集 ──► Get.offNamed('/')，进入软件
              └─ 不等 ──► 全屏红闪 400ms ──► 退出应用
                        （Android: SystemNavigator.pop()；桌面: exit(0)）
```

要点：

- **错误即退出，无第二次机会**。给重试等于给小孩穷举空间（10 位数字、7 段开关，配合瞎点命中率不可忽视）。
- **退出而非回到桌面挂后台**：Android 用 `SystemNavigator.pop()`（结束任务），Windows 用 `exit(0)`。卡在验证页挂后台=形同虚设。
- **无超时、无倒计时**：卡在启动页本身就是状态，家长什么时候来什么时候解。

## §4 七段 LED 段位定义

标准七段命名与数字↔段映射（本表同时是测试断言依据）：

```
      ┌── a ──┐
      f       b
      ├── g ──┤
      e       c
      └── d ──┘
```

| 数字 | 点亮段 | 数字 | 点亮段 |
|:---:|---|:---:|---|
| 0 | a b c d e f | 5 | a f g c d |
| 1 | b c | 6 | a f g e c d |
| 2 | a b g e d | 7 | a b c |
| 3 | a b g c d | 8 | a b c d e f g |
| 4 | f g b c | 9 | a b c d f g |

实现为常量表 `const kDigitSegments = <int, Set<String>>{...}`，校验用集合全等（`SetEquality`，`collection` 包已在依赖中）。

## §5 存储与设置项

`SettingBoxKey` 新增（照抄 `pluginMpvEnabled` 模式）：

```dart
/// 童锁：开启后每次冷启动需通过七段 LED 拼数验证（docs/ui/CHILD-LOCK-DESIGN.md）
static const String childLockEnabled = 'childLockEnabled';
```

`Pref` 新增 `static bool get childLockEnabled => _setting.get(SettingBoxKey.childLockEnabled, defaultValue: true);`（写入走 `GStorage.setting.put`，与动态取色失败回写同款）。

**默认开启（用户拍板）**：新装/清数据后首次启动即遇锁，第一次解开即可进软件，之后可在设置里自行关闭（关锁同样需先过验证）。默认开是产品立场：这功能就是给「没想到要设防」的家庭兜底的，不指望用户主动发现并打开。

设置 UI：`DataTab` 顶部新增「安全」卡片（`_imageCard` 之前）：

| 条目 | 行为 |
|---|---|
| 童锁开关（Switch，默认开） | **关闭**：**先弹同款七段验证弹窗**，通过才允许关闭——防止孩子进软件后自己把锁关了 |
| | **开启**：直接生效，提示「下次启动生效验证」（本次会话已进软件，不回溯拦截） |

> 关闭锁也要验证，这是本设计的关键闭环：验证组件必须做成**可复用**（页内 Widget `SevenSegmentLock`，同时供启动页全屏承载与设置页弹窗承载，见 §6）。

## §6 文件落点

遵循 `lib/pages/<mod>/` 模块约定：

| 文件 | 职责 |
|---|---|
| `lib/pages/child_lock/child_lock_page.dart` | 启动验证全屏页（`Routes.childLock = '/child-lock'`），持有随机数与判定逻辑 |
| `lib/pages/child_lock/widgets/seven_segment_lock.dart` | 纯 UI 受控组件：七段数码管（7 段 `ValueKey('seg_x')` + x 热区外扩 9 单位）+ 辉光；`lit` + `onToggle` 由宿主控 |
| `lib/pages/child_lock/child_lock_controller.dart` | 纯 Dart 逻辑（零 Flutter 依赖便于单测）：`kDigitSegments` 段表、`segmentsOf`/`isSegmentSetCorrect`/`randomDigit` + `ChildLockController`（target/lit/toggle/clear/verify） |
| `lib/pages/child_lock/child_lock_verify_dialog.dart` | 「关闭童锁」验证弹窗（`showChildLockVerifyDialog` 返回 bool；弹窗内失败换题重试**不退出应用**） |
| `lib/pages/settings/tabs/data_tab.dart`（改） | 顶部「安全」卡片 + 童锁 SwitchListTile + 关锁验证弹窗 |
| `lib/utils/storage_key.dart`（改） | `SettingBoxKey.childLockEnabled` |
| `lib/utils/storage_pref.dart`（改） | `Pref.childLockEnabled`（**默认 true**）+ setter |
| `lib/router/app_pages.dart`（改） | `Routes.childLock` + 路由注册 |
| `lib/main.dart`（改） | `initialRoute()` 顶层函数：童锁开 → `/child-lock`；`DS_SELFTEST` 存在则旁路回 `/` |
| `test/child_lock_test.dart`（新增） | 13 例：段表全等 / 判定 / 控制器 / 组件受控交互 |

## §7 防绕过清单

| 绕过路径 | 对策 |
|---|---|
| Android 返回键 / 桌面 ESC（`BackDetector`→`_onBack`） | 童锁页 `PopScope(canPop: false)`；`_onBack` 的 SmartDialog/route 分支本就 pop 不了不 pop 的页， navigator.canPop() 在 initialRoute 下为 false → 天然退不出，等效「返回即结束应用」（Android 返回到系统桌面属正常语义） |
| 最近任务切走再切回 | 仍停在童锁页（不拦截 resume；切走再回重出题反而更狠，**不做**——家长中途接电话是常态） |
| 进软件后自己关锁 | 关锁需验证（§5） |
| 瞎蒙穷举 | 错一次即退出，进程结束，无状态可续 |
| `adb` 直启 / 桌面命令行 | 拦截在 Flutter 层 initialRoute，任何启动方式都过童锁页 |
| 童锁开启时用 DebugAutomation/自测绕过 | 见 §8 |

## §8 边界与已知冲突

- **`DS_SELFTEST=detail`**：`main()` 里现有判断前加 `!Pref.childLockEnabled` 条件不必要——自测走 `Get.toNamed` 进详情页，但前提是已在主界面。**必须**让自测绕过童锁：自测分支里直接 `GStorage.setting.put(SettingBoxKey.childLockEnabled, false)`？不行（污染用户配置）。采用：`initialRoute` 判定改为 `Pref.childLockEnabled && Platform.environment['DS_SELFTEST'] != 'detail'`——release 包不存在该环境变量，线上无绕过面；debug 包绕过仅影响本机自测，可接受。
- **热重载会话（dev.ps1）**：童锁页是 initialRoute，`flutter run` 装完直接落在锁页，`dev.ps1 ds` 遥控（语义化驱动 UI）需要能从锁页导航。**默认开启（§5）后所有新装/清数据的调试启动都会落锁页**，开发期约定：调试会话先在设置里临时关锁，或 `DS_SELFTEST` 方式启动（环境变量旁路）。
- **不拦后台切换**：只拦冷启动（§3、§7）。运行中家长把手机给孩子看动画片属正常使用，不做运行时上锁（那是播放页锁 `showFsLockBtn` 已有能力的职责）。
- **深色主题**：LED 暗态/亮态颜色需同时给深浅两套（亮段建议 `AppColors.resolvePrimary` 或主题 error/primary，暗段为亮段同色低透明度），禁写死纯色——参考 fork 主题踩坑记录（import flutter/material 拿不到 fork 主题的静默回落问题，组件统一走 `material_ui` import）。

## §9 视觉规格

- 页面：全屏，中央垂直布局 = 目标数字大字（displayLarge 自定 64sp，等宽数字，primary 色）→ 七段数码管 →「确认」FilledButton →「清空重拼」TextButton。
- **背景（已定稿：直接复用外观背景体系，零新增存储键）**：全局 `AppBackground.globalWrapper` 本就包住 Navigator（`main.dart` `_builder`），ChildLockPage 作为路由页，只要 **Scaffold 不设底色（透明）**，用户在外观里选中的背景（builtin 渐变 / image 内置壁纸 / custom 自定义图，含 blur/dim/opacity 全套令牌）自动透出——**锁页背景恒等于外观当前背景，用户换背景锁页跟着换，零维护**。`bgType=none`（用户从未设置背景，即「第一次用软件」的状态）时锁页自绘兜底：**内置第一张壁纸 `assets/bg/01.webp`**（宣纸白玉兰鸟，720×1562 WebP）+ `layerOf` 同款上下渐变蒙层（0.14+bgDim×0.62，夜场 ×1.25 垫暗）保可读性；用户此后在外观选了任何背景，锁页立即跟随，兜底图不再出现。背景层铺满含状态栏区（沉浸式，对齐 globalWrapper 现行为），不进 SafeArea。原 `childLockBgType` 独立键方案废弃，勿实施。
- **LED 初始全灭（用户拍板）**：进入锁页时 7 段一律不预亮，用户对照目标数字自行点亮——预亮正确答案等于泄题。
- LED 段形：圆角长条（段厚 ~22 逻辑像素，斜切 45° 端头，见原型），段间距 2–3dp；亮态带 `BoxShadow`/glow 辉光，暗态为 primary 同色 8–9% 透明度底。
- 触控热区：每段实际命中区域外扩至 ≥ 44dp 等效（最小可点标准），段与段相邻处以中缝为界。
- 确认按钮：未点任何段时可置灰但不拦截点击（点了空集直接判错退出也是合法交互——原型按「可点、判错」实现，与 §3 一致）。
- 错误反馈：全屏 danger（日 #EF4444 / 夜 #F87171）闪烁 2×180ms（`AnimatedOpacity`）后退出，不弹文案对话框（孩子不需要看懂错误提示，闪红即直觉反馈）。
- 组件还原稿（`docs/ui/child-lock-prototype-flutter.html`）已核对的规格来源：`theme_utils.dart`（FilledButton shadowColor transparent / Switch thumb=done / ListTile leading / Dialog title 18sp）、`app_colors.dart`（日/夜令牌全套，夜场 primary 提亮 #E23E2B→#E06A5C）。

## §10 测试点（对应 `flutter test` 离线用例）

1. `kDigitSegments` 映射表与 §4 逐项全等断言（10 个数字）。
2. 控制器 verify：点亮集合==目标 → true；差一段/多一段/空集 → false。
3. Random 边界：mock 固定种子，锁定目标数字后拼装通过。
4. Pref 读写往返：`childLockEnabled` **默认 true**（用户拍板）、put/get 一致。
5. Widget 测试：`SevenSegmentLock` 点段切换亮灭、确认回调触发。

真机验证走 `dev.ps1 run`（见 §8 调试期约定）。

## §11 实施步骤清单（ROADMAP 已登记）

| # | 任务 | 依赖 | 状态 |
|---|---|---|---|
| 1 | 存储键 + Pref + 常量段位表 | 无 | ✅ |
| 2 | `SevenSegmentLock` 组件 + 控制器 | 1 | ✅ |
| 3 | `ChildLockPage` + 路由 + `main.dart` initialRoute 切换（含 DS_SELFTEST 旁路） | 2 | ✅ |
| 4 | 设置页安全卡片 + 开/关锁交互（关锁弹窗复用组件） | 2 | ✅ |
| 5 | 单测 §10 全项 + `flutter analyze` 0 error | 1–4 | ✅（13 例） |

### 实施偏差记录（2026-09-11）

- 组件做成**受控**（`lit` + `onToggle`），不是设计稿里的「内置确认按钮 + `ValueChanged<bool>`」：设置页弹窗需要自己的动作按钮（确认关闭/取消），受控形态两处复用零分叉。
- 控制器是**纯 Dart 类**（非 GetX）：锁页是单次路由、无跨页状态，引 GetX 只会多一层生命周期负担；纯类还让 §10 的逻辑用例不需要框架初始化。
- 弹窗内验证失败**不退出应用**（换一道题重试）：设计稿只定义了冷启动的「错即退出」，软件内的本人操作走退出属过度惩罚，此处按合理默认处理。
- 段位几何/配色与原型同源（140×240 单位、半厚 9、半长 46、斜切 45°）；亮段色取 `AppColors.primary`，暗段为同色 9% 透明度，深浅双轨自动适配。
