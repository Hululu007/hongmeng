# -*- coding: utf-8 -*-
"""py 源一键编译：明文 .py → .pyc + 侧车元数据 json

docs/plugin/PY-SOURCE-PROTECT-RESEARCH.md §四（路线 A）。源作者/平台方跑一次，
产出可直接放进 sdcard/dsplayer/spider/hipy/ 或上传分发的二进制源。

产出（与输入同 stem）：
  <stem>.pyc     CPython 3.12 字节码（magic 与插件 componentVersion 3.12.12 对齐）
  <stem>.json    @header 元数据侧车（二进制源 docstring 不可读，三开关/类型/图标
                 由此承载；字段集与 App 端 PyFileHeaderMeta.fromJson 对称）

用法：
  python tools/pack_py_source.py <源.py> [更多.py ...] [-o 输出目录]
  python tools/pack_py_source.py --check <源.py>      # 只校验可编译 + 打印元数据
  python tools/pack_py_source.py --verify             # 打印运行环境的 pyc magic

注意：
- **必须用 Python 3.12.x 编译**（magic number 与 minor 版本绑定；插件升 Python
  后存量 pyc 全失效，需重编译——研究报告 §六风险表已列）
- 编译保留 docstring（optimize=-1 即默认档，不剥离注释/docstring；docstring 在
  pyc 里明文可见属已知特性，T1/T2 防护不受影响）
"""
import argparse
import json
import os
import py_compile
import re
import sys

# CPython 3.12 magic（头部四字节）；与 Dart 侧 PyBinarySource.pycMagic312 同源
PYC_MAGIC_312 = b"\xcb\x0d\x0d\x0a"


def magic_of(pyc_path: str) -> bytes:
    with open(pyc_path, "rb") as f:
        return f.read(4)


# ============ @header 解析（对齐 App 端 PyFileHeader.parse 语义） ============


def find_header_call(text: str):
    """定位文件开头 docstring 里的 @header(...)，返回圆括号内正文。

    语义对齐 Dart 侧：docstring 前允许连续 `#` 注释行；balance 数的是
    @header( 的**圆括号**（数花括号会在嵌套对象上失衡）；跳过字符串与
    `#` 注释。
    """
    m = re.match(r"^\s*(?:#[^\n]*\n\s*)*\"\"\"([\s\S]*?)\"\"\"", text)
    if not m:
        return None
    comment = m.group(0)
    idx = comment.find("@header(")
    if idx == -1:
        return None
    open_paren = idx + len("@header(") - 1
    end = _find_block_end(comment, open_paren)
    if end == -1:
        return None
    return comment[open_paren + 1:end].strip()


def _find_block_end(text: str, open_idx: int) -> int:
    balance = 1
    i = open_idx + 1
    n = len(text)
    while i < n:
        ch = text[i]
        if ch in "\"'":
            quote = ch
            i += 1
            while i < n:
                c = text[i]
                if c == "\\":
                    i += 2
                elif c == quote:
                    i += 1
                    break
                else:
                    i += 1
        elif ch == "#" and (i == 0 or text[i - 1] == "\n"):
            # py 注释到行尾
            nl = text.find("\n", i)
            i = n if nl == -1 else nl
        elif ch == "(":
            balance += 1
            i += 1
        elif ch == ")":
            balance -= 1
            if balance == 0:
                return i
            i += 1
        else:
            i += 1
    return -1


class _JsLiteralParser:
    """@header 的 JS 对象字面量 → Python dict。

    不用正则替换：drpy 生态的 @header 有裸中文键（`类型: '动漫'`）与含 `//`
    的 URL（`'https://x/y.png'`），正则会把 URL 里的 `//` 当注释剥掉
    （2026-09-20 实测踩到）。这里按字符扫描，字符串内不做任何注释/分隔处理。
    支持：裸键（含中文）/带引号键、字符串、数字、布尔、null、嵌套对象/数组。
    """

    def __init__(self, s: str):
        self.s = s
        self.i = 0

    def skip_ws(self):
        while self.i < len(self.s):
            c = self.s[self.i]
            if c in " \t\r\n":
                self.i += 1
            elif self.s.startswith("//", self.i):
                j = self.s.find("\n", self.i)
                self.i = len(self.s) if j < 0 else j
            elif self.s.startswith("/*", self.i):
                j = self.s.find("*/", self.i + 2)
                self.i = len(self.s) if j < 0 else j + 2
            else:
                return

    def parse_string(self) -> str:
        quote = self.s[self.i]
        self.i += 1
        buf = []
        escapes = {"n": "\n", "t": "\t", "r": "\r", "\\": "\\", '"': '"', "'": "'", "/": "/"}
        while self.i < len(self.s):
            c = self.s[self.i]
            if c == "\\":
                nxt = self.s[self.i + 1] if self.i + 1 < len(self.s) else ""
                buf.append(escapes.get(nxt, nxt))
                self.i += 2
                continue
            if c == quote:
                self.i += 1
                break
            buf.append(c)
            self.i += 1
        return "".join(buf)

    def parse_key(self):
        self.skip_ws()
        if self.i >= len(self.s):
            return None
        if self.s[self.i] in "\"'":
            return self.parse_string()
        m = re.match(r"[^\s:,}\]]+", self.s[self.i:])
        if not m:
            self.i += 1
            return None
        self.i += m.end()
        return m.group(0)

    def parse_value(self):
        self.skip_ws()
        if self.i >= len(self.s):
            return None
        c = self.s[self.i]
        if c == "{":
            return self.parse_object()
        if c == "[":
            return self.parse_array()
        if c in "\"'":
            return self.parse_string()
        m = re.match(r"[^,}\]]+", self.s[self.i:])
        raw = (m.group(0) if m else "").strip()
        if m:
            self.i += m.end()
        if raw in ("true", "True"):
            return True
        if raw in ("false", "False"):
            return False
        if raw in ("null", "undefined", "None", ""):
            return None
        try:
            return int(raw)
        except ValueError:
            pass
        try:
            return float(raw)
        except ValueError:
            pass
        return raw

    def parse_object(self) -> dict:
        self.i += 1  # {
        obj = {}
        while True:
            self.skip_ws()
            if self.i >= len(self.s):
                break
            if self.s[self.i] == "}":
                self.i += 1
                break
            key = self.parse_key()
            if key is None:
                continue
            self.skip_ws()
            if self.i < len(self.s) and self.s[self.i] == ":":
                self.i += 1
                obj[key] = self.parse_value()
            else:
                obj[key] = None
            self.skip_ws()
            if self.i < len(self.s) and self.s[self.i] == ",":
                self.i += 1
        return obj

    def parse_array(self) -> list:
        self.i += 1  # [
        arr = []
        while True:
            self.skip_ws()
            if self.i >= len(self.s):
                break
            if self.s[self.i] == "]":
                self.i += 1
                break
            arr.append(self.parse_value())
            self.skip_ws()
            if self.i < len(self.s) and self.s[self.i] == ",":
                self.i += 1
        return arr

    def parse(self):
        self.skip_ws()
        if self.i < len(self.s) and self.s[self.i] == "{":
            return self.parse_object()
        return None


def parse_header_meta(text: str):
    """→ dict（与 PyFileHeaderMeta.toJson 同字段集），无声明返回 None"""
    body = find_header_call(text)
    if body is None:
        return None
    try:
        obj = _JsLiteralParser(body).parse()
    except Exception:
        return None
    if not isinstance(obj, dict):
        return None

    def flag(v):
        if v is None:
            return None
        if isinstance(v, bool):
            return 1 if v else 0
        if isinstance(v, (int, float)):
            return 1 if v else 0
        s = str(v)
        if s == "1" or s.lower() == "true":
            return 1
        if s == "0" or s.lower() == "false":
            return 0
        return None

    out = {}
    for k in ("searchable", "quickSearch", "filterable"):
        v = flag(obj.get(k))
        if v is not None:
            out[k] = v
    if obj.get("title"):
        out["title"] = str(obj["title"])
    if obj.get("类型"):
        out["category"] = str(obj["类型"])
    logo = obj.get("logo") or obj.get("icon")
    if logo:
        out["logo"] = str(logo)
    if obj.get("lang"):
        out["lang"] = str(obj["lang"])
    return out


# ============ 编译 ============


def compile_source(src: str, out_dir: str):
    """编译一个源 → (pyc 路径, 侧车路径, 元数据 dict|None)"""
    stem = os.path.splitext(os.path.basename(src))[0]
    os.makedirs(out_dir, exist_ok=True)
    pyc_path = os.path.join(out_dir, stem + ".pyc")
    # optimize=-1 = 默认档（保留 docstring/assert）
    py_compile.compile(src, cfile=pyc_path, dfile=os.path.basename(src), optimize=-1)

    magic = magic_of(pyc_path)
    if magic != PYC_MAGIC_312:
        raise SystemExit(
            f"编译产物 magic={magic.hex(' ')} 与 Python 3.12（{PYC_MAGIC_312.hex(' ')}）不符："
            f"当前解释器 {sys.version.split()[0]}。请用 Python 3.12.x 编译。"
        )

    text = open(src, encoding="utf-8").read()
    meta = parse_header_meta(text)
    json_path = os.path.join(out_dir, stem + ".json")
    with open(json_path, "w", encoding="utf-8") as f:
        json.dump(meta or {}, f, ensure_ascii=False, indent=2)
        f.write("\n")
    return pyc_path, json_path, meta


def main():
    ap = argparse.ArgumentParser(description="py 源一键编译（.py → .pyc + 侧车 json）")
    ap.add_argument("sources", nargs="*", help="源 .py 文件（可多个；支持通配符展开）")
    ap.add_argument("-o", "--out", default="", help="输出目录（默认与源同目录）")
    ap.add_argument("--check", action="store_true", help="只校验 + 打印元数据，不落盘")
    ap.add_argument("--verify", action="store_true", help="打印运行环境 pyc magic")
    args = ap.parse_args()

    if args.verify:
        import importlib.util
        magic = importlib.util.MAGIC_NUMBER
        print(
            f"Python {sys.version.split()[0]}  magic={magic.hex(' ')}  "
            f"{'✓ 与插件 3.12 对齐' if magic == PYC_MAGIC_312 else '✗ 与插件 3.12 不符，请换 3.12.x'}"
        )
        return

    if not args.sources:
        ap.print_help()
        return

    total = 0
    for src in args.sources:
        if not os.path.isfile(src):
            print(f"跳过（不存在）：{src}")
            continue
        text = open(src, encoding="utf-8").read()
        meta = parse_header_meta(text)
        if args.check:
            print(f"{src}")
            print(f"  @header: {json.dumps(meta, ensure_ascii=False) if meta else '（无声明，将回退默认元数据：三开关全关）'}")
            total += 1
            continue
        out_dir = args.out or os.path.dirname(os.path.abspath(src))
        pyc, js, meta = compile_source(src, out_dir)
        size = os.path.getsize(pyc)
        print(f"{src}")
        print(f"  → {pyc}  ({size} B)")
        print(f"  → {js}  {json.dumps(meta, ensure_ascii=False) if meta else '{}'}")
        total += 1

    if not args.check and total:
        print(f"\n完成 {total} 个源。把 .pyc 与同名 .json 一起放进 "
              f"sdcard/dsplayer/spider/hipy/ 即可（App 端按 magic 自动识别）。")


if __name__ == "__main__":
    main()
