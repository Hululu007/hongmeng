## v0.7.1 — Exo 自动连播断链修复 + 体积瘦身

v0.7.0 补丁版，两个修复。

### 🔗 Exo 自动连播第二轮断链修复

修复 v0.7.0 的回归：进入详情播放后第一次自动下一集正常，**连播切来的集播完就不再自动续播**。伴随可见症状：播放中控制栏播/停钮显示播放三角（应显暂停双竖线）——这种状态连播必断。

- 根因：ffmpeg 批次在换源流程的「重置播完标志」与「摘除旧源监听」之间插入的异步加载窗口，被停在片尾的旧源残余事件钻空，把标志重新置真——新集播完被误判「已通知」而静默跳过；
- 修复：加载挪到旧源销毁之后（位置无代价），并补清片尾复查定时器；
- 验证：短剧源真机自然播完 4 轮连续自动下一集全通。

### 🪦 体积 +1MB 根因剔除：SMB 播放栈死重

v0.7.0 体积多出的 1MB 全部来自 media3 fork（FongMi）数据源模块拖入的 SMB 局域网播放栈（SMBJ + BouncyCastle，含 1.21MB 密码参数资源）——本应用无 SMB 源入口，整棵为死重，已整体剔除：

- **arm64 17.0MB → 15.6MB**，比 v0.6.1（16.0MB）还轻 0.4MB，三 ABI 同步回落；
- 播放功能零变化（SMB 路径运行期永不触达）。

### 📦 插件包

全部不变：FFmpeg 1.0.2 / QJS 1.0.3 / Python 1.1.0 / 整合包 1.1.0 / MPV 1.0.2 / IJK 1.0.1 / Agent UI 1.1.0。

### 📦 校验（SHA256）

```
5ff4ad00ba0e595db353fa34128cdda1b6d5d7a47af16f6c13a0f20941053dbf  DsPlayer-0.7.1-arm64.apk
cc0ad41558876f94ea407ce8857e505a8bdc7ad7e0a59ee9f81b9463506ff0d6  DsPlayer-0.7.1-arm32.apk
96471781e314e511a7d43176c40e24850728b0366ca3119d9be39b8dde958463  DsPlayer-0.7.1-x86_64.apk
42a72b5097ef370275431f1168a8e3f98ee9896825d73dc7fb7dd54c34b0a3fc  DsPlayer-0.7.1-windows-x64.zip
```

**完整变更**：[docs/changelog/v0.7.1.md](https://github.com/hjdhnx/DsPlayer/blob/main/docs/changelog/v0.7.1.md)
