#!/usr/bin/env bash
# 精简 ffmpeg 交叉编译（Android arm64）—— docs/player/BUILD-MPV-LITE.md §2
# 用法: 在 WSL2(Ubuntu 24.04) 中: NDK=~/android-ndk-r27c ./build_ffmpeg.sh
# 产物: /tmp/ff-prefix/lib/libav*.a（静态库，供 mpv 链接合并为单 libmpv.so）
set -euo pipefail

: "${NDK:?请先 export NDK=~/android-ndk-r27c}"
TOOLCHAIN="$NDK/toolchains/llvm/prebuilt/linux-x86_64"
CC="$TOOLCHAIN/bin/aarch64-linux-android21-clang"
CXX="$TOOLCHAIN/bin/aarch64-linux-android21-clang++"
AR="$TOOLCHAIN/bin/llvm-ar"
STRIP="$TOOLCHAIN/bin/llvm-strip"
NM="$TOOLCHAIN/bin/llvm-nm"
PREFIX="${PREFIX:-/tmp/ff-prefix}"
FFMPEG_TAG="${FFMPEG_TAG:-n7.1}"

# sudo apt install -y git make pkg-config yasm nasm python3 meson
rm -rf /tmp/ffmpeg-src
git clone --depth 1 --branch "$FFMPEG_TAG" https://git.ffmpeg.org/ffmpeg.git /tmp/ffmpeg-src
cd /tmp/ffmpeg-src

# 裁剪口径（影视站直链基本全覆盖；想再省 1MB 去掉 av1,ac3/eac3，见文档权衡）
./configure \
  --enable-cross-compile --target-os=android --arch=aarch64 \
  --cc="$CC" --cxx="$CXX" --ar="$AR" --strip="$STRIP" --nm="$NM" \
  --prefix="$PREFIX" --enable-static --disable-shared --disable-programs \
  --disable-doc --disable-debug --disable-avdevice --disable-postproc \
  --disable-everything \
  --enable-demuxer=mov,matroska,webm,mpegts,hls,flv,avi,asf,ogg,wav,aac,mp3,concat \
  --enable-decoder=h264,hevc,mpeg4,mpeg2video,vp8,vp9,av1,aac,mp3,flac,opus,vorbis,ac3,eac3,pcm_s16le \
  --enable-protocol=file,http,https,tcp,tls,hls \
  --enable-parser=h264,hevc,mpeg4video,aac,ac3,opus,vorbis \
  --enable-bsf=aac_adtstoacs,h264_mp4toannexb,hevc_mp4toannexb \
  --enable-network --enable-pic

make -j"$(nproc)"
make install

echo "== ffmpeg 裁剪编译完成: $PREFIX/lib =="
ls -lh "$PREFIX/lib"
