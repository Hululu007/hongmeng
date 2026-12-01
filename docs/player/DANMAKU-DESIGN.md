# 弹幕系统设计（DANMAKU-DESIGN）

> 状态：已实施 ｜ 最后更新：2026-09-22 ｜ 关联代码：lib/services/t4/danmaku_service.dart

> **两条弹幕通路**：本文（DANMAKU-DESIGN）是**源自带 `danmaku` 字段**的解析渲染链路；
> 源未给弹幕时按片名走**外部接口匹配**那条路见
> [DANMAKU-API-INTEGRATION.md](DANMAKU-API-INTEGRATION.md)（含 2026-09-21 差距核对：
> 超时 6s→20s、标题清洗、`/danmaku` 端点等未补齐项）。
> 目标：T4 play 响应的 `danmaku` 字段（弹幕文件 URL）→ 解析 → 播放器内渲染 + 设置。
> 只读弹幕（T4 无上行通道，不做发送）。`canvas_danmaku` 依赖已在 pubspec（fork git 版），
> pl_player 的 `danmuWidget` 挂载点已预留。

## 一、数据

- 来源：`ac=play` 响应 `danmaku` 字段（`T4PlayResult.danmakuUrl` 已接住）。
- 格式二选一（按内容嗅探，不猜扩展名）：
  - **XML**（B 站/Niconico 式）：解析 `<d p="time,mode,size,color,timestamp,pool,uid,dmid">文本</d>`；
    mode 1-3 滚动、4-5 底/顶、6-7 逆向/高级（6+ 当滚动处理）、8 代码、9 BAS（丢弃）。
  - **JSON**：数组 `[{text|content|t?, time|t?, ...}]` 或 drpyS 常见 `{data:[...]}` 包裹；
    字段名宽松匹配（`time/t/progress` 秒或 ms——>10000 视为 ms）。
- 下载：复用 T4Request dio（带 UA、不带 Referer）；>10MB 截断并 toast「弹幕过大已截断」。

## 二、解析与模型（`lib/services/t4/danmaku_service.dart`）

```dart
class DanmakuItem { double time; String text; int mode; int color; double fontSizeScale; }
class DanmakuService {
  static Future<List<DanmakuItem>> load(String url); // 下载+嗅探格式+解析，按 time 升序
}
```

单测：两种格式样例字符串各一段 → 断言解析条数/time 排序/mode 归一（`test/danmaku_test.dart`）。

## 三、渲染（挂进两内核视图）

- 控制器：`T4DanmakuController extends GetxController`（detail 页持有）：
  `load(url)`、`addItem`（本端时间轴推进）、`clear()`；
  订阅 `PlayerKernel.positionListeners` 同步进度（seek 时 `DanmakuController.seek`）。
- 挂载：`pl_video_player.dart` / `exo_video_view.dart` 的视频 Stack 顶层（字幕层之下）
  插 `DanmakuView(controller: ..., option: ...)`，条件 `Pref.enableShowDanmaku && items 非空`。
- 映射：`Pref.danmakuOpacity/fontScale/lineHeight/showArea/duration/strokeWidth` → canvas_danmaku Option；
  弹幕字号跟 UI 缩放（scale binding 已全局生效，无需特判）。
- 暂停时弹幕冻结（`DanmakuController.pause/resume` 跟 playStatus 监听）。

## 四、设置

- 设置页已有弹幕 Pref 键；补 UI 分组「弹幕」：总开关 + 不透明度 + 字号 + 显示区域 + 速度 +
  描边（滑条复用现有封装）。
- 播放器控制条「更多」菜单：弹幕开关快捷项（写 `enableShowDanmaku` 即时生效）。

## 五、边界

| 场景 | 行为 |
|---|---|
| danmaku 为空/base64 内容 | base64 先 decode 再嗅探格式；都失败静默（无弹幕不报错） |
| 切集/换源 | `clear()` + 重新 load（切集在 playEpisode 里触发） |
| seek | DanmakuController.seek（防重复刷屏：seek 后丢 3s 内重复 time） |
| 超大文件 | 截断（一、） |
| 音乐/音频内容（2026-09-22） | **不装载弹幕**：直链分派的弹幕装载在音乐分流判定之后（接管即 return）；P1 兜底接管（起播 2s 后 isAudioTrack 判真）清已注入弹幕并中止在途匹配（回包校验加 `audioTakeover`）。小说/漫画在阅读分派处提前 return，天然不触发 |
| 自动匹配时长门槛（2026-09-22） | 接口自动匹配先等内核报出视频时长（最长 15s，超时按不通过），低于设置「自动匹配最小时长」（`danmakuMinDurationMin`，默认 10 分钟，0=不限）不发起请求，防短剧/短内容无谓匹配；**源显式 `danmaku` 字段与手动匹配记忆不受门槛约束**（明确意图权威高于启发式）。纯函数 `DanmakuMatchService.passDurationGate` 有单测 |

## 六、验收

1. 找 1 个带 `danmaku` 字段的源实测滚动弹幕显示、暂停冻结、seek 不错位、设置即时生效。
2. 单测覆盖 XML/JSON 双格式解析。
3. 两内核（Exo/MPV）视图均挂载；`flutter analyze` 0 error。
