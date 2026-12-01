#!/usr/bin/env python3
"""catLib 引擎库包打包脚本：本目录 payload/catLib/ → 市场发布 zip。

用法（仓库根目录或本目录执行均可）：
    python plugins/catlib/build_zip.py [版本号]     # 默认 1.0.0

产物：pack/dist/catlib-<版本>.zip
包形态：包内路径即 dsplayer 目录树——
    catLib/*.js → sdcard/dsplayer/catLib/（qjs 引擎 assets:// 库目录，
    见 QjsPluginManager.assetLibDirs / tvbox_core resolveAssetModule）；
    根部 source.json（{"target":"dsplayer"}）由本脚本动态生成。
用途：cat 生态源 `import … from 'assets://js/lib/<file>'` 的库文件分发
（对齐 FongMi APK assets/js/lib 与 drpy-node spider/catLib 语义），库
不进 APK/插件包，装库包即生效（worker 实时读文件系统，无需重启）。
上游 = hjdhnx/drpy-node spider/catLib（8 文件，零相互依赖，升级 = 重拷
+ 升版本号）。
注意：
- 必须用本脚本（Python zipfile）打包：UTF-8 文件名标志 + 固定时间戳
  可复现 md5（与 demo-sources 同纪律，同名 zip 永不重传）。
- 打包后到市场仓库（hjdhnx/dsplayer-plugin）替换 packages/ 同名包、更新
  market.json（version/size/md5/changelog/updatedAt）与 README 条目表。
"""
import json
import os
import sys
import zipfile
import hashlib

HERE = os.path.dirname(os.path.abspath(__file__))
PAYLOAD = os.path.join(HERE, 'payload')
FIXED_DATE = (2026, 1, 1, 0, 0, 0)  # 固定时间戳 → 可复现 md5


def main() -> None:
    version = sys.argv[1] if len(sys.argv) > 1 else '1.0.0'
    out = os.path.join(HERE, '..', '..', 'pack', 'dist',
                       f'catlib-{version}.zip')
    out = os.path.normpath(out)
    os.makedirs(os.path.dirname(out), exist_ok=True)

    entries = []
    for root, _dirs, files in os.walk(PAYLOAD):
        for name in sorted(files):
            full = os.path.join(root, name)
            rel = os.path.relpath(full, HERE)
            entries.append((full, rel.replace('\\', '/')))
    entries.sort(key=lambda e: e[1])
    if not entries:
        raise SystemExit('payload/ 为空，先拷入 catLib 库文件')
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


if __name__ == '__main__':
    main()
