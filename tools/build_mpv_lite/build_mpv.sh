#!/usr/bin/env bash
# 精简 mpv (libmpv) 交叉编译并合并为单 libmpv.so —— docs/player/BUILD-MPV-LITE.md §3–4
# 前置: 先跑 ./build_ffmpeg.sh（静态 .a 在 /tmp/ff-prefix）
# 用法: NDK=~/android-ndk-r27c ./build_mpv.sh
# 产物: ./libmpv.so（期望 5.5–7MB；>9MB 说明裁剪没生效，回查 configure 日志）
set -euo pipefail

: "${NDK:?请先 export NDK=~/android-ndk-r27c}"
: "${SKIP_FFMPEG_CHECK:-}"
TOOLCHAIN="$NDK/toolchains/llvm/prebuilt/linux-x86_64"
CC="$TOOLCHAIN/bin/aarch64-linux-android21-clang"
CXX="$TOOLCHAIN/bin/aarch64-linux-android21-clang++"
AR="$TOOLCHAIN/bin/llvm-ar"
STRIP="$TOOLCHAIN/bin/llvm-strip"
FF_PREFIX="${FF_PREFIX:-/tmp/ff-prefix}"
MPV_TAG="${MPV_TAG:-v0.37.0}"
OUT="${OUT:-$(pwd)/libmpv.so}"

[ -f "$FF_PREFIX/lib/libavcodec.a" ] || {
  echo "缺少 $FF_PREFIX/lib/libavcodec.a —— 先运行 ./build_ffmpeg.sh"
  exit 1
}

rm -rf /tmp/mpv-src
git clone --depth 1 --branch "$MPV_TAG" https://github.com/mpv-player/mpv.git /tmp/mpv-src
cd /tmp/mpv-src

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
c_args = ['-DANDROID', '-fPIC', "-I$FF_PREFIX/include"]
cpp_args = ['-DANDROID', '-fPIC', "-I$FF_PREFIX/include"]
c_link_args = ['-fPIC', "-L$FF_PREFIX/lib"]
cpp_link_args = ['-fPIC', "-L$FF_PREFIX/lib"]
EOF
) \
  -Dcplayer=false -Dlibmpv=true -Dgpl=false \
  -Dlua=disabled -Djavascript=disabled -Dcdda=disabled -Ddvbin=disabled \
  -Dlibarchive=disabled -Dmanpages=disabled -Dvulkan=disabled \
  -Dgl=enabled -Degl-device=enabled -Ddrm=disabled \
  -Dzlib=enabled -Diconv=disabled -Dsdl2=disabled -Djack=disabled \
  -Dopenal=disabled -Dpulse=disabled -Dalsa=disabled

ninja -C build-android

# 合并为单 libmpv.so（mpv 静态链入 ffmpeg 的 .a）
mkdir -p /tmp/mpv-merge
cp build-android/libmpv.so /tmp/mpv-merge/libmpv.so

echo "== 验证 ffmpeg 符号已链入 =="
if ! "$TOOLCHAIN/bin/llvm-nm" -D /tmp/mpv-merge/libmpv.so | grep -q av_codec_iterate; then
  echo "ffmpeg 未静态链入（mpv 产物引用了外部 .so）——检查 meson 日志的依赖探测"
  exit 1
fi

"$STRIP" --strip-unneeded /tmp/mpv-merge/libmpv.so
cp /tmp/mpv-merge/libmpv.so "$OUT"
ls -lh "$OUT"

echo "== 下一步（人工）=="
echo "1. cp $OUT ../jniLibs/arm64-v8a/libmpv.so  （替换 plugin_mpv 内的官方 so）"
echo "2. cd plugin_mpv && ./gradlew assembleRelease  （见 docs/RELEASE.md）"
echo "3. 回归清单见 docs/player/BUILD-MPV-LITE.md §5（本地 mp4/网络直链/HLS/headers/倍速/软硬渲）"
