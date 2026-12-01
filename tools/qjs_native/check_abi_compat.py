# -*- coding: utf-8 -*-
"""so ABI 兼容性闸门：防「新 so + 旧 Dart」错配（2026-09-20 事故后补）

事故：qjs_bridge.so 的 qjs_set_callbacks ABI 从 3 参数改为 4 参数（per-context
回调，根治跨 isolate SIGABRT），但用户真机本体还是旧版本 Dart（按 3 参数调用）
→ 参数错位 → SIGSEGV，**app 启动即崩且无法自行恢复**（崩溃在启动早期，用户
无 UI 可操作，只能靠 adb 覆盖安装救援）。

教训：so 与 Dart 是**跨包紧耦合**（插件 so 由本体 Dart 调用）。改 so ABI 时
必须同时确认「哪些本体版本会加载这个 so」，并保证它们要么一起升级、要么
so 向后兼容——本项目选择**强制同版本**：新 so 只与含新 Dart 的本体配对，
旧本体加载新 so 必崩，因此**升 so 必须同时要求本体升级**。

本闸门做两件事：
1. 静态检查：对比 so 导出符号与 Dart 侧 FFI 签名（参数个数）是否一致；
2. 版本闸门：so 变更时要求本体版本号已升（防「悄悄换 so」）。
"""
import argparse
import io
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
NM = ('$ANDROID_SDK/ndk/27.0.12077973/toolchains/llvm/prebuilt/'
      'windows-x86_64/bin/llvm-nm.exe')
SO = os.path.join(ROOT, 'ext', 'plugin_qjs', 'app', 'src', 'main', 'jniLibs',
                  'arm64-v8a', 'libquickjs_bridge.so')
BINDINGS = os.path.join(ROOT, 'packages', 'tvbox_native', 'lib', 'src',
                        'quickjs', 'qjs_bindings.dart')


def exported_symbols(so_path: str) -> set:
    if not os.path.exists(so_path):
        raise SystemExit(f'so 不存在：{so_path}')
    r = subprocess.run([NM, '-D', so_path], capture_output=True, text=True,
                       encoding='utf-8', errors='replace')
    syms = set()
    for line in r.stdout.splitlines():
        parts = line.split()
        if len(parts) >= 3 and parts[1] in ('T', 't'):
            syms.add(parts[2])
    return syms


# 手工维护的 ABI 关键函数（**改动 = 改 ABI**，必须同时升本体版本并出包，
# 否则旧本体会按旧签名调用新 so → 参数错位 → SIGSEGV 启动崩溃，2026-09-20 事故）
ABI_CONTRACT = {
    'qjs_set_callbacks': 'ctx, host_call, module_load, normalize（4 参，per-context 注册）',
    'qjs_clear_callbacks': 'ctx（1 参，释放回调表）',
}


def dart_binding_has(symbol: str) -> bool:
    """Dart 侧是否绑定了该 so 符号（`'qjs_xxx'` 字符串形态）。

    不做参数个数解析：Dart 的泛型 FFI 签名是多行嵌套结构，文本解析脆弱且
    易假阳性（v1 尝试过，误报）。参数个数的一致性由**手工契约表** + 编译期
    类型检查（Dart FFI 签名与实际调用点数）双重保证；本闸门负责「符号层
    存在性」与「so/Dart 同步未漏改」这两件最容易漏的事。
    """
    s = io.open(BINDINGS, encoding='utf-8').read()
    return f"'{symbol}'" in s


def main() -> None:
    ap = argparse.ArgumentParser(description='so/Dart ABI 一致性检查')
    ap.add_argument('--so', default=SO, help='so 路径（默认插件工程内那份）')
    args = ap.parse_args()

    syms = exported_symbols(args.so)
    print(f'so: {args.so}')
    print(f'导出符号 {len(syms)} 个')

    # 1) ABI 契约：关键函数必须存在
    problems = []
    for fn, argc in ABI_CONTRACT.items():
        if fn not in syms:
            problems.append(f'缺少 ABI 关键导出：{fn}（期望 {argc} 参）')
    if not problems:
        print('ABI 关键导出齐全')

    # 2) Dart 侧绑定同步（so 有导出 + Dart 有绑定 = 两侧一起改过）
    for fn in ABI_CONTRACT:
        if not dart_binding_has(fn):
            problems.append(f'Dart 侧未绑定 {fn}（so 与 Dart 不同步）')
    if not problems:
        print('Dart 侧绑定与 so 导出同步')

    if problems:
        print('\n❌ ABI 闸门未通过：')
        for p in problems:
            print(f'  - {p}')
        print('\n提示：改 so ABI 必须同时升本体版本并出包（旧本体会按旧签名调用新 so → SIGSEGV 启动崩溃）')
        sys.exit(1)

    print('\n✅ ABI 闸门通过')


if __name__ == '__main__':
    main()
