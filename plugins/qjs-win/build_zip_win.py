# DsPlayer QJS 引擎（Windows）打包脚本（PC 拆包 P1，构建机用）。
#
# 材料 = 本仓 vendored dll（packages/tvbox_native/native/windows/x64/
# quickjs_bridge.dll，与 debug 构建内置分发同源同字节——升级 dll 时先回拷
# 对齐 qjs_ultra CI 产物，再跑本脚本出包）。
#
# 包内布局：plugin.json 放包根 + bin/quickjs_bridge.dll
#（binaries.win32 = 纯文件名声明——老本体按 bin/<声明值> 落盘，带 bin/
# 前缀会拼出 bin/bin/ 死路径，勿改）。
#
# 产物：pack/dist/qjs-win-<ver>.zip
# 用法：python build_zip_win.py [--ver 1.0.0]
import argparse
import hashlib
import os
import shutil
import sys
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
DLL = os.path.join(REPO, 'packages', 'tvbox_native', 'native', 'windows',
                   'x64', 'quickjs_bridge.dll')


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--ver', default='1.0.0')
    args = ap.parse_args()

    if not os.path.isfile(DLL):
        sys.exit(f'缺材料 vendored dll: {DLL}')

    stage = os.path.join(HERE, 'build', 'stage', 'bin')
    if os.path.isdir(os.path.join(HERE, 'build')):
        shutil.rmtree(os.path.join(HERE, 'build'))
    os.makedirs(stage)
    shutil.copy2(DLL, os.path.join(stage, 'quickjs_bridge.dll'))
    shutil.copy2(os.path.join(HERE, 'plugin.json'),
                 os.path.join(HERE, 'build', 'stage', 'plugin.json'))

    out_dir = os.path.join(REPO, 'pack', 'dist')
    os.makedirs(out_dir, exist_ok=True)
    out = os.path.join(out_dir, f'qjs-win-{args.ver}.zip')
    if os.path.isfile(out):
        os.remove(out)
    with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
        for root, _, files in os.walk(os.path.join(HERE, 'build', 'stage')):
            for fn in sorted(files):
                full = os.path.join(root, fn)
                rel = os.path.relpath(
                    full, os.path.join(HERE, 'build', 'stage')).replace('\\', '/')
                zi = zipfile.ZipInfo(rel)
                zi.external_attr = 0o644 << 16
                zi.compress_type = zipfile.ZIP_DEFLATED
                with open(full, 'rb') as f:
                    zf.writestr(zi, f.read())

    md5 = hashlib.md5(open(out, 'rb').read()).hexdigest()
    print(f'产物: {out}（{os.path.getsize(out)/1e6:.2f}MB）')
    print(f'md5: {md5}')


if __name__ == '__main__':
    main()
