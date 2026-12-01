# -*- coding: utf-8 -*-
"""binary 插件包打包（DsPlayer 专用，源头只读）。

用法：python tools/pack_binary_zip.py <binary插件源目录> <输出zip>

行为：
- 读 <源目录>/plugin.json **原样内容**，只在内存中增补 DsPlayer 消费所需的
  三个字段（installMode / portField / healthCheck，源头文件零改动）；
- bin/ 只放 **android（arm64）** 一个二进制——zip 是给 DsPlayer Android 端
  用的，其余平台项不带上（减体积；桌面通道另打包）；
- 输出 zip（plugin.json 在根、二进制在 bin/），导入端会补执行位与魔数校验。

换下一个 binary 插件时改 PATCH_META 与 BIN_FILE 两个常量即可。
"""
import io
import json
import os
import sys
import zipfile

# —— mediaProxy 专属配置 ——
BIN_FILE = "mediaProxy-android"          # 包内 bin/ 只放这一个（arm64 ELF）
PATCH_META = {                            # DsPlayer 消费所需增补字段（仅缺失时补）
    "installMode": "import",
    "portField": "-port",
    "healthCheck": {"type": "http", "path": "/", "port": 5575, "timeoutMs": 3000},
}


def main(src_dir: str, out_zip: str) -> None:
    src_meta_path = os.path.join(src_dir, "plugin.json")
    with io.open(src_meta_path, encoding="utf-8") as f:
        meta = json.load(f)               # 只读，绝不写回源目录
    if meta.get("runtime") != "binary":
        raise SystemExit("plugin.json runtime != binary，不是 binary 插件目录")
    binaries = meta.get("binaries", {})
    if binaries.get("android") != BIN_FILE:
        raise SystemExit(f"binaries.android 项缺失或不为 {BIN_FILE}")

    for k, v in PATCH_META.items():
        meta.setdefault(k, v)             # 增补只发生在内存副本

    if os.path.exists(out_zip):
        os.remove(out_zip)
    with zipfile.ZipFile(out_zip, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr("plugin.json", json.dumps(meta, ensure_ascii=False, indent=2) + "\n")
        z.write(os.path.join(src_dir, BIN_FILE), "bin/" + BIN_FILE)

    with zipfile.ZipFile(out_zip) as z:
        for i in z.infolist():
            print(f"  {i.filename}  {i.file_size}")
    print(f"written {out_zip}")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    main(sys.argv[1], sys.argv[2])
