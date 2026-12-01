# DsPlayer 二进制插件机制设计（Binary Plugin / 通道②落地）

> 状态：已实施 ｜ 最后更新：2026-09-15 ｜ 关联版本：v0.3.8
> 目标：新增第四类插件形态——**二进制服务插件**：golang 等编译的独立可执行文件，
> APK/zip 导入后固化到 `files/plugins/<插件名>/`，由宿主以**子进程**方式拉起，
> 动作区提供「编辑配置」动作管理启动参数 / 环境变量 / 自动运行。
> 首个适配插件：`mediaProxy`（Go 媒体代理，`<drpy-node>\plugins\mediaProxy`，
> arm64 ELF，`-port 57574`）。

---

## 一、定位：插件通道矩阵补完

`docs/plugin/PLUGIN-DESIGN.md` §六 划定三条通道，本文补第四条：

| 通道 | 形态 | 加载方式 | 状态 |
|---|---|---|---|
| ① native 内核插件 | APK 携带 so | 跨包 dlopen | ✅ 已闭环 |
| ② **端内插件（二进制 exec）** | **APK/zip 携带可执行文件** | **Process.start 子进程** | **本文档（首次落地）** |
| ③ 源侧脚本 | drpyS 服务端 JS | 客户端当数据 | ✅ 天然支持 |
| ④ import 型固化插件 | so/assets 落 files | dlopen / 静态托管 | ✅ 已闭环（§八标准） |

通道②与④共享**同一套 import 生命周期**（APK 直装 / 文件导入 / 固化 files / 三态管理），
差异只在「固化资产 = 可执行文件」与「消费方式 = exec 子进程」。

### 1.1 可行性铁律：targetSdk = 28

- Android 10（API 29）起 W^X 政策：`targetSdk >= 29` 的应用**失去对数据目录的 exec 权限**；
- DsPlayer 本体 targetSdk **钉死 28**（`android/app/build.gradle.kts` 注释明确此依赖），
  `files/plugins/<name>/bin/*` 可以直接 `Process.start`；
- ⚠️ **任何 targetSdk 升级提议都必须先重新评估本机制**（同 §六 的既有警告）；
- 现有 dlopen 通道（W^X 后仍可用跨包 nativeLibraryDir 路径）不受影响，两通道互补。

### 1.2 与 dlopen 通道的分工

| | dlopen 插件（mpv/qjs/fjs） | 二进制插件（mediaProxy…） |
|---|---|---|
| 载体 | `lib*.so`（FFI 库） | 独立 ELF 可执行文件 |
| 消费 | 宿主进程内加载 | 子进程，HTTP/socket 对外服务 |
| 崩溃影响 | 拖垮宿主进程 | 进程隔离，宿主无感 |
| 典型用途 | 播放内核 / 脚本引擎 | 本地代理服务 / 转码 / 下载器 |

## 二、插件包规格

### 2.1 zip 布局（推荐分发形态）

```
mediaProxy-binary.zip
├── plugin.json                  # 元数据（§2.3）
└── bin/
    ├── mediaProxy-android       # arm64-v8a ELF
    ├── mediaProxy-linux
    └── mediaProxy-win.exe       # 桌面通道复用同一 manager
```

> **DsPlayer 交付口径（2026-09-15 用户拍板）**：交付给 DsPlayer Android 端的
> zip **只带目标平台二进制**（`bin/mediaProxy-android`，arm64），linux/win32
> 项不打进去（减体积）；且**打包不改动源头仓库任何文件**——plugin.json 的
> DsPlayer 增补字段（installMode/portField/healthCheck）由
> `tools/pack_binary_zip.py` 在打包时内存合成。完整三平台布局仅作为
> schema 说明保留在上图。

### 2.2 APK 布局（APK 直装通道）

APK 即 zip：`assets/plugin.json` + `assets/bin/**`，解包逻辑与 zip 完全同源
（条目前缀 `assets/` 剥除）。APK 不需要 stub Activity 之外任何代码，
打包工程沿用 `plugin_bundle` 的壳子模式。

### 2.3 plugin.json schema（v2，向后兼容 drpy-node）

以 drpy-node 现有 `plugins/mediaProxy/plugin.json` 为基线，**原字段全部保留**，
DsPlayer 侧只做增量扩展：

```jsonc
{
  "name": "mediaProxy",                    // 插件 ID = 落盘子目录名（唯一键）
  "version": "1.1.0",
  "title": "Go 媒体代理服务",               // 卡片展示名（缺省回退 name）
  "desc": "leader-follower 流式分段引擎…",
  "author": "hjdhnx",
  "runtime": "binary",                     // ★ 识别标识：installFromFile 由此路由
  "params": "-port 57574",                 // 默认启动参数（用户可在配置中覆盖）
  "env": {},                               // 默认环境变量（用户配置 merge 覆盖）
  "binaries": {                            // 平台 → 二进制路径（bin/ 相对 或 包根裸名兼容）
    "win32": "mediaProxy-win.exe",
    "linux": "mediaProxy-linux",
    "android": "mediaProxy-android"
  },
  "installMode": "import",                 // 对齐 §八标准；"apk" = 仅直装
  // ↓ DsPlayer 扩展字段（全部可选，缺省有合理默认）
  "healthCheck": { "type": "http", "path": "/", "port": 57574, "timeoutMs": 3000 },
  "portField": "-port"                     // （可选）端口参数名，供端口冲突预检/展示解析
}
```

- **兼容 drpy-node 裸布局**：binaries 指向的文件先查 `bin/<file>`，再查包根 `<file>`，
  drpy-node 现有产物**零改造直接打 zip**；
- `healthCheck.type` 支持 `http`（GET `127.0.0.1:port+path`）| `tcp`（端口连通）；
  缺省时「进程存活即健康」；
- 平台键：`android` / `win32` / `linux`，导入时按目标平台落盘对应二进制（其余忽略，
  减包体积；Android 侧只落 `android` 项）。

## 三、落盘与目录布局

固化目标：`getApplicationSupportDirectory()/plugins/<name>/`
（与 PluginCenter 现有 `filesPluginDir(plugin:)` 完全同根，插件中心卡片零新增探测路径）：

```
files/plugins/mediaProxy/
├── plugin.json        # 包内元数据原样落盘（只读；升级覆盖更新）
├── config.json        # ★ 用户配置（编辑配置动作读写；升级/重装不覆盖）
├── bin/
│   └── mediaProxy-android   # chmod 700（Dart File 无法 chmod，经 MethodChannel 执行）
└── run.log            # 最近一次运行的 stdout/stderr 环形落盘（上限 256KB 滚动）
```

**config.json（用户态，与包元数据分离）**：

```jsonc
{
  "params": "-port 57574",     // 生效启动参数（编辑保存后覆盖默认）
  "env": { "GIN_MODE": "release" },
  "autoStart": true,           // 「启动服务时自动运行」开关（对齐截图）
  "desc": "用户备注（可空）"
}
```

分离理由：`plugin.json` 随包升级整体覆盖，用户配置放 `config.json` 保证
**升级插件不丢配置**（对齐 §八「固化更新」语义）。

### 3.1 导入路由（PluginCenter.installFromFile 增量）

现有按「so 特征 / agent-ui www 特征」路由，追加一条最高优先级分支：

```
解包 zip
  ├─ plugin.json 解析 runtime=="binary"
  │    → 校验 binaries[目标平台] 存在 + 文件魔数（ELF: 7F 45 4C 46 / PE: MZ）
  │    → 拒绝路径穿越（条目名含 ".." 直接 FormatException，复用 agent-ui 同款防呆）
  │    → 落 plugins/<name>/bin/ + plugin.json（不触碰已有 config.json）
  └─ 其余分支不变（so / www / agent-ui 优先级不变，binary 判定放最前防误入 so 通道）
```

APK 直装固化：`installFromLibDir` 姊妹方法 **`installFromBinDir(binDir, meta)`**——
直装 APK 的 `sourceDir` 当 zip 读 `assets/bin/**`（与 `installFromInstalledApk` 同思路），
或 PackageManager 拿不到 assets 时由壳 Activity 复制。首期以 zip 导入为主通道，
APK 直装为标准演进项（§八达标矩阵登记）。

## 四、运行时：BinaryPluginManager

新增 `lib/services/binary_plugin/binary_plugin_manager.dart`，单例按插件名管理：

```dart
class BinaryPluginHandle {
  final String name;          // = plugins/<name> 目录名
  BinaryPluginStatus status;  // stopped / starting / running / crashed / unhealthy
  Process? _proc;
  int? pid; int? port;        // 由 healthCheck.port 或 portField 解析
  RingBuffer<String> logs;    // 最近 500 行（内存） + run.log 落盘
}

abstract final class BinaryPluginManager {
  static Future<List<BinaryPluginInfo>> scan();          // 遍历 plugins/*/plugin.json runtime==binary
  static Future<void> start(String name);                // 参数拆分 → Process.start → 探活循环
  static Future<void> stop(String name);                 // proc.kill()，优雅等待 3s 后 SIGKILL
  static Future<void> restart(String name);
  static BinaryPluginStatus statusOf(String name);
  static Stream<BinaryPluginEvent> events(String name);  // 状态/日志流（卡片实时刷新）
  static Future<BinaryConfig> loadConfig(String name);   // config.json，缺省从 plugin.json 派生
  static Future<void> saveConfig(String name, BinaryConfig c);
}
```

### 4.1 启动流程（start）

1. `loadConfig` → 合成 env（`plugin.env` ⊕ `config.env` ⊕ 注入 `DS_PLUGIN_DIR=<插件目录>`）
2. 启动参数：`config.params` 空格拆分（**不经 shell**，`Process.start(bin, args)` 直传，
   与 tool_executor 同款防注入口径）
3. `Process.start(binPath, args, environment:, workingDirectory: 插件目录)`
4. 探活：声明 healthCheck → 3s 间隔轮询直到healthy/超时（超时仍 running → `unhealthy`
   徽标而非直接杀）；未声明 → stdout 首行输出或 1s 存活即 `running`
5. 端口冲突预检：解析 portField/port → `ServerSocket.bind` 试探，冲突直接报错不拉进程
6. stdout/stderr 合流 → 环形缓冲 + run.log 追加

### 4.2 生命周期与自动运行

- **autoStart**：应用「启动服务」（本地网关初始化钩子，`local_gateway.dart` 既有启动点）
  时遍历 `config.autoStart == true` 的 binary 插件依次 start；失败只 toast + 徽标，不阻塞网关；
- **崩溃**：`exitCode != 0` → `crashed`，卡片红点 + 日志动作直达；本期不做自动重启
  （保活策略后续按需加，避免过度设计）；
- **应用退出**：网关退出钩子统一 stop 全部（`p.kill()`，Go 服务无子进程树问题）；
- **桌面通道**：Windows 恒可用（`Process.start` 无 W^X 限制），跑 `binaries.win32`，
  插件页桌面态从 `_desktopNote` 中给 binary 插件开例外展示。

## 五、插件页动作区（UI，复用 PluginCard 统一模板）

**不新造卡片骨架**。plugins_page 五插件已统一到 `PluginCard`
（`lib/pages/plugins/widgets/plugin_card.dart`：图标+标题+启停开关 / 状态行 /
hints / 描述 / 通栏 solidify / 左下 TextButton 组 + 右下卸载），binary 卡只是
`PluginDescriptors.all` 里 +1 行，数据组装仿照现有卡片函数：

| PluginCard 槽位 | binary 卡内容 |
|---|---|
| `title` / `icon` | `plugin.title`（mediaProxy 插件）/ 固定图标（如 `Icons.rocket_launch`） |
| `enabled` 启停开关 | 控制插件**可用性**（持久 pref）：关 = 停用 + **立即 stop 已运行进程**（不留幽灵态），且 autoStart 跳过、启动/播放调用入口拒绝；开 = 恢复可用但**不自动拉起进程**（走手动启动或 autoStart）。与「停止服务」按钮正交：开关管长期可用性，按钮管当下进程，停止服务不动开关 |
| `statusLine` | `来源：应用内目录 · 插件版本 1.1.0 · binary · arm64-v8a` |
| `hints` | 运行状态行：running → 「mediaProxy 服务运行中 · 端口 57574」（`highlight: true` 主题色）；stopped → 灰色「服务已停止」；crashed/unhealthy → `error: true` 红 |
| `description` | `plugin.desc`（含一句 binary 形态说明） |
| `solidify` 通栏 | APK 直装态出现「固化并卸载」（§3.1 `installFromBinDir` 落地后接入） |
| `specialActions` 左下 | **编辑配置**（`Icons.tune`）/ **查看日志**（`Icons.article_outlined`）/ **启动·停止服务**（`Icons.play_arrow`/`stop`，文案随状态切换，运行态用 warning 色区分） |
| `uninstall` 右下 | 现成按钮，双分支（files 删目录含 config / APK 跳系统页）与既有口径一致 |

### 5.1 编辑配置弹窗（对齐产品截图）

`showModalBottomSheet`（对齐 app 内既有底部弹层：M3 圆角 28 + DragHandle），
字段与截图完全一致：

- **插件名称**：只读（`plugin.title`，禁改——是落盘唯一键）
- **插件路径**：`plugins/mediaProxy`（只读展示，让用户知道固化位置）
- **启动参数**：单行文本，回填 `config.params`，helper 文案显示包默认值
- **环境变量**：KV 行编辑器，「＋ 添加变量」追加行；空态提示文案
  「无环境变量。启动时注入到插件进程（Node 型插件常用，如 PORT=9527）」
- **描述**：多行文本，回填 `config.desc`（缺省 plugin.desc）
- **启动服务时自动运行**：M3 Switch，写 `config.autoStart`
- 取消 / 确定：确定 → `saveConfig`；**若进程运行中**提示「配置将在下次启动生效」
  + 可选「立即重启生效」

卸载确认走既有 `confirmAction`（文案注明「含运行配置 config.json」）。

原型见 `docs/plugin/binary-plugin-prototype.html`：完整复刻插件页 AppBar +
六张 PluginCard（五张真实插件按注册表顺序 + mediaProxy binary 卡），
编辑配置 / 日志 sheet 与卸载确认均可交互。

## 六、首个适配：mediaProxy

### 6.1 打包（零代码改动）

```bash
cd <drpy-node>/plugins/mediaProxy
# 产物已在：mediaProxy-android / mediaProxy-linux / mediaProxy-win.exe / plugin.json
zip -r mediaProxy-binary.zip plugin.json bin/../  # → 按 §2.1 布局归入 bin/
```

现 plugin.json 已带 `runtime:"binary"` + `binaries` + `params:"-port 57574"`，
仅需追加 `installMode:"import"` 与可选 `healthCheck`（`{type:http, path:"/", port:57574}`）
两个字段。

### 6.2 消费接线（后续任务，不在本期）

- 播放链路：`DetailController` 取直链后可选改写为
  `http://127.0.0.1:57574/?url=<encoded>` 走 mediaProxy 流式分段代理（秒级起播/拖动），
  开关挂播放设置；协议细节对照 drpy-node mediaProxy 路由约定另出对接文档；
- 本期验收线：导入 → 编辑配置 → 启动 → 探活 running → `curl 127.0.0.1:57574` 有响应
  → 停止/卸载干净。

### 6.3 验收清单

| 项 | 预期 |
|---|---|
| zip 导入 | 落 `plugins/mediaProxy/bin/`，chmod 700，卡片出现 |
| 重复导入同名 | plugin.json 覆盖、bin 覆盖、**config.json 保留** |
| 启动 | 探活 3s 内 running，徽标绿 + :57574 |
| 改参重启 | params 改 `-port 58080` → restart 后 port 显示 58080 |
| 端口占用 | 启动报「端口 57574 已被占用」不入 crashed 态 |
| 杀进程 | adb shell kill → 徽标 crashed，日志可查 exitCode |
| 自动运行 | 开关开 → 杀 app 重启 → 插件自启 |
| 卸载 | 目录全删，列表消失 |

## 七、达标矩阵（§8.2 增补行）

| 插件 | 载体/固化资产 | 固化方法 | 通道 A 直装 | 通道 B 导入 | 一键固化并卸载 | 达标 |
|---|---|---|---|---|---|---|
| **mediaProxy（binary）** | 可执行文件（assets/bin 或 zip bin/） | `installFromFile`（runtime 路由）/ `installFromBinDir` | 规划中 | ✅（首通道） | 规划中 | ✅（2026-09-15 真机验收 §6.3 八项全过） |

后续 binary 插件（如 aria2/ffmpeg 转码器）按本标准：plugin.json 声明 `runtime:"binary"`
→ 零管理代码增量，仅动作区通用能力复用。

## 八、安全与边界

- **仅本地回环**：binary 插件一律视为本地服务，宿主不暴露其端口到局域网之外；
  文档要求插件默认 bind 127.0.0.1（mediaProxy 符合）；
- **防呆**：导入期魔数校验 + 路径穿越拒绝 + 平台匹配（非 android 项不落盘）；
- **参数不经 shell**：杜绝注入面；环境变量白名单式 merge，不继承宿主全量 env；
- **分发**：侧载生态（Releases 附件），不上架；APK 形态零权限（无 LAUNCHER 图标壳同 §八）。

## 九、实施清单

1. `PluginCenter.installFromFile` 增 runtime=="binary" 路由分支（魔数/穿越校验 + bin 落盘）
2. `lib/services/binary_plugin/binary_plugin_manager.dart`（start/stop/探活/日志/config）
3. MethodChannel：chmod 700 + （可选）进程强杀兜底
4. `BinaryPluginDescriptor` 进 `PluginDescriptors.all`（probe = 目录存在 + plugin.json 合法）
5. 插件页 binary 卡片 + 编辑配置 sheet + 日志 sheet（原型 → Flutter 实现）
6. 网关启动钩子接 autoStart；退出钩子统一 stop
7. mediaProxy zip 打包 + 真机验收（§6.3 清单）
8. 文档收尾：PLUGIN-DESIGN §六 通道②状态改 ✅、本表并入 §8.2
