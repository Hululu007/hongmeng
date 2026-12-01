# -*- coding: utf-8 -*-
"""runtime 运行时插件包打包（binary-runtime 专用，批次 #6/#7）。

用法：python tools/pack_runtime_zip.py

内嵌 PHP 1.3.0 配置（php7 静态单文件 + t4_demo 站点源种子）。材料来源：
- 二进制 tmp/binary/php7/php（aarch64 静态 ELF，用户提供）
- t4_demo 源码 plugins/php-runtime/t4_demo/（2026-09-19 todo4#5 起源码入仓，2026-09-29 迁 plugins/：
  index.php 页面化 + config.php 扫 php/ 子目录 + php/README 引导）

产出 zip 结构：plugin.json（根）+ bin/php + t4_demo/**。导入端
（installFromEntries）对 runtime 包整包解压 + 声明二进制（binaries.android）
补执行位，落位后为 plugins/php/bin/php + plugins/php/t4_demo/。
t4_demo 是种子：「示例」导入 T4-PHP 预置时由 services_tab 释放到
sdcard/dsplayer/server/php/t4_demo/（已存在不覆盖），docroot 指 sdcard，
用户可直接加改自己的 php 源。
"""
import json
import os
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PHP7_BIN = os.path.join(ROOT, 'tmp', 'binary', 'php7', 'php')
SRC_DIR = os.path.join(ROOT, 'plugins', 'php-runtime', 't4_demo')
OUT_ZIP = os.path.join(
    ROOT, 'pack', 'dist', 'DsPlayer-PHP-runtime-plugin-1.3.2-arm64.zip')

META = {
    "name": "php",
    "title": "PHP",
    "version": "1.3.2",
    "desc": "PHP 7 运行时（Android arm64 静态单文件）+ t4_demo 站点源种子"
            "（T4-PHP 预置导入时释放到 sdcard，docroot 指 sdcard 可加改源）。"
            "1.3.2：t4_demo BaseSpider 代理统一——getProxyUrl() 拿本源代理基址"
            "（php -S 通道自感知自身脚本端点）+ localProxy($params) 钩子与"
            " do=proxy 分发（五元组契约直出）。本身不启动服务，作为运行时供"
            "「服务」页引用。",
    "author": "DsPlayer",
    "runtime": "binary-runtime",
    "binaries": {"android": "php"},
}


def main() -> None:
    if not os.path.isfile(PHP7_BIN):
        raise SystemExit(f'php7 二进制不存在: {PHP7_BIN}')
    if not os.path.isdir(SRC_DIR):
        raise SystemExit(f't4_demo 源码目录不存在: {SRC_DIR}')
    with open(PHP7_BIN, 'rb') as f:
        php_bin = f.read()
    if php_bin[:4] != b'\x7fELF':
        raise SystemExit('php7 二进制不是 ELF（魔数不符）')

    # 递归收集 t4_demo 源码（含 php/ 子目录与 lib/）
    src_entries = []
    for dirpath, _dirnames, filenames in os.walk(SRC_DIR):
        for fn in filenames:
            full = os.path.join(dirpath, fn)
            rel = os.path.relpath(full, SRC_DIR).replace(os.sep, '/')
            src_entries.append((rel, full))
    if not any(rel == 'index.php' for rel, _ in src_entries):
        raise SystemExit('源码目录缺 index.php（材料不完整）')

    if os.path.exists(OUT_ZIP):
        os.remove(OUT_ZIP)
    with zipfile.ZipFile(OUT_ZIP, 'w', zipfile.ZIP_DEFLATED) as z:
        z.writestr('plugin.json',
                   json.dumps(META, ensure_ascii=False, indent=2) + '\n')
        z.writestr('bin/php', php_bin)
        for rel, full in sorted(src_entries):
            z.write(full, f't4_demo/{rel}')
    with zipfile.ZipFile(OUT_ZIP) as z:
        bad = z.testzip()
        if bad is not None:
            raise SystemExit(f'zip 校验失败：{bad}')
        for i in z.infolist():
            print(f'  {i.filename}  {i.file_size}')
    print(f'written {OUT_ZIP}')


if __name__ == '__main__':
    main()
