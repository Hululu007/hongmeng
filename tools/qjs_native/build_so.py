# -*- coding: utf-8 -*-
"""quickjs_bridge.so 一键重编（Android arm64-v8a）

背景（docs/plugin/QJS-PROCESS-ISOLATION-DESIGN.md §六·五）：
so 源码是上游 operit 项目派生（本仓 tmp/qjs/native-src/，不入 git），
本仓维护 per-context 回调补丁以根治跨 isolate SIGABRT。改动 so 后必须重编
并同步到 ext/plugin_qjs（插件 so 载体）+ 本体（若有直装副本）。

产物去向（两处都要，缺一不可）：
  1. ext/plugin_qjs/app/src/main/jniLibs/arm64-v8a/libquickjs_bridge.so（插件 APK）
  2. tmp/qjs/native.zip（源码快照，便于回溯；仅首次需重建）

用法（仓库根执行）：
  python tools/qjs_native/build_so.py            # 全流程（补丁 + configure + build + 拷贝）
  python tools/qjs_native/build_so.py --check    # 只检查环境与源码就位

环境（本机已具备）：
  - cmake + ninja：Android SDK 自带（$ANDROID_SDK/cmake/3.22.1/bin）
  - NDK：$ANDROID_SDK/ndk/27.0.12077973
  - Go：BoringSSL 源码编译需要（PATH 内）
Windows 直编链路已实测可用；Docker 方案见同目录 docker-compose.yml（可复现环境）。
"""
import argparse
import io
import os
import shutil
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SRC = os.path.join(ROOT, 'tmp', 'qjs', 'native-src')
BUILD = os.path.join(ROOT, 'tmp', 'qjs-build')
PATCH = os.path.join(ROOT, 'tools', 'qjs_native', 'patch_per_context_callbacks.py')
BRIDGE_C = os.path.join(SRC, 'bridge', 'quickjs_bridge.c')

# 落点：插件工程（插件 APK 的 so 载体）
PLUGIN_SO = os.path.join(
    ROOT, 'ext', 'plugin_qjs', 'app', 'src', 'main', 'jniLibs', 'arm64-v8a',
    'libquickjs_bridge.so')

SDK_CMAKE_BIN = '$ANDROID_SDK/cmake/3.22.1/bin'
NDK = '$ANDROID_SDK/ndk/27.0.12077973'


def run(cmd, **kw):
    print(f'$ {" ".join(cmd)}')
    r = subprocess.run(cmd, **kw)
    if r.returncode != 0:
        raise SystemExit(f'命令失败（exit {r.returncode}）')


def check_env() -> None:
    problems = []
    if not os.path.exists(BRIDGE_C):
        problems.append(
            f'源码缺失：{BRIDGE_C}\n'
            '  → so 源码不入 git（上游派生）。需先从 tmp/qjs/native.zip 解压：\n'
            '    python -c "import zipfile;zipfile.ZipFile(\'tmp/qjs/native.zip\').extractall(\'tmp/qjs\')"')
    cmake = os.path.join(SDK_CMAKE_BIN, 'cmake.exe')
    if not os.path.exists(cmake):
        problems.append(f'cmake 缺失：{cmake}（Android SDK cmake 包）')
    if not os.path.exists(os.path.join(NDK, 'build', 'cmake', 'android.toolchain.cmake')):
        problems.append(f'NDK 缺失：{NDK}')
    if shutil.which('go') is None:
        problems.append('Go 未在 PATH（BoringSSL 源码编译需要）')
    if problems:
        print('环境检查未通过：')
        for p in problems:
            print(f'  - {p}')
        raise SystemExit(1)
    print('环境检查通过（cmake/ninja/NDK/Go/源码就位）')


def main() -> None:
    ap = argparse.ArgumentParser(description='quickjs_bridge.so 一键重编')
    ap.add_argument('--check', action='store_true', help='只检查环境')
    ap.add_argument('--jobs', type=int, default=8, help='并行度（默认 8）')
    ap.add_argument('--skip-patch', action='store_true', help='跳过补丁应用')
    args = ap.parse_args()

    check_env()
    if args.check:
        return

    # 1) 应用 per-context 补丁（幂等）
    if not args.skip_patch:
        run([sys.executable, PATCH, BRIDGE_C])

    # 2) configure（cmake + ninja 来自 Android SDK，避开宿主 PATH 缺失）
    env = dict(os.environ)
    env['PATH'] = SDK_CMAKE_BIN.replace('/', os.sep) + os.pathsep + env.get('PATH', '')
    if os.path.exists(BUILD):
        shutil.rmtree(BUILD, ignore_errors=True)
    os.makedirs(BUILD, exist_ok=True)
    run([
        os.path.join(SDK_CMAKE_BIN, 'cmake.exe'),
        '-S', SRC.replace('/', '\\'), '-B', BUILD.replace('/', '\\'), '-G', 'Ninja',
        '-DCMAKE_BUILD_TYPE=Release',
        f'-DCMAKE_TOOLCHAIN_FILE={NDK}/build/cmake/android.toolchain.cmake',
        '-DCMAKE_ANDROID_ARCH_ABI=arm64-v8a',
        '-DANDROID_ABI=arm64-v8a',
        '-DANDROID_PLATFORM=android-24',
        '-DQJS_USE_BORINGSSL_SOURCE=ON',
    ], env=env)

    # 3) build
    run([os.path.join(SDK_CMAKE_BIN, 'cmake.exe'),
         '--build', BUILD.replace('/', '\\'), '-j', str(args.jobs)], env=env)

    # 4) 拷贝到插件工程
    built = os.path.join(BUILD, 'libquickjs_bridge.so')
    if not os.path.exists(built):
        # 某些配置下产物在子目录
        for base, _dirs, files in os.walk(BUILD):
            if 'libquickjs_bridge.so' in files:
                built = os.path.join(base, 'libquickjs_bridge.so')
                break
    if not os.path.exists(built):
        raise SystemExit('未找到编译产物 libquickjs_bridge.so')
    os.makedirs(os.path.dirname(PLUGIN_SO), exist_ok=True)
    shutil.copy2(built, PLUGIN_SO)
    size = os.path.getsize(PLUGIN_SO)
    print(f'\n[OK] 产物已就位：{PLUGIN_SO}（{size} B）')

    # 5) ABI 闸门（防「新 so + 旧 Dart」错配 → 启动崩溃，2026-09-20 事故）
    run([sys.executable, os.path.join(
        ROOT, 'tools', 'qjs_native', 'check_abi_compat.py')])

    print('后续：')
    print('  1) 重出插件 APK：cd ext/plugin_qjs && ./gradlew assembleRelease')
    print('  2) 拷到 pack/dist/：DsPlayer-QJS-plugin-<版本>-arm64.apk')
    print('  3) 本体若有直装副本（tmp/qjs 导入用）同步更新')
    print('  ⚠️ 改了 so 导出函数的签名 = 改 ABI：必须同时升本体版本并出包，'
          '否则旧本体加载新 so 会 SIGSEGV 启动崩溃（2026-09-20 事故）')


if __name__ == '__main__':
    main()
