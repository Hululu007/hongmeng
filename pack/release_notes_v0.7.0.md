## v0.7.0 — FFmpeg 软解兜底 + TV 遥控 FongMi 化 + drpy3 换核

v0.6.1 以来 65 个提交，五条主线：FFmpeg 软解插件、TV 遥控专项、drpy3 引擎换核、Python 插件 1.1.0、稳定性根治。

### 🎞️ FFmpeg 软解兜底插件（全新）

Exo 内核新增 FFmpeg 软解兜底能力，作为独立插件（插件市场已上架）分发：

- AC3 / DTS / EAC3 等硬解不支持的编码不再被迫切 MPV 内核——「解码方式 → 软解优先」= FFmpeg 渲染器优先；「自动 / 硬解优先」= 仅硬解不支持的格式自动兜底；
- 本体 APK 体积几乎不胖（FFmpeg C 库 48MB 全在插件侧，本体净增仅 ~45KB）；
- 解码方式副标题如实显示「软解播放中（FfmpegVideoRenderer）」，用了插件一眼可见；
- 未装插件零影响，行为与旧版完全一致。

### 📺 TV 遥控专项（全屏键位对齐 FongMi + 焦点系统大修）

- **OK = 播放/暂停**，**OK 长按 = 临时 2 倍速**（松手恢复，中央 OSD 常显）；控制栏隐藏时左右键 seek 出中央进度指示；
- 全屏与内嵌预览两段式分离——内嵌预览不再抢焦点吃按键；
- 焦点死局根治：控制栏按钮线性遍历回绕、选集/倍速面板可达、锁钮不再截断焦点；
- 壳级定稿：侧栏 Rail 上下回绕循环、内容区困域按左不逃、返回键分层（先回侧栏再双击退出）、焦点色统一；
- 直播页 / 设置页 / 源管理页遥控体验整体修复（三轮 20 项用户反馈）。

### ⚙️ drpy3 引擎换核 qjs_ultra

- libfjs 引擎插件退役，drpy3 源与 drpy2 共用 QJS 插件（少装一个插件，整合包同步瘦身至 1.1.0）；
- dr3 JS 运行时 bundle 三轮减重 1.44MB → 296KB（加密能力走引擎 C 实现）；
- 引擎 console 接 logcat，wasm 源调试可见。

### 🐍 Python 插件 1.1.0

- 大响应通道：db 版大列表源不再报 Binder 1MB 错误；
- 抗杀保活开关（澎湃OS 后台清理场景）+ 被清理计数与引擎状态可见；
- 在线源坏缓存自愈（自动重下载 / 空结果不落缓存 / 错误转译）。

### 🛒 市场与导入

- 市场新形态 `type=source` 源码包（本地源集合 zip，安装即导入）；
- 手动导入全类型自动分流：直播配置 / 服务包 / APK / 整合包 / 源码包拖进来各走各的导入链。

### 🖥️ 服务与系统

- 网关端口被占自动对账清杀自愈 + 插件/服务页快捷清理；
- SAF 挂载扩到私有目录全树 + 外部 Android/data；
- 全局 WebView 左上角返回改强制关闭页面；
- **稳定性**：`forceAppUpdate` ANR 根治（低端盒子上应用主题闪退，DBBOX5C 实锤）、推荐配置应用 ANR 根治、主题刷新传播链修复。

### 📦 插件包

- **FFmpeg 软解 1.0.2（全新上架）**/ QJS 1.0.3 / Python 1.1.0 / 整合包 1.1.0（移除 fjs）；fjs 插件退役；MPV / IJK / Agent UI 不变。

### 📦 校验（SHA256）

```
613564b7a2077444b8ececdac052a38ae3c9187ad27f4754d37fde750eb55a6c  DsPlayer-0.7.0-arm64.apk
01c0f2c2ad0ea5598b2817e034fc0064460d74087f91e34d67d5e768ed97076a  DsPlayer-0.7.0-arm32.apk
0ebd81257e96bf6342a5a03c8372a5fc1b8d5a2f380d2433846345765590e5ac  DsPlayer-0.7.0-x86_64.apk
4b000e5a8aa721db7fb96b99f396c70f4bbfda95d3a47e95d12be15c49f1bddc  DsPlayer-0.7.0-windows-x64.zip
```

**完整变更**：[docs/changelog/v0.7.0.md](https://github.com/hjdhnx/DsPlayer/blob/main/docs/changelog/v0.7.0.md)
