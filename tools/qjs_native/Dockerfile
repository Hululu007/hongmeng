# quickjs_bridge.so 交叉编译镜像（Android arm64-v8a）
#
# 依赖：NDK（宿主挂载）+ Go（BoringSSL 源码编译）+ cmake/ninja/clang。
# 见 tools/qjs_native/docker-compose.yml 的用法说明。
FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential \
        cmake \
        ninja-build \
        git \
        curl \
        ca-certificates \
        python3 \
        file \
    && rm -rf /var/lib/apt/lists/*

# Go：BoringSSL 生成汇编/表格需要（>=1.20；用官方 tarball 保证版本可控）
ARG GO_VERSION=1.23.4
RUN curl -fsSL "https://go.dev/dl/go${GO_VERSION}.linux-amd64.tar.gz" -o /tmp/go.tgz \
    && tar -C /usr/local -xzf /tmp/go.tgz \
    && rm /tmp/go.tgz \
    && /usr/local/go/bin/go version

ENV PATH="/usr/local/go/bin:${PATH}"

# NDK 由 compose 挂载到 /opt/android-ndk（不在此下载，省 1GB+）
WORKDIR /src
