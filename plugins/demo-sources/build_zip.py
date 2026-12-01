#!/usr/bin/env python3
"""demo-sources 源码包打包脚本：本目录 spider/（dr2/dr3/hipy/js）→ 市场发布 zip。

用法（仓库根目录或本目录执行均可）：
    python plugins/demo-sources/build_zip.py [版本号]     # 默认 1.1.0

产物：pack/dist/demo-sources-<版本>.zip
包形态（2026-09-30 target=dsplayer 定稿）：包内路径即 dsplayer 目录树——
    spider/dr2|dr3|hipy/js/… → sdcard/dsplayer/spider/…（引擎扫描目录同名直落位）；
    根部 source.json（{"target":"dsplayer"}）由本脚本动态生成，将来要带
    server/ 等配套目录时直接在 spider/ 旁建目录即可。
注意：
- 必须用本脚本（Python zipfile）打包：7-Zip 等工具按本地代码页打包中文
  文件名会丢 UTF-8 标志，DsPlayer 解压端中文全乱码（市场条目形态表红字）。
- 固定时间戳：同内容 → 同 md5（可复现构建），杜绝「同名 zip 内容漂移」。
- 打包后到市场仓库（hjdhnx/dsplayer-plugin）替换 packages/ 同名包、更新
  market.json（version/size/md5/changelog/updatedAt）与 README 条目表。
- ⚠️ 市场升级依赖本体版本：旧版 app 不识别 target=dsplayer，会把包内
  spider/ 平铺成 spider/spider/（源全扫不到）——先发含 target 支持的
  本体，再上 1.1.0+ 源包。
"""
import json
import os
import sys
import zipfile
import hashlib

HERE = os.path.dirname(os.path.abspath(__file__))
SPIDER = os.path.join(HERE, 'spider')
FIXED_DATE = (2026, 1, 1, 0, 0, 0)  # 固定时间戳 → 可复现 md5


def main() -> None:
    version = sys.argv[1] if len(sys.argv) > 1 else '1.1.0'
    out = os.path.join(HERE, '..', '..', 'pack', 'dist',
                       f'demo-sources-{version}.zip')
    out = os.path.normpath(out)
    os.makedirs(os.path.dirname(out), exist_ok=True)

    entries = []
    for root, _dirs, files in os.walk(SPIDER):
        # __pycache__/.pyc 是本机试跑 py 源的编译产物（1.0.7 曾混入包内）
        if '__pycache__' in root.split(os.sep):
            continue
        for name in sorted(files):
            if name.endswith(('.pyc', '.pyo')):
                continue
            full = os.path.join(root, name)
            rel = os.path.relpath(full, HERE)
            entries.append((full, rel.replace('\\', '/')))
    entries.sort(key=lambda e: e[1])
    manifest = json.dumps({'target': 'dsplayer'},
                          ensure_ascii=False, separators=(',', ':'))

    with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED) as z:
        for full, rel in entries:
            info = zipfile.ZipInfo(rel, date_time=FIXED_DATE)
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = 0o644 << 16
            info.create_system = 3  # unix，保留 UTF-8 文件名标志
            with open(full, 'rb') as f:
                z.writestr(info, f.read())
        mi = zipfile.ZipInfo('source.json', date_time=FIXED_DATE)
        mi.compress_type = zipfile.ZIP_DEFLATED
        mi.external_attr = 0o644 << 16
        mi.create_system = 3
        z.writestr(mi, manifest)

    data = open(out, 'rb').read()
    print(f'打包完成: {out}')
    print(f'  条目 {len(entries)} 个 | 大小 {len(data)} | md5 {hashlib.md5(data).hexdigest()}')
    for flag_check in zipfile.ZipFile(out).infolist():
        if not flag_check.flag_bits & 0x800 and any(
                ord(c) > 127 for c in flag_check.filename):
            raise SystemExit(f'UTF-8 标志丢失: {flag_check.filename}')
    print('  UTF-8 文件名标志校验通过')


if __name__ == '__main__':
    main()
