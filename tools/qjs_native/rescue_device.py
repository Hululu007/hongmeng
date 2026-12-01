# -*- coding: utf-8 -*-
"""真机救援：用新 release 包覆盖安装（修复 so ABI 不兼容导致的启动崩溃）

事件（2026-09-20）：qjs_bridge.so 重编时 ABI 不向下兼容
（qjs_set_callbacks 从 3 参数变 4 参数），而真机本体还是旧版本 Dart 代码
→ 按旧签名调用新 so → 参数错位 → SIGSEGV，app 启动即崩且无法自行恢复
（崩溃发生在启动早期，用户无 UI 可操作）。

救援（覆盖安装即可，**不卸载**——Hive 数据/存储授权全保留）：
1. 构建含新 Dart 代码的 release APK（新 Dart 按 4 参数调用，与 so 匹配）
2. adb install -r 覆盖安装（同签名，数据保留）
3. 验证启动

用法：
  python tools/qjs_native/rescue_device.py            # 全流程
  python tools/qjs_native/rescue_device.py --check    # 只查设备与包状态
"""
import argparse
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
ADB = 'adb'
APK = os.path.join(ROOT, 'build', 'app', 'outputs', 'flutter-apk',
                   'app-release.apk')
PKG = 'com.dsplayer.ds_player'


def adb(serial, *args, check=True):
    cmd = [ADB, '-s', serial] + list(args)
    r = subprocess.run(cmd, capture_output=True, text=True, encoding='utf-8',
                       errors='replace')
    if check and r.returncode != 0:
        print(f'[warn] {" ".join(cmd)} → {r.returncode}')
        if r.stderr:
            print(f'       {r.stderr.strip()[:200]}')
    return r


def find_device() -> str:
    """优先 mDNS 荣耀机（AG8HUT4C），否则第一个非模拟器设备"""
    r = subprocess.run([ADB, 'devices'], capture_output=True, text=True,
                       encoding='utf-8', errors='replace')
    lines = [l.split('\t')[0] for l in r.stdout.splitlines()[1:]
             if '\tdevice' in l]
    for d in lines:
        if 'AG8HUT4C' in d:
            return d
    for d in lines:
        if 'emulator' not in d and '5555' not in d:
            return d
    return lines[0] if lines else ''


def main() -> None:
    ap = argparse.ArgumentParser(description='真机救援：覆盖安装修复启动崩溃')
    ap.add_argument('--check', action='store_true', help='只检查状态')
    ap.add_argument('--serial', default='', help='指定设备 serial')
    args = ap.parse_args()

    serial = args.serial or find_device()
    if not serial:
        raise SystemExit('未发现设备（检查 adb devices / 无线调试连接）')
    print(f'设备: {serial}')
    print(adb(serial, 'shell', 'getprop', 'ro.product.model').stdout.strip())

    # 现状：包在否 / 版本 / 前台状态
    installed = PKG in adb(serial, 'shell', 'pm', 'list', 'packages', PKG).stdout
    print(f'{PKG} 已安装: {installed}')
    if installed:
        ver = adb(serial, 'shell', 'dumpsys', 'package', PKG).stdout
        for line in ver.splitlines():
            if 'versionName' in line:
                print(f'  当前版本: {line.strip()}')
                break

    if args.check:
        return

    if not os.path.exists(APK):
        raise SystemExit(
            f'救援包不存在：{APK}\n'
            '  先构建：flutter build apk --release --target-platform android-arm64 --no-pub')

    size = os.path.getsize(APK)
    import time
    print(f'救援包: {APK}（{size} B，{time.strftime("%Y-%m-%d %H:%M", time.localtime(os.path.getmtime(APK)))}）')

    # 覆盖安装（-r 保留数据）
    print('覆盖安装中（保留数据）…')
    r = adb(serial, 'install', '-r', APK, check=False)
    print(r.stdout.strip() or r.stderr.strip())
    if 'Success' not in (r.stdout + r.stderr):
        raise SystemExit('安装失败——检查签名一致性与设备授权')

    # 启动验证
    print('启动 app…')
    adb(serial, 'shell', 'am', 'force-stop', PKG)
    time.sleep(2)
    adb(serial, 'shell', 'am', 'start', '-n', f'{PKG}/com.dsplayer.ds_player.MainActivity')
    time.sleep(12)
    ps = adb(serial, 'shell', 'ps', '-A').stdout
    alive = PKG in ps
    print(f'启动结果: {"✅ 进程存活（救援成功）" if alive else "❌ 进程消失（仍需排查）"}')
    if not alive:
        print('  取证：dumpsys dropbox --print | grep -A 30 ds_player')


if __name__ == '__main__':
    main()
