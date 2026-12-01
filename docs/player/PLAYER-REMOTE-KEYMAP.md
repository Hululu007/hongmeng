# 播放器遥控键位与交互规范（TV 全屏 / 详情预览）

> 状态：部分实施（全屏键位 v2 与预览净化已实施并 TV 盒子 实测；画质/比例/超分菜单钮面板化、上键长按倍速待跟进） ｜ 最后更新：2026-09-27 ｜ 关联代码：lib/plugin/player_kernel/widgets/kernel_control_layer.dart、lib/pages/common/focus/、lib/utils/tv_keys.dart
> 背景：[TV-FOCUS-NAV-DESIGN.md](../ui/TV-FOCUS-NAV-DESIGN.md)（焦点基建 P0–P4）与 [TV-FOCUS-FIX-DESIGN.md](../ui/TV-FOCUS-FIX-DESIGN.md)（六问题专项）的播放器键位收口；交互基准对照 FongMi/TV（`<FongMi-TV>` leanback 变体，只读参考）与 YouTube TV。
> 本文是**活文档**：键位或行为调整时同步更新 §二 键位表与 §四 坑清单。

---

## 一、设计原则（FongMi 式两段式路由）

1. **两段式键路由**：详情页（内嵌预览）按键语义由**页面焦点**决定；全屏页由**键位层统一拦截**（守卫 = 控制栏可见性）。同一物理键在两段语义不同。
2. **预览窗 = 入口**：详情页小窗（预览播放）不承载任何遥控操作——焦点落在小窗（DsFocusable 描边）时 OK 唯一语义 = **进全屏**。想细操按 OK 进全屏（FongMi/Netflix/YouTube TV 共识）。
3. **隐藏态（沉浸播放）是遥控主战场**：左右=seek、OK=播放暂停、下=呼控制栏；控制栏可见态 = 焦点导航模式。
4. **焦点永不消失**：控制栏隐藏时整层 `ExcludeFocus`；遍历死角自动回退播放/暂停钮。

## 二、键位表（v2，2026-09-27 定稿，TV 盒子 实测）

### 隐藏态（沉浸播放）

| 按键 | 单击 | 长按（按住 500ms+） |
|---|---|---|
| 左 / 右 | 快退 / 快进一步（`fastForBackwardDuration` 档）+ **中央 OSD** | 连续预览（OSD 数字跳变、进度条跟随），松手一次落盘 |
| 上 | 无操作（保持沉浸） | — |
| 下 | **呼出控制栏**，焦点自动落播放/暂停钮 | — |
| OK | 播放 / 暂停 | **临时倍速播放**（速度自动 ×2 或 longPressSpeed，中央 OSD「▶▶ 2.0X」常显），松开恢复 |
| 菜单 | 设置面板（sheets.showSettings） | — |
| 返回 | 退全屏 → 再按退出播放 | — |

### 控制栏可见态

| 按键 | 行为 |
|---|---|
| 左 / 右 | 焦点在控制层内**线性**前进 / 后退（可循环回绕：全屏钮→暂停钮） |
| 上 / 下 | 收起控制栏 / 焦点重新落播放钮（幂等「回首页」） |
| OK | 激活焦点按钮（选集弹面板、倍速弹速度列表、Exo 弹内核切换…） |
| 任意按键 | 重置 8 秒自动隐藏计时（`hideTaskControls`） |

### 详情页预览态

| 按键 | 行为 |
|---|---|
| 焦点在播放器小窗 | OK = 进全屏（`detail.playarea` / `fs` 同通道）；方向键 = 移出小窗走页面遍历 |
| 选集板 | 方向键移动**只高亮**（焦点框 + 徽章），OK 才切集播放；当前播放集棕色底与焦点态视觉分离 |

## 三、架构（`kernel_control_layer.dart`）

- **`_isFsHost`**：构建时 `isFullScreen` 快照（内嵌实例恒 false / 全屏页实例恒 true）。isFullScreen 是 kernel 级共享 Rx，内嵌与全屏两实例都监听得到，**不能用它区分实例身份**。
- **键位层仅全屏生效**：`Focus(_tvFocus, autofocus: _isFsHost, onKeyEvent: _onKey)`；`_onKey` 首行 `if (!_isFsHost) return .ignored`——内嵌实例对一切按键放行（否则 autofocus 抢焦把页面方向键当「上下切集」串台：选集移动即播的根因）。
- **焦点落位**：控制栏弹出（`_onControlsVisibility(true)`）焦点显式落 `_playBtnNode`（播放/暂停钮注入的 focusNode）；隐藏回落 `_tvFocus`（隐藏态键位依赖本层持焦）。`_fsWorker`（进全屏兜底）与 `_ctrlWorker`（显隐联动）双 worker 保障。
- **线性遍历**：可见态左右 = `_tvFocus.traversalDescendants`（过滤 `canRequestFocus && !skipTraversal`）按序前进/后退，端点回绕。不用几何 DirectionalFocusIntent——底栏左右按钮组横跨整屏空白，几何遍历跨不过（三钮循环根因）。
- **ExcludeFocus 边界**：控制栏主体 `excluding: !visible`（隐藏时整层不可聚焦）；右上角锁钮永久 ExcludeFocus（悬浮件接焦点会截胡遍历 + OK 误触锁定 = 遥控死局）。
- **长按 seek**：`TvLongPressStepper` 自计时（400ms 起步、200ms 步进），预览累计驱动 `position Rx`（进度条跟随），松键 `seekTo(落点)` 一次提交。隐藏态短按 = 直接一步 seek。
- **OK 长按倍速**：复用内核 `setLongPressStatus(true/false)`（速度自动 ×2 或 longPressSpeed，含震动反馈），500ms 阈值区分单击。
- **UIActions**：`player.*` 全套语义 id（play_pause/prev/next/episodes/speed/quality/lock/fullscreen/controls_show…）随本层注册，两内核行为一致。

## 四、坑清单（全部真机/源码实锤，改键位前必读）

1. **Slider 四键吃满**：默认 `NavigationMode.traditional` 下 `_traditionalNavShortcutMap` 把上下左右**全部**消费为调值（`directional` 才放行上下）。`TvSlider` 在 `FocusNode.onKeyEvent`（焦点节点第一优先拦截点）拦上下转 `focusInDirection`。测试注意：Slider `onChanged: null` = disabled 不参与焦点；tap 不触发 requestFocus。
2. **DsFocusable 双焦点节点**：包装层与 child 内 InkWell/按钮自带焦点节点同 rect 并存于遍历候选，几何遍历可能命中内层 → 焦点「在」但视觉永不亮。根修 = DsFocusable 的 `Focus(descendantsAreFocusable: false)`（**必须经 widget 参数**，initState 手动赋值会被 Focus widget 覆盖）。
3. **PopupMenuButton static GlobalKey**：内嵌/全屏两控制层实例并存树上时冲突 → `currentState` 恒 null（倍速菜单不弹）。菜单钮 TV 焦点化用 `_tvMenuBtn`（DsFocusable + ExcludeFocus 包 PopupMenuButton + per-instance keys + `showButtonMenu`）。
4. **Obx 零依赖红屏**：Obx builder 内在读取任何 Rx 之前 return（如内嵌实例 `_isFsHost=false` 短路），GetX 判 improper use 每次重建报错。先读 Rx 再短路。
5. **表单弹窗 autofocus**：触摸设备上 TextField autofocus 会自动弹 IME——gate 在 `isTvKeyboardSemantics`（TV 语义下组件 readOnly 不弹）。
6. **showDialog 无焦点陷阱**：AlertDialog 系（关锁验证等）需显式 autofocus 落位；危险按钮（如验证弹窗「取消」）`skipTraversal` 防误触，BACK 仍可关闭。
7. **OK 长按的计时**：自计时（500ms 阈值），不依赖 KeyRepeatEvent（ROM 差异）；KeyRepeatEvent 显式吞掉防连发穿透。adb `input keyevent --longpress` 模拟不了真实按住（间隔不足阈值），只能物理遥控器验证。
8. **`Slider onChanged: null` = disabled**、**`PopupMenuButton` OK 需 menuKey.currentState 非 null**——倍速面板已改 showAppSheet 路线，画质/比例/超分同款改造待跟进（§六）。

## 五、验收清单（回归用）

1. 详情页预览：方向键只移动选集/页面焦点，episode 不变；OK 在选集格 = 切集；焦点到播放器小窗 = 描边 + OK 进全屏；控制栏显示时**无提示卡**
2. 全屏沉浸：左右短按/长按 seek + 中央 OSD；OK 播放/暂停；下呼控制栏（焦点落暂停钮）；上收起
3. 控制栏显示：左右线性遍历全按钮（暂停→上一集→下一集→…→选集→…→全屏）**可循环回绕**；OK 激活（倍速面板/选集面板/内核切换均弹出且面板内可遥控）
4. 暂停：中央 ❚❚ 圆形指示（控制栏隐藏时）
5. 手机竖屏触摸：预览单击出控制栏、按钮点按、无焦点残留（红线 8）

## 六、遗留 / 后续

- **画质 / 比例 / 超分菜单钮面板化**：倍速已改 showAppSheet 速度面板（PopupMenuButton 的 GlobalKey 路径在双控制层实例下不可靠），其余三个仍走原系统菜单，确认倍速体验后统一
- **上键长按倍速**（FongMi：按住以 2x 播放）未实现——OK 长按已占倍速语义，上键已占隐藏语义，若要做需与「上=隐藏」权衡
- 预览小窗聚焦时可考虑右下角「全屏」小浮标提示（Netflix 式），未做——保持画面纯净优先
- seek OSD 数值在 seekTo 完成前读 position 边界瞬间可能短暂 00:00（非阻塞）
