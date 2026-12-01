# 精简 MPV 一键编译（BUILD-MPV-LITE 执行件）

> 交付物：`build_ffmpeg.sh` + `build_mpv.sh`（docs/player/BUILD-MPV-LITE.md §6 要求固化，可复现）。
> 目标：插件 APK 16.5MB → 8–10MB（libmpv.so 14.2MB → 5.5–7MB）。

## 环境（一次性）

- WSL2 (Ubuntu 24.04)，**不要**用 Windows MSYS2（坑多，文档明说不推荐）。
- Android NDK r27c 解压到 `~/android-ndk-r27c`。
- 依赖：`sudo apt install -y git make pkg-config yasm nasm python3 meson`

## 一键复现

```bash
export NDK=~/android-ndk-r27c
./build_ffmpeg.sh    # 裁剪 ffmpeg → /tmp/ff-prefix（静态 .a）
./build_mpv.sh       # mpv 链接静态 ffmpeg → ./libmpv.so（strip 后期望 5.5–7MB）
```

产物校验：`>9MB 说明裁剪没生效，回查 ffmpeg configure 日志`（文档 §4）。

## 替换与回归（人工步骤，build_mpv.sh 收尾会再打印）

1. `cp libmpv.so ../../plugin_mpv/app/src/main/jniLibs/arm64-v8a/libmpv.so`
   （`libmedia_kit_native_event_loop.so`、`libmediakitandroidhelper.so` **不动**，官方预编译）。
2. `cd plugin_mpv && ./gradlew assembleRelease`（见 docs/RELEASE.md §三）。
3. 回归清单（docs/player/BUILD-MPV-LITE.md §5）：本地 mp4 / 网络直链 mp4 / HLS m3u8 /
   带 headers 源 / 倍速 / 截图 / 软硬渲切换；黑屏回归保持默认软渲。
4. 全过后更新 `pack/dist/DsPlayer-MPV-kernel-plugin-<mpvVer>-arm64.apk` + SHA-256。

## 回退底线

自编译 so 播放回归失败（黑屏/解码失败）且 2 个工作日内未解决 →
从 gradle 缓存 `media_kit_libs_android_video` 解包**恢复官方 so**，插件体积维持 16.5MB。
功能正确性优先于体积（文档 §0.6）。

## 本仓库当前状态（2026-09-01）

- 本环境（Windows）无 WSL2 Ubuntu 发行版与 NDK，**编译未在本机执行**；
  脚本按文档 §2–4 逐条固化并通过 `bash -n` 语法检查，可在 WSL2 直接跑。
- 关键口径已在脚本中落实：ffmpeg **静态**编译（`.a`，文档 §4 ponytail 路线）、
  minSdk 21 对齐、`--enable-pic`、mpv v0.37.0 档（client API 2.x 不漂移）、
  gl/egl 保留（media_kit render API 依赖）、libass 交 meson 探测（字幕刚需）。
