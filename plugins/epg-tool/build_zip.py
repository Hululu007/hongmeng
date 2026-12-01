#!/usr/bin/env python3
"""epg-tool 服务包打包脚本：vendor/（上游 iptv-tool EPG 核心）+ router.php
（DsPlayer 引导层）+ server.json → 市场发布 zip。

用法（任意目录执行均可）：
    python plugins/epg-tool/build_zip.py [版本号]     # 默认 1.0.0

产物：pack/dist/epg-tool-<版本>.zip

包结构（解压端 MarketManager.installServerPackage，runtime=php；生态惯例
= zip 内含 workDir 顶层目录，解压落 server/php/<workDir>/）：
    server.json          安装指令（runtime/workDir/entry/port/autoStart）
    epg-tool/
      router.php         DsPlayer 引导层（建表/短路由/数据自愈）
      index.php …        上游查询入口（GPL-2.0，逐字不改）
      assets/…           上游 assets 裁剪（opencc + 三个默认配置；web-ui 13MB 全裁）
      LICENSE.iptv-tool.txt  上游 GPL-2.0 全文（分发合规）

裁剪清单（相对上游 epg/ 20MB / 815 文件）：
- 保留：6 个核心 php（index/public/update/scraper/proxy/check）+ assets/opencc
  （繁简转换，public.php 硬依赖）+ defaultConfig/defaultCustomSource/defaultIconList
- 裁掉：manage.php/login、assets/html|js|css|fonts|img（管理页 UI 13MB）、
  assets/tinyfilemanager|phpliteadmin（文件管理器/DB 工具）、Parsedown.php
  （仅 manage.php 用）、crond.php（常驻循环由 router.php 按需抓取替代）、
  assets/*.ico（favicon，update.php 引用但缺失仅 404 不影响）

许可证：上游 iptv-tool 为 GPL-2.0（LICENSE.iptv-tool.txt 随包全文）。
本包以「独立插件包分发 + 保留原许可」模式发布，不并入 DsPlayer 主仓
（路由引导层 router.php 为 DsPlayer 侧新增代码，与上游文件物理分离）。

注意：
- 必须用本脚本（Python zipfile）打包：7-Zip 按本地代码页打包中文文件名会
  丢 UTF-8 标志（市场条目形态表红字纪律），且需固定时间戳可复现 md5。
- 改上游版本 = 重新 sparse clone → 过一遍本脚本的裁剪清单 → 双处升版本
  （server.json version + 本脚本默认版本号）。
"""
import hashlib
import json
import os
import sys
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
VENDOR = os.path.join(HERE, 'vendor')
FIXED_DATE = (2026, 10, 16, 0, 0, 0)  # 固定时间戳 → 可复现 md5


def main() -> None:
    version = sys.argv[1] if len(sys.argv) > 1 else '1.0.0'
    out = os.path.normpath(os.path.join(
        HERE, '..', '..', 'pack', 'dist', f'epg-tool-{version}.zip'))
    os.makedirs(os.path.dirname(out), exist_ok=True)

    # server.json 版本与脚本参数双处同步（防产物名/包内版本漂移）
    manifest = json.load(open(os.path.join(HERE, 'server.json'), encoding='utf-8'))
    assert manifest['version'] == version, (
        f"server.json version={manifest['version']} != 打包参数 {version}"
        '（双处同步纪律）')

    # 生态惯例：zip 内含 workDir 顶层目录（解压端平铺落 server/php/，
    # workDir 指向 server/php/epg-tool——node 包同构：danmu-api/ 顶层）。
    # 注意 vendor/ 是仓内组织目录，包内拍平到 workDir 根（上游布局：
    # index.php/public.php/assets 同级；router 的相对 require 基于此）
    prefix = manifest['workDir'] + '/'
    entries = [(os.path.join(HERE, 'server.json'), 'server.json'),
               (os.path.join(HERE, 'router.php'), prefix + 'router.php'),
               (os.path.join(HERE, 'LICENSE.iptv-tool.txt'),
                prefix + 'LICENSE.iptv-tool.txt')]
    for root, _dirs, files in os.walk(VENDOR):
        for name in sorted(files):
            full = os.path.join(root, name)
            rel = os.path.relpath(full, VENDOR).replace('\\', '/')
            entries.append((full, prefix + rel))
    # Vue/Git 残留过滤（防御性）
    entries = [(f, r) for (f, r) in entries
               if not any(seg in r.split('/') for seg in ('.git', '__pycache__'))]
    entries.sort(key=lambda x: x[1])

    with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for full, rel in entries:
            zi = zipfile.ZipInfo(rel, date_time=FIXED_DATE)
            zi.compress_type = zipfile.ZIP_DEFLATED
            zi.external_attr = 0o644 << 16
            z.writestr(zi, open(full, 'rb').read())

    md5 = hashlib.md5(open(out, 'rb').read()).hexdigest()
    size = os.path.getsize(out)
    print(f'OK → {out}')
    print(f'   文件数 {len(entries)}  size {size}  md5 {md5}')
    print(f'   （市场条目：version={version} size={size} md5={md5}）')


if __name__ == '__main__':
    main()
