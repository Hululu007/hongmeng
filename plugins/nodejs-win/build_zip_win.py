# DsPlayer Node.js 运行时（Windows）打包脚本（构建机用，Windows + python 3）。
#
# 材料（一次性，构建机缓存 tmp/pc-runtime/）：
#   node-v24.21.0-win-x64.zip   官方 win-x64 zip（nodejs.org 或镜像
#                               https://mirrors.huaweicloud.com/nodejs/v24.21.0/）
#   SHASUMS256.txt              同目录官方校验文件（构建时强制核对）
#
# 包内布局：官方 zip 解出的全部内容整体放入 bin/，plugin.json 放包根
# （binaries.win32 = bin/node.exe，PE 魔数校验走 binary_plugin_model）。
#
# 产物：pack/dist/nodejs-win-<ver>.zip（根部 plugin.json + bin/）
# 用法：python build_zip_win.py [--ver 1.0.0]
import argparse
import hashlib
import io
import os
import shutil
import sys
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
CACHE = os.path.join(REPO, 'tmp', 'pc-runtime')

NODE_VER = '24.21.0'
NODE_ZIP = f'node-v{NODE_VER}-win-x64.zip'


def sha256_file(p):
    h = hashlib.sha256()
    with open(p, 'rb') as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b''):
            h.update(chunk)
    return h.hexdigest()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--ver', default='1.0.0')
    args = ap.parse_args()

    tgz = os.path.join(CACHE, NODE_ZIP)
    sums = os.path.join(CACHE, 'SHASUMS256.txt')
    for f, what in ((tgz, f'官方 zip（tmp/pc-runtime/{NODE_ZIP}）'),
                    (sums, '官方校验文件（tmp/pc-runtime/SHASUMS256.txt）')):
        if not os.path.isfile(f):
            sys.exit(f'缺材料 {what}: {f}')

    # 官方 SHASUMS256.txt 对账（sha256）
    expect = None
    for line in io.open(sums, encoding='utf-8'):
        parts = line.split()
        if len(parts) == 2 and parts[1].lstrip('*') == NODE_ZIP:
            expect = parts[0]
    if not expect:
        sys.exit(f'校验文件里找不到 {NODE_ZIP}')
    actual = sha256_file(tgz)
    if actual != expect:
        sys.exit(f'sha256 不符：官方 {expect} != 本地 {actual}')
    print(f'sha256 与官方一致：{actual}')

    stage = os.path.join(HERE, 'build', 'stage', 'bin')
    if os.path.isdir(os.path.join(HERE, 'build')):
        shutil.rmtree(os.path.join(HERE, 'build'))
    os.makedirs(stage)

    with zipfile.ZipFile(tgz) as zf:
        zf.extractall(os.path.join(HERE, 'build'))
    # 官方 zip 解出单层目录 node-v24.21.0-win-x64/，内容整体挪进 bin/
    entries = os.listdir(os.path.join(HERE, 'build'))
    srcdir = next(e for e in entries if e.startswith(f'node-v{NODE_VER}'))
    src = os.path.join(HERE, 'build', srcdir)
    assert os.path.isfile(os.path.join(src, 'node.exe')), '解包布局异常：缺 node.exe'
    for name in os.listdir(src):
        shutil.move(os.path.join(src, name), os.path.join(stage, name))
    os.rmdir(src)

    shutil.copy2(os.path.join(HERE, 'plugin.json'),
                 os.path.join(HERE, 'build', 'stage', 'plugin.json'))

    out_dir = os.path.join(REPO, 'pack', 'dist')
    os.makedirs(out_dir, exist_ok=True)
    out = os.path.join(out_dir, f'nodejs-win-{args.ver}.zip')
    if os.path.isfile(out):
        os.remove(out)
    with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
        for root, _, files in os.walk(os.path.join(HERE, 'build', 'stage')):
            for fn in sorted(files):
                full = os.path.join(root, fn)
                rel = os.path.relpath(full, os.path.join(HERE, 'build', 'stage')).replace('\\', '/')
                zi = zipfile.ZipInfo(rel)
                zi.external_attr = (0o755 if fn == 'node.exe' else 0o644) << 16
                zi.compress_type = zipfile.ZIP_DEFLATED
                with open(full, 'rb') as f:
                    zf.writestr(zi, f.read())

    md5 = hashlib.md5(open(out, 'rb').read()).hexdigest()
    print(f'产物: {out}（{os.path.getsize(out)/1e6:.1f}MB）')
    print(f'md5: {md5}')


if __name__ == '__main__':
    main()
