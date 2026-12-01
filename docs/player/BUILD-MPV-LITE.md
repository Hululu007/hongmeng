# 自编译精简 MPV 构建指南（BUILD-MPV-LITE）

> 状态：部分实施（2026-09-21 用户评估当前体积可接受，本项搁置不再推进） ｜ 最后更新：2026-09-21 ｜ 关联代码：tools/build_mpv_lite/
> 目标：插件 APK 从 16.5MB 降至 **8–10MB**。手段：NDK 交叉编译 mpv + 裁剪版 ffmpeg，
> 只保留影视场景需要的解码器/封装协议，strip 后替换 `plugin_mpv/app/src/main/jniLibs/arm64-v8a/libmpv.so`。
> 预估：libmpv.so 14.2MB → **5.5–7MB**（ffmpeg 全量解码器占其 70%+）。
>
> **⚠️ 2026-09-21 状态变更（勿按本文原计划动手）**：
> ①**用户已评估当前体积可接受**（插件 arm64 8.1MB / 双 ABI 16.3MB），本项搁置，
>   不再作为待办推进；
> ②本文前提已被现实取代——libmpv **改为 CI 重编**（fork
>   `hjdhnx/libmpv-android-video-build` + GitHub Actions，出四架构产物），
>   而非本文设想的 WSL2 本地 NDK 编译；
> ③方向已反转：重编是为了**增加**能力（DASH demuxer，见
>   [PLUGIN-DESIGN.md](../plugin/PLUGIN-DESIGN.md) §7.1），不是裁剪。
> **若将来重启体积裁剪**：以 fork 的 `flavors/default.sh` 为基线裁
> `--enable-decoder` 清单（那是当前唯一生效的 ffmpeg 配置来源），本文 §2 的
> 裁剪清单可作为候选参考，但编译路径改走 CI。

## 0. 前置事实（决定成败，先读）

1. **media_kit 只依赖 libmpv 的 client API（`mpv/libmpv.h`，API 版本 2.x）**，
   不依赖 mpv 内部符号。所以 ffmpeg 怎么裁都行，只要 mpv 能编过。
2. **渲染走 media_kit 的 render API（OpenGL via libmpv `render_context`）**，
   编译配置必须保留 `--enable-gl` 相关能力（mpv-android 默认即如此），**不要禁 vo/gpu**。
3. `libmedia_kit_native_event_loop.so` 与 `libmediakitandroidhelper.so`
   **来自 media_kit 官方预编译，保持不动**（它们不占大头，合计 <1MB）。
4. 现有 so 来源：`media_kit_libs_android_video`（mpv `v0.37.0` 档，全量 ffmpeg）。
   自编译 mpv 版本选 **v0.37.x**，避免 client API 漂移。
5. 编译环境用 **WSL2 (Ubuntu 24.04)** + **Android NDK r27c**。Windows 原生 MSYS2 亦可但坑多，不推荐。
6. 回退底线：若自编译 so 播放回归失败（黑屏/解码失败）且 2 个工作日内未解决，
   **恢复官方 so**（从 gradle 缓存 `media_kit_libs_android_video` 解包），插件体积维持 16.5MB——
   功能正确性优先于体积。

## 1. 工具链准备（WSL2）

```bash
sudo apt update && sudo apt install -y git make ninja-build pkg-config yasm nasm python3 meson
# NDK r27c 解压到 ~/android-ndk-r27c，设环境变量
export NDK=~/android-ndk-r27c
export TOOLCHAIN=$NDK/toolchains/llvm/prebuilt/linux-x86_64
export CC=$TOOLCHAIN/bin/aarch64-linux-android21-clang   # minSdk 21 对齐本体
export CXX=$TOOLCHAIN/bin/aarch64-linux-android21-clang++
export AR=$TOOLCHAIN/bin/llvm-ar
export STRIP=$TOOLCHAIN/bin/llvm-strip
```

## 2. ffmpeg 裁剪编译（大头在此）

```bash
git clone --depth 1 --branch n7.1 https://git.ffmpeg.org/ffmpeg.git && cd ffmpeg
./configure \
  --enable-cross-compile --target-os=android --arch=aarch64 \
  --cc=$CC --cxx=$CXX --ar=$AR --strip=$STRIP --nm=$TOOLCHAIN/bin/llvm-nm \
  --prefix=/tmp/ff-prefix --enable-shared --disable-static --disable-programs \
  --disable-doc --disable-debug --disable-avdevice --disable-postproc \
  --disable-everything \
  --enable-demuxer=mov,matroska,webm,mpegts,hls,flv,avi,asf,ogg,wav,aac,mp3,concat \
  --enable-decoder=h264,hevc,mpeg4,mpeg2video,vp8,vp9,av1,aac,mp3,flac,opus,vorbis,ac3,eac3,pcm_s16le \
  --enable-protocol=file,http,https,tcp,tls,hls \
  --enable-parser=h264,hevc,mpeg4video,aac,ac3,opus,vorbis \
  --enable-bsf=aac_adtstoacs,h264_mp4toannexb,hevc_mp4toannexb \
  --enable-network --enable-pic
make -j$(nproc) && make install
```

裁剪口径（按需增减，**影视站直链基本全覆盖**）：
- 解码器留 h264/hevc/mpeg4/vp9/av1 + aac/mp3/flac/opus；4K 时代 av1 建议保留（+300KB）。
- 想再省 1MB：去掉 av1、ac3/eac3（少见的杜比音轨源会无声，自行权衡）。
- 不要动 `--enable-shared --disable-static`：mpv 链接动态 ffmpeg，合并 so 时避免符号冲突。
- 禁 avdevice/postproc 无副作用；swscale/swresample 别禁（mpv 必需，configure 会自动带上）。

## 3. mpv 编译

```bash
git clone --depth 1 --branch v0.37.0 https://github.com/mpv-player/mpv.git && cd mpv
meson setup build-android \
  -Dprefix=/tmp/mpv-prefix --cross-file <(cat <<EOF
[binaries]
c = '$CC'
cpp = '$CXX'
ar = '$AR'
strip = '$STRIP'
pkg-config = 'pkg-config'
[host_machine]
system = 'android'
cpu_family = 'aarch64'
cpu = 'armv8'
endian = 'little'
[properties]
c_args = ['-DANDROID', '-fPIC']
cpp_args = ['-DANDROID', '-fPIC']
c_link_args = ['-fPIC', '-L/tmp/ff-prefix/lib']
cpp_link_args = ['-fPIC', '-L/tmp/ff-prefix/lib']
EOF
) \
  -Dcplayer=false -Dlibmpv=true -Dgpl=false \
  -Dlua=disabled -Djavascript=disabled -Dcdda=disabled -Ddvbin=disabled \
  -Dlibarchive=disabled -Dmanpages=disabled -Dvulkan=disabled \
  -Dgl=enabled -Degl-device=enabled -Ddrm=disabled \
  -Dzlib=enabled -Diconv=disabled -Dsdl2=disabled -Djack=disabled \
  -Dopenal=disabled -Dpulse=disabled -Dalsa=disabled \
  -Dassist-rc4=cannot  # 2024 后版本若报此选项不存在，删掉该行
ninja -C build-android && ninja -C build-android install
```

- `libass`（字幕）：meson 会探测 pkg-config；在 /tmp/ff-prefix 同级再编译 libass+fribidi+freetype+harfbuzz（各 `--host` 交叉配置，合计 +1.2MB）。**字幕是影视刚需，保留**；若只求极限体积可 `-Dlibass=disabled` 再省 1.2MB（内挂字幕全失效，不建议）。
- 产物：`/tmp/mpv-prefix/lib/libmpv.so`（mpv 会把 ffmpeg 静态链进去吗？——**不会**，上面 ffmpeg 是 shared；把两个 so 都拷出，下一步合并）。

## 4. 合并为单 libmpv.so

ffmpeg 的 `libav*.so` 一堆小 so 不适合插件包结构，合并成一个：

```bash
$CC -shared -o libmpv.so -Wl,--whole-archive \
    /tmp/ff-prefix/lib/libavcodec.a ... # 若第2步用 static 编译
```

> ponytail 提示：更省事的做法是第 2 步直接 `--enable-static --disable-shared` 编 ffmpeg（.a），
> mpv 链接静态 ffmpeg，最终只产出一个 libmpv.so——**采用此路线**（上面第 2 步若按 shared 编了，
> 改 flags 重编即可）。合并后：

```bash
$STRIP --strip-unneeded libmpv.so
ls -lh libmpv.so   # 期望 5.5–7MB；>9MB 说明裁剪没生效，回查 configure 日志
```

## 5. 替换与验证

1. 拷入 `plugin_mpv/app/src/main/jniLibs/arm64-v8a/libmpv.so`（覆盖），
   `libmedia_kit_native_event_loop.so`、`libmediakitandroidhelper.so` 不动。
2. 重新出插件包：`cd plugin_mpv && ./gradlew assembleRelease`（见 [RELEASE.md](../RELEASE.md)）。
3. 安装本体 + 新插件，回归清单：
   - Windows 侧不动（桌面仍用 media_kit 官方 so）；
   - Android 选 MPV 内核：本地 mp4 / 网络直链 mp4 / HLS m3u8 / 带 headers 源 / 倍速 / 截图 / 软硬渲切换（设置 hwRender）；
   - 黑屏回归：默认软渲有画面；开硬渲观察是否黑屏（黑屏属预期兼容性问题，保持默认关）。
4. 全过 → 更新 `pack/dist/DsPlayer-MPV-kernel-plugin-arm64.apk` + SHA-256（见 [PLUGIN-DISTRIBUTION.md](../plugin/PLUGIN-DISTRIBUTION.md)）。

## 6. 维护流程（升级 media_kit 时）

1. media_kit 升级 → 查其依赖的 libmpv 版本（`mpv/client.h` 的 `MPV_CLIENT_API_VERSION`）。
2. 自编译分支 rebase 新 mpv tag → 重跑 2–4 步 → 回归。
3. 把编译脚本固化到 `tools/build_mpv_lite/`（build_ffmpeg.sh / build_mpv.sh / README），
   做到一条命令可复现——**这是本项交付物的一部分**，不是可选项。
