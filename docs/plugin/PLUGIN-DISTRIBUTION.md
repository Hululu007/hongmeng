# 插件分发与版本管理（PLUGIN-DISTRIBUTION）

> 状态：已实施（§五清单 1–4 落地；5 为手动验收） ｜ 最后更新：2026-09-20
> 注：versionName 一次查询（MainActivity）/ MpvPluginInfo / 设置页三分支+复制链接 /
> Releases 首发（v0.4.6 已含插件包 + SHA256SUMS）均已完成；验收为手动项。
> 依据 [PLUGIN-DESIGN.md](PLUGIN-DESIGN.md)（机制已实现：检测/跨包 dlopen/回退）。
> 本文档解决「插件 APK 怎么到用户手上、本体怎么跟插件版本对上号」。

## 一、分发渠道

- 唯一渠道：**发布平台的 Releases 页**（与本体 APK 同页发布）。
  附件命名规范（[RELEASE.md](../RELEASE.md) 同款）：
  - 本体：`DsPlayer-<ver>-arm64.apk`
  - 插件：`DsPlayer-MPV-kernel-plugin-<mpvVer>-arm64.apk`（mpvVer = media_kit 内核版本，如 `1.0.1`）
  - 每附件旁发 `SHA256SUMS.txt`（一行一文件：`<sha256>  <文件名>`）。
- 不上应用市场（插件是无 UI stub 包，会被拒）。用户侧加载 = 浏览器下载 + 点开安装。

## 二、本体侧入口（实施项）

`lib/pages/settings/settings_page.dart`「播放器内核」分组：

| 插件状态（KernelPluginManager.isInstalled） | 展示 |
|---|---|
| 未安装 | 副标题「未安装 · 仅 Exo 内核」+ 按钮「安装 MPV 内核插件」→ 弹对话框显示 Releases 地址 + 「复制链接」按钮（Clipboard），用户浏览器打开下载 |
| 已安装 | 副标题「已安装 vX.Y.Z」；内核单选里 MPV 可选 |
| 加载失败 | toast 已有（回退 Exo）；副标题显示失败原因，附「复制链接」按钮 |

- 插件版本号读取：`PackageManager.getPackageInfo(PLUGIN_PKG, 0).versionName`
  —— 在 `MainActivity.kt` 的 `queryNativeLibDir` MethodChannel 里顺带返回
  `versionName` 字段（一次查询两个信息，不加新通道）。
- ponytail 边界：**不做应用内下载器**（下载/安装涉及存储权限与 FileProvider 安装流程，
  收益低）；复制链接 + 浏览器是最稳路径。日后有需求再加。

## 三、版本兼容矩阵

| 本体版本 | 插件 versionName | 关系 |
|---|---|---|
| 0.3.x | 1.0.1（media_kit 内核档） | 当前 |
| 本体升级换了 media_kit ref | **必须同发新插件**， Releases 同页给出矩阵说明 | — |

规则：
1. 插件 versionName 跟随 media_kit 内核档位，不跟本体 app 版本（内核不变则插件不发新）。
2. 本体只依赖 client API 行为，兼容矩阵靠「同页发布 + 设置页版本展示」人工保障；
   缺符号/加载失败已有回退兜底（回 Exo + toast），**不做运行时强校验**。
3. 升级 = 覆盖安装插件 APK（applicationId 不变 `com.dsplayer.plugin.mpv`），
   本体下次创建内核时重新探测（ensureMpvLoaded 每次内核创建时调用，天然生效）。

## 四、更新校验

- 发布侧：SHA256SUMS.txt（防止下载劫持/传输出错）。
- 用户侧：设置页「安装 MPV 内核插件」对话框内附当前 Releases 的 SHA-256 展示文案
  「校验：下载后对比 SHA-256（见 Releases 附件）」——不内置计算（FileProvider/权限链路不值当）。

## 五、实施清单

1. `MainActivity.kt`：`queryNativeLibDir` 返回值加 `versionName`。
2. `lib/services/kernel_plugin.dart`：`MpvPluginInfo { libDir, versionName }` 替代裸 String 返回。
3. 设置页内核分组状态化（按上表三分支）+ 复制链接对话框（Releases URL 常量放 `build_config.dart`）。
4. 发布首个 Releases：本体 + 插件 + SHA256SUMS.txt；README「下载」节挂链接。
5. 验收：卸载插件 → 设置页显示引导；装插件 → 显示版本、可切 MPV；覆盖安装升级 → 立即生效。
