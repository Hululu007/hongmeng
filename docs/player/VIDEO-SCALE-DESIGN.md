# 画面比例设置（三内核统一，FongMi TV 同款）

> 状态：已实施 ｜ 最后更新：2026-10-17 ｜ 关联代码：lib/plugin/player_kernel/widgets/scaled_video_box.dart

## 一、需求与对标

FongMi TV 播放器的「显示比例」（VideoView.setScaleType）：自适应 / 16:9 / 4:3 / 拉伸 / 裁剪等，全局设置、三内核同语义。DsPlayer 原状：自研 MPV 内核已全链具备（`VideoFitType` 枚举 + 基类 `videoFit` Rx + 持久化 + 控制栏菜单），Exo/IJK 仅缺视图消费与 capabilities 开关。

**落点定案**：复用既有 `VideoFitType` 机制（`lib/plugin/player_kernel/models/video_fit_type.dart`），Exo/IJK 补齐消费面——零新枚举、零新持久化、零控制栏改动。

## 二、档位与语义（`VideoFitType`，9 档）

| 档位 | 名称 | 基准盒 | FittedBox | 视觉效果 |
|---|---|---|---|---|
| contain | 自动 | 视频比例 | contain | 现状：等比 letterbox |
| fill | 拉伸 | 视频比例 | fill | 铺满容器，变形 |
| cover | 裁剪 | 视频比例 | cover | 等比放大裁剪铺满 |
| fitWidth / fitHeight | 等宽 / 等高 | 视频比例 | fitWidth / fitHeight | 一边铺满另一边按比例（可溢出裁剪） |
| none | 原始 | 真实分辨率（逻辑像素） | none | 原始尺寸不缩放；IJK 无分辨率通道回退 contain |
| scaleDown | 限制 | 视频比例 | scaleDown | 只缩不放 |
| ratio_4x3 / ratio_16x9 | 4:3 / 16:9 | 固定比例（纹理变形铺满） | contain | 强制比例显示（FongMi 同款变形语义） |

统一实现 = **「基准盒 + FittedBox」**（`buildScaledVideoBox`，MPV 侧 SimpleVideo+FittedBox 同构）：基准盒按档位比例定框，纹理在框内 tight 铺满（Flutter `AspectRatio` 给 child 的正是 tight 约束），外层 FittedBox 按档位 boxFit 缩放进容器。三内核同档同效。

## 三、三内核接线矩阵

| 内核 | 消费点 | capabilities | 竖屏降级特例（2026-10-17 删） | none 档 |
|---|---|---|---|---|
| MPV | mpv_video_view.dart SimpleVideo+FittedBox（既有） | videoFit: true（既有） | — | 可用（rect/dpr） |
| Exo | exo_video_view.dart → `buildScaledVideoBox`（vc.value.size÷dpr） | videoFit: true | — | 可用 |
| IJK | ijk_video_view.dart → `buildScaledVideoBox`（桥无分辨率） | videoFit: true | — | 回退 contain |

**「fill+竖屏→contain 保护」特例统一删除（2026-10-17 根修）**：原特例三内核触发时机不一致——Exo 在尺寸就绪即降级、MPV `_initializePlayer` 时 isVertical 未就绪（不降级）、IJK 判定式写反（`(height ?? 1) <= (width ?? 0)`，与 videoSize 事件校正点 `e.height > e.width` 相反；调用方未传宽高故实际恒 false 不降级）。行为表现为「同一『拉伸』设置 Exo 显示『自动』、MPV/IJK 保持拉伸，切内核即横跳」（用户实锤四步复现）；且该特例会静默推翻用户显式选择（选了拉伸、尺寸事件又弹回自动）。已整体删除：`videoFit` 恒 = 用户选择（持久化 `Pref.cacheVideoFit`），单一事实源收敛基类——MPV 侧影子 `_prefFit` + `toggleVideoFit` override + `_initVideoFit` 随删（与基类逐行等价的冗余分叉，同音量收敛范式）。

## 四、入口与持久化（既有机制，未改）

- 控制栏底栏「画面比例」钮：`kernel_bottom_bar.dart _fitMenu`（全档 PopupMenu，TV `_TvMenuAnchor` 锚点模式；显隐条件沿用 `caps.videoFit && (isFullScreen || isDesktopPip || maxWidth >= 500)`）。按钮形态 = 比例图标（`KernelIcons.aspectRatio`）+ 当前档位名（2026-10-02 用户实锤：纯档位名「自动」不可辨识，被当成没有此功能）；竖屏内嵌紧凑组不放入（空间极限 + 竖屏内嵌调比例会挤压详情布局）。
- DebugAutomation 语义 id：`player.fit` 循环切换（kernel_control_layer.dart）。
- 持久化：`VideoBoxKey.cacheVideoFit`（video box，存 index），基类 `toggleVideoFit` 收口。
- 全局生效（内嵌 + 全屏路由页 + 电视同链路，均经 `buildKernelView` / 各视图视频区）。

## 五、守卫与测试

- `test/video_scale_box_test.dart`（6 用例）：基准盒分派核心——contain=视频比例、ratio 档=固定比例、fill/cover 基准盒不变（语义由 boxFit 表达）、none=原始分辨率、none 缺分辨率回退。FittedBox 缩放行为是 Flutter 保证不复测。
- 真机验收项：Exo/IJK 全屏切 4:3（变形）、拉伸、裁剪；MPV 档位回归（原本只有它有此功能）。~~竖屏剧内嵌防拉伸由 initVideoFit 保护~~ → 该特例已删（§三 段内「特例统一删除」），拉伸档全内核恒生效（含竖屏源）。

## 六、幽灵播放 bug（同批修复记录，2026-10-01）

**症状**：搜剧快进快出（解析/嗅探窗口内退出详情页），退出后声音继续播、画面不可见。

**根因**：播放启动链（`playEpisode` → resolve 最长 20s → `_startPlay` → `setDataSource(autoplay:true)`）无退出代际——`onClose` 的 `player?.pause()` 打在空 player 或打早了，迟到的 `_startPlay` 把播放拉起；页面已卸载只剩声音。复活点三处汇聚：`_startPlay`（direct/jx/降级 rebuild/switchQuality 统一入口）、`_handlePlayStall`（watchdog/init.error 降级，会重建内核）、`_audioFallbackCheck`（起播 2s 后音乐接管）。

**修复**（detail_controller.dart，`_closed` 退出代际）：`onClose` 置 `_closed=true`；上述三入口 + `playEpisode` 内核创建/resolve/嗅探结果归属各长等待后检查中止。与既有 `_playSeq` 代际（防新旧编排互踩）正交。
