# DLNA 投屏设计（手机控 → 盒子播）

> 状态：已实施 ｜ 最后更新：2026-10-07 ｜ 关联代码：lib/services/cast/、lib/pages/detail/widgets/cast_sheet.dart、lib/plugin/player_kernel/widgets/kernel_top_bar.dart

## 1. 背景与目标

- **需求**（2026-10-06 用户提出）：点播播放器控制栏加投屏按钮，点击后搜索局域网内的投屏设备（DLNA 术语，用户记作「dlan」），选择后把当前影片**真实投到**电视/盒子播放——用户手里有当贝 MAX1（TV 盒子，自带「当贝投屏 J1」即 DLNA MediaRenderer 服务），是现成验收设备。参考形态为 EasyBox 截图：设备选择 sheet + 投上后变远程控制面板（进度条/暂停/音量/断开）。
- **参考项目结论**（`<FongMi-TV>` = FongMi TV 本地源码实测）：
  - **mobile 版有完整发送端**：`app/src/mobile/java/com/fongmi/android/tv/dlna/DLNACastManager|DLNACast|DLNACastService`，用 **jupnp 3.0.5** 三件套（core/android/support + Jetty transports）；leanback 版只有接收端（renderer）。技术路径 = Android 绑定服务承载 `AndroidUpnpService` + `RegistryListener` 收设备 + `ControlPoint.execute(SetAVTransportURI → Play → Seek)`。
  - FongMi 投完即 `player.stop()`，**没有远程控制面板**（EasyBox 形态比它完整，我们按 EasyBox 形态做）。
  - FongMi 的 URL 可达处理：`file://` 换成本地 Server 地址、`127.0.0.1` 换手机局域网 IP；headers 塞进 DIDL 的 DC.DESCRIPTION（自定义扩展，渲染器基本不消费——即 FongMi 对「带防盗链 headers 的直链」投屏同样会翻车，我们用网关转发做得更对）。
- **不照搬 jupnp 的理由**：引入 3 个 aar + Jetty 依赖面、需 Android 原生 Service + 跨 channel 桥接设备列表/事件、桌面 Windows 不可用；而我们要的协议面很窄（见 §2），纯 Dart 全覆盖，零新依赖、零原生改动、逻辑全部可单测。符合「无新依赖优先」与桌面最小化条款。

## 2. 原理：DLNA 投屏是什么

DLNA 投屏 = **UPnP AVTransport** 协议族的应用。三方角色：

```
手机 DsPlayer                      盒子（当贝 MAX1）
┌─────────────┐   ①SSDP 发现(UDP)   ┌──────────────┐
│ ControlPoint │ ──────────────────→ │ MediaRenderer │
│   (控制点)    │   ②SOAP 控制(HTTP)  │  (渲染器)      │
│              │ ──────────────────→ │              │
│              │   ③设备自己拉流      │  ←──④视频源─── │ ← CDN/网关
└─────────────┘                     └──────────────┘
```

1. **发现**：手机向 `239.255.255.250:1900` 组播发 M-SEARCH（ST=`urn:schemas-upnp-org:device:MediaRenderer:1`），设备 UDP 单播回响应（含 LOCATION 描述 XML 地址）。响应是单播回源端口，通常无需组播锁即可收到（§8）。
2. **描述**：GET LOCATION 得设备 XML → 取 `friendlyName` + AVTransport service 的 `controlURL`（相对路径按 LOCATION 基地址 join）。
3. **控制**：对 controlURL 发 SOAP（HTTP POST，`SOAPACTION: "...AVTransport:1#<Action>"`）：`SetAVTransportURI(CurrentURI=视频URL)` → `Play` → `Pause`/`Stop`/`Seek(REL_TIME)`；`GetTransportInfo` 拿播放态、`GetPositionInfo` 拿进度/时长（1.5s 轮询驱动手机端面板）。关键认知：**投屏不是把画面传过去，而是把「视频 URL」告诉盒子，盒子自己下载自己解码**。
4. **拉流**：盒子对 CurrentURI 发普通 HTTP 请求（带 Range 做 seek）。因此 **URL 可达性是全案核心**（§5）。

GENA 事件订阅（NOTIFY 推送状态）实现面大（手机还得当 HTTP server 收回调），**不做**，轮询足够——EasyBox 的丝滑度轮询完全支撑。

## 3. 架构与模块

新增 `lib/services/cast/`（纯 Dart，四文件约 600~800 行）：

| 文件 | 职责 |
|---|---|
| `dlna_ssdp.dart` | M-SEARCH 构造/发送（`RawDatagramSocket`；`MAN: "ssdp:discover"`、`MX: 3`、ST=`urn:schemas-upnp-org:device:MediaRenderer:1`，组播 2 轮间隔 1s，**监听窗口 4s** 收渐次到达的单播响应）、响应解析、按 USN 去重、超时收尾。纯函数 + 极薄 IO |
| `upnp_device.dart` | 设备描述 XML 解析（friendlyName/UDN/controlURL 相对路径按 LOCATION 基地址 join）、SOAP envelope 构造（**`InstanceID` 恒 0**；`SOAPACTION` 头带引号）与响应/Fault 解析、`GetPositionInfo`/`GetTransportInfo` 字段提取（**RelTime 解析容错**：设备实现差异大——`H:MM:SS` / `H:MM:SS.nnn` 毫秒尾 / 前导零位数不一 / 个别返回纯秒数，统一容错解析成 ms）、最小 DIDL-Lite 元数据（**双重转义**：DIDL XML 以字符串嵌进 SOAP envelope，`&` 需 `&amp;amp;`）。**全部纯函数** |
| `av_transport.dart` | AVTransport 动作封装（HttpClient POST）：setUri/play/pause/stop/seekMs/getPos/getTransport + RenderingControl 音量（P1） |
| `cast_service.dart` | `GetxService` 常驻单例：扫描态（`RxList<CastDevice>`）、会话态（`Rx<CastSession>`：device/position/duration/transportState）、**仅 active 会话轮询**（idle 零定时器；1.5s 前台 / 退后台降 5s 省电）、断线检测（连续 3 次请求失败 → 会话置 error）。transportState 五枚举：`PLAYING / PAUSED_PLAYBACK / STOPPED / TRANSITIONING / NO_MEDIA_PRESENT` |

**铁律落实**（勿重踩）：常驻单例的 start/scan 类方法**先清旧资源**——旧 socket/Timer/订阅先 cancel 关闭再重建；dispose 路径外的异步订阅用独立可空字段随 onClose 取消（范式 music_core.dart）。

**与既有层的关系**：
- **入口**：播放器**顶栏右上角**新增投屏钮（`kernel_top_bar.dart`，插在 PiP 与三点之间——输出目标类动作相邻；主流定式：YouTube/爱奇艺/腾讯视频/EasyBox 全是顶栏右上，右侧屏幕居中是抖音系悬浮列形态、与我们右侧无悬浮列的结构不符，否）。按钮绘于 top_bar（`_iconBtn`，`Icons.cast`），id `player.cast` 注册进 `kernel_control_layer.dart` 的 `bindScope`（与 `player.pip`/`player.more` 同模式），Obx 订阅 CastService 会话态做高亮。
- **回调链**：`PlayerSheetCallbacks` 加 **可空**字段 `VoidCallback? showCast`（null 不显示投屏钮，与 danmuWidget 门控同模式，电视等未接场景零改动）。透传链四级（CLAUDE.md「逐级手抄漏一级静默失效」坑，加参须逐级核对）：`detail_page.dart` 的 `buildPlayerSheetCallbacks`（唯一构造点，在此实现）→ `KernelViewConfig.sheets` → `KernelControlLayer.sheets` → `KernelTopBar.sheets`；全屏路由页复用同 config，加字段即全屏/内嵌两态同生效。
- **URL 解析**：复用 DetailController 已有结果（`_lastPlayUrl`/`_lastPlayHeaders`，补两个公开 getter），**不碰** play_resolver——投屏只消费解析产物，与内核选择无关。
- **转发面**：复用 LocalGateway `/mediaProxy`（§5）。

## 4. UI 设计（两态 Sheet，对齐 EasyBox 形态）

入口：点播播放中 → 顶栏右上角「投屏」钮 → `showAppSheet`（`app_sheet.dart` 基座，长内容走 `sheetScrollBody()` 横屏防溢出）。原型：`docs/ui/prototype/26-cast.html`。

- **设备列表态**：标题「投屏到设备」+ 刷新钮；扫描中转圈；设备项 = `Icons.tv` + friendlyName + IP；空态给引导文案（「手机与电视/盒子需连同一 Wi-Fi」+ 当贝盒子需先开启「当贝投屏」服务——MAX1 上是系统服务一般常开）。**会话 active 时点投屏钮直达控制面板态**（不重新扫描；要换设备走面板断开后重扫）。SSDP 响应是渐次到达的，扫描中列表逐台出现属预期形态（原型 B 屏即此态）。
- **控制面板态**（选中设备后原地切换）：设备名 + 断开（电源钮）→ 发 Stop 并关会话；进度条（可拖，拖动释放发 `Seek(REL_TIME)`，1.5s 轮询回填，拖动中暂停回填防抖）；当前/总时长；播放/暂停大钮；音量 −/+（P1，RenderingControl）。
- **投屏中状态指路**：顶栏投屏钮高亮（主题色）；详情页行为不变（可继续浏览/切集）。不做悬浮迷你条（P2 观察项，悬浮件几何铁律成本高，先砍）。
- **UiActions id**：`cast.refresh` / `cast.device.<n>` / `cast.toggle` / `cast.seek` / `cast.disconnect`（+ P1 `cast.volume.up|down`）。sheet 内祖先查找一律用 builder 自己的 context（player_settings_sheet 红屏铁律）；函数体并发守卫（showQueueSheet 范式）。
- **TV/盒子形态**：MAX1 上它自己就是被投目标，TV 侧入口无意义——投屏按钮**仅 Android 触屏形态显示**：`PlatformUtils.isMobile && !PlatformUtils.isTv`。**勿照抄 PiP 的 `isMobile` 单条件**（isMobile = `Platform.isAndroid || Platform.isIOS`，TV 盒子是 Android 恒 true——PiP 在 TV 上其实也显示了，投屏不能沿用这个口径）。

## 5. URL 可达性策略（核心决策）

设备要能直接拉到流。判定口径**简单化**（看 URL host 与 headers 两因子）：

| 场景 | 判定 | 给设备的 CurrentURI |
|---|---|---|
| 公网/私网直链，无 headers | 默认 | **原链直填**（零开销；设备与手机同 LAN，私网直链如 NAS 上 drpyS 天然可达） |
| 直链带 headers（UA/Referer 防盗链） | headers 非空 | `http://<手机LAN IP>:9978/mediaProxy?url=<enc>&headers=<json enc>`（网关已做 Range 透传 + UA 兜底 + 独立 isolate 流转发，全现成） |
| `127.0.0.1`/`localhost` 直链（本地 drpyS 等） | host 回环 | 同上走 mediaProxy（手机侧能访问，设备访问不了手机的回环） |
| `file://` 本地文件 | — | 走已有 `/file/` fileProxy；P1（在线源为主，边缘场景后置） |

- 手机 LAN IP：`NetworkInterface.list` 取非回环 IPv4（优先 wlan 段），每次 cast 时现取（WiFi 切换会变）。
- **302 间接层决策**：CurrentURI 填**主网关** `/mediaProxy` 入口（9978 起，收敛基本固定），设备请求时才 302 到转发 isolate（动态端口）。理由：转发 isolate 崩溃自愈后端口会变，走 302 则设备每次 Range 重连都现拿活端口，会话长活免疫端口漂移；代价是要求设备跟随 302——主流渲染器（当贝/VLC 系/乐播）都支持。兜底预案（真机遇不跟随 302 的设备才启用）：手机侧 HEAD 一次解析 Location 直填最终地址，接受转发层重启后需重投。
- 网关 App 启动即拉起（`main.dart` `LocalGateway.instance.start()`）；cast 前再幂等调一次 `start()` 兜启动失败（`if (_server != null) return` 语义，无代价）。

## 6. 生命周期与边界

- **投上即停本地**：`SetAVTransportURI+Play` 成功 → `kernel.stop()` 释放本地解码（对齐 FongMi `onCasted`），详情页保留；若正处 PiP 态则先退 PiP 再 stop。
- **本地起播自动断投（防双播分裂）**：投屏会话 active 时用户在本地起播新内容（`DetailController._startPlay` 入口处判 `CastService.active`）→ 自动断开投屏（发 Stop 尽力而为）再起播——不弹选择框（用户点本地播放的意图明确，EasyBox 同款直觉）。**切集/换线路不算本地起播**，走下面的换投分支。
- **投屏中切集**：详情页点选集 → 正常走解析 → 会话活着则直接 `SetAVTransportURI` 换投（本地不起播），进度清零；**换源/换线路**同理。
- **投屏中退出详情页**：会话在 CastService 上，不随页面销毁；回详情页（或重进同片）投屏钮仍高亮。彻底杀 App = Stop 不发，**设备继续自行拉流播放至片尾**（DLNA 本质是把 URL 交给设备，App 死活与播放无关），可接受。
- **断开**：面板电源钮 / 会话 error 态 → 发 `Stop`（尽力而为）→ 状态回 idle；「断开并回本地续播」按投屏进度 seek 本地播放（P1 增强）。
- **设备掉线**：轮询连续 3 次失败 → 面板置 error 态 + 提示，不再自动投。
- **播完连播**：轮询发现 RelTime≈TrackDuration 且 transportState 回停 → 解析下一集换投（P1；依赖 `_startPlay` 链复用，注意 resolving 竞态守卫）。
- **电视**：P2 观察（很多渲染器不支持 HLS；当贝 J1 待实测，支持则顺手放开入口）。

## 7. 分期

- **P0**：SSDP 发现 + AVTransport 五动作 + 轮询 + 两态 Sheet + 顶栏投屏入口 + mediaProxy 复用 + 投屏中切集/停止本地 + 单测。验收设备 = 当贝 MAX1。
- **P1**：音量控制（RenderingControl）/ 断开回迁续播 / 播完连播 / 组播锁加固（§8）/ 短链兜底（§9 如实锤）/ 本地文件投屏。
- **P2**：悬浮迷你条、电视投屏、dlna 历史设备记忆与快速重连、Windows 桌面放开（协议层天然跨平台，仅入口问题）。

## 8. 平台与权限

- Manifest 仅新增 `CHANGE_WIFI_MULTICAST_STATE`（普通权限）。**MulticastLock 不进 P0**：M-SEARCH 响应是单播，无锁通常可收；真机（MAX1 + K60 Ultra）若实锤收不到再加（kernel_plugin 通道 + MainActivity 几行，P1 加固项）。
- 桌面 Windows：不挂入口（桌面冻结条款「只修崩不新增」）；`lib/services/cast/` 本身跨平台，未来放开零成本。
- targetSdk 28 / Android 9+ 对本方案无额外限制（无前台服务诉求，投屏控制随 App 存活，与 EasyBox 一致）。

## 9. 风险与已知坑

1. **超长 URL**：headers JSON 进 query，个别渲染器对 URI 有 ~1KB 上限 → P1 兜底 = 网关加 `/cast/s/<id>` 内存短链映射（cast 时注册、会话结束清）。
2. **SSDP 靠运气面**：路由器 AP 隔离/组播过滤会收不到 → 空态文案引导检查「同一 Wi-Fi / 关闭 AP 隔离」；重试 2 轮 + 手动刷新钮。
3. **controlURL 差异**：相对路径 join、`SOAPACTION` 引号格式、Fault 响应解析——统一收敛在 `upnp_device.dart` 纯函数层 + fixture 单测（当贝描述 XML 实抓样本进 test fixture）。
4. **投屏 URL 与弹幕/倍速**：倍速需 `SetAVTransportURI` 后 `Play(Speed=x)`，各设备支持度不一 → P0 不做倍速，面板不给入口；弹幕本地照常渲染（与投屏画面无关）。
5. **加密 HLS**：AES-128 标准 HLS 多数渲染器可解；私签加密流投不了属源侧问题，不兜。

## 10. 测试与验收

- **单测**（纯函数层，fixture 驱动）：M-SEARCH 报文/响应解析；描述 XML 解析（相对 controlURL join）；SOAP envelope 构造（URL 的 `&`→`&amp;` 转义、DIDL 双重转义、InstanceID=0）与 Fault 提取；`GetPositionInfo` 时长格式（`H:MM:SS`）双向转换 + **RelTime 四种脏格式容错**；transportState 五枚举解析；§5 决策表四分支。
- **真机验收**（MAX1 192.0.2.10:5555 + 手机 debug 包同 WiFi）：播放点播 → `action tap player.cast` → sheet 列出「当贝投屏 J1」→ 点击后电视起播、本地停止 → 面板暂停/拖进度/断开三动作 → 投屏中切集换投 → 投屏中另播一部本地起播自动断投 → 再点投屏钮直达面板态 → `action list` 核对 cast.* id 全注册。
