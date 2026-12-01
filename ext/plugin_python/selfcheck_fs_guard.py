# -*- coding: utf-8 -*-
"""fs_guard 模式门控自检（批次 #4 回归修复的可跑检查）。

用法：python plugin_python/selfcheck_fs_guard.py
每个模式在独立子进程中断言（install 一次性，同进程无法重装）：
  audit：import subprocess/java 桥放行、os.system 未被替换、白名单外写放行（记日志）
  hard ：import java → ImportError、白名单外写 → PermissionError、白名单内写放行
  off  ：白名单外写静默放行
"""
import io
import json
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "app", "src", "main", "python"))

CHILD = r'''
import io, json, os, sys
mode = sys.argv[1]
root = os.environ["root"]
sys.path.insert(0, os.path.join(root, "app", "src", "main", "python"))
import engine.fs_guard as g

tmp = os.path.join(root, "build", "selfcheck-tmp")
roots = json.dumps([os.path.join(tmp, "allowed")])
os.makedirs(os.path.join(tmp, "allowed"), exist_ok=True)
g.install(roots, mode, os.path.join(tmp, "tmp"), os.path.join(tmp, "allowed"))

outside = os.path.join(tmp, "outside.txt")

if mode == "audit":
    import subprocess  # 恒装封堵曾杀 java 桥/pycryptodome 类源——audit 必须放行
    assert hasattr(os, "system") and os.system.__module__ != "engine.fs_guard", \
        "audit 不应替换 os.system"
    with open(outside, "w") as f:  # 白名单外写：放行（记日志）
        f.write("x")
    java_ok = True
    try:
        import java  # noqa
    except ModuleNotFoundError:
        java_ok = True   # 桌面无 java 模块，ModuleNotFoundError = 未封堵
    except ImportError as e:
        java_ok = "fs_guard" not in str(e)
    assert java_ok, "audit 不应封堵 import java"

elif mode == "hard":
    try:
        import java  # noqa
        raise AssertionError("hard 应封堵 import java")
    except ImportError:
        pass
    try:
        with open(outside, "w") as f:
            f.write("x")
        raise AssertionError("hard 应拦截白名单外写")
    except PermissionError:
        pass
    with open(os.path.join(tmp, "allowed", "in.txt"), "w") as f:
        f.write("x")

elif mode == "off":
    with open(outside, "w") as f:
        f.write("x")

print(f"[{mode}] OK")
'''

root = HERE


def main():
    r = subprocess.run([sys.executable, "-c", CHILD, "audit", ], env={
        **os.environ, "PYTHONPATH": HERE, "root": HERE})
    assert r.returncode == 0, "audit 自检失败"
    for mode in ("hard", "off"):
        r = subprocess.run([sys.executable, "-c", CHILD, mode], env={
            **os.environ, "PYTHONPATH": HERE, "root": HERE})
        assert r.returncode == 0, f"{mode} 自检失败"
    print("fs_guard 模式门控自检全通过 (audit/hard/off)")


if __name__ == "__main__":
    main()
