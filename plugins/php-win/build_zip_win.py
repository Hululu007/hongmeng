# DsPlayer PHP 运行时（Windows）打包脚本（构建机用，Windows + python 3）。
#
# 材料（一次性，构建机缓存 tmp/pc-runtime/）：
#   php-8.5.11-nts-Win32-vs17-x64.zip   官方 NTS x64 zip（windows.php.net/download，
#                                       「Thread Safe: No」版——php -S 场景无需 TS）
#   php-sha256sum.txt                   windows.php.net/downloads/releases/sha256sum.txt
#
# 包内布局：官方 zip 解出的全部内容整体放入 bin/，plugin.json 放包根
# （binaries.win32 = bin/php.exe，php8.dll 等依赖与 exe 同目录）。
#
# 产物：pack/dist/php-win-<ver>.zip（根部 plugin.json + bin/）
# 用法：python build_zip_win.py [--ver 1.0.0]
import argparse
import hashlib
import io
import json
import os
import shutil
import sys
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
CACHE = os.path.join(REPO, 'tmp', 'pc-runtime')

PHP_VER = '8.5.11'
PHP_ZIP = f'php-{PHP_VER}-nts-Win32-vs17-x64.zip'


def sha256_file(p):
    h = hashlib.sha256()
    with open(p, 'rb') as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b''):
            h.update(chunk)
    return h.hexdigest()


def main():
    # 版本对账闸门（对齐 gradle 插件 checkPluginVersion 惯例）：缺省取
    # plugin.json 声明，显式传参须一致——防「文件名旧版本+内容新版本」错包
    pj = json.load(io.open(os.path.join(HERE, 'plugin.json'), encoding='utf-8'))
    ap = argparse.ArgumentParser()
    ap.add_argument('--ver', default=pj['version'])
    args = ap.parse_args()
    if args.ver != pj['version']:
        sys.exit(f'--ver {args.ver} 与 plugin.json 版本 {pj["version"]} 不一致'
                 f'（产物名与包内元数据双处同步，勿只改一处）')

    tgz = os.path.join(CACHE, PHP_ZIP)
    sums = os.path.join(CACHE, 'php-sha256sum.txt')
    for f, what in ((tgz, f'官方 zip（tmp/pc-runtime/{PHP_ZIP}）'),
                    (sums, '官方校验文件（tmp/pc-runtime/php-sha256sum.txt）')):
        if not os.path.isfile(f):
            sys.exit(f'缺材料 {what}: {f}')

    # 官方 sha256sum.txt 对账（sha256）
    expect = None
    for line in io.open(sums, encoding='utf-8', errors='replace'):
        parts = line.split()
        if len(parts) == 2 and parts[1].lstrip('*').lower() == PHP_ZIP.lower():
            expect = parts[0]
    if not expect:
        sys.exit(f'校验文件里找不到 {PHP_ZIP}')
    actual = sha256_file(tgz)
    if actual != expect:
        sys.exit(f'sha256 不符：官方 {expect} != 本地 {actual}')
    print(f'sha256 与官方一致：{actual}')

    stage = os.path.join(HERE, 'build', 'stage', 'bin')
    if os.path.isdir(os.path.join(HERE, 'build')):
        shutil.rmtree(os.path.join(HERE, 'build'))
    os.makedirs(stage)

    # 官方 zip 是平铺布局（php.exe/php8.dll/ext/…无顶层目录），直接解进 bin/
    with zipfile.ZipFile(tgz) as zf:
        zf.extractall(stage)
    assert os.path.isfile(os.path.join(stage, 'php.exe')), '解包布局异常：缺 php.exe'

    shutil.copy2(os.path.join(HERE, 'plugin.json'),
                 os.path.join(HERE, 'build', 'stage', 'plugin.json'))

    # t4_demo 演示站种子（T4-PHP 示例服务的 docroot）：1.0.1 起随包携带
    #（php-win 1.0.0 漏带致 PC 端 T4-PHP 示例报「工作目录不存在」实锤）。
    # 材料与本仓 windows/t4_demo_seed 同源（抽自官方 php-1.3.2 包）
    seed_src = os.path.join(HERE, 't4_demo')
    if not os.path.isdir(seed_src):
        sys.exit('缺种子材料 plugins/php-win/t4_demo/（应与本体仓 '
                 'windows/t4_demo_seed 同步）')
    shutil.copytree(seed_src, os.path.join(HERE, 'build', 'stage', 't4_demo'))
    n_seed = sum(len(fs) for _, _, fs in os.walk(
        os.path.join(HERE, 'build', 'stage', 't4_demo')))
    print(f't4_demo 种子已入包（{n_seed} 个文件）')

    out_dir = os.path.join(REPO, 'pack', 'dist')
    os.makedirs(out_dir, exist_ok=True)
    out = os.path.join(out_dir, f'php-win-{args.ver}.zip')
    if os.path.isfile(out):
        os.remove(out)
    with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
        for root, _, files in os.walk(os.path.join(HERE, 'build', 'stage')):
            for fn in sorted(files):
                full = os.path.join(root, fn)
                rel = os.path.relpath(full, os.path.join(HERE, 'build', 'stage')).replace('\\', '/')
                zi = zipfile.ZipInfo(rel)
                zi.external_attr = (0o755 if fn == 'php.exe' else 0o644) << 16
                zi.compress_type = zipfile.ZIP_DEFLATED
                with open(full, 'rb') as f:
                    zf.writestr(zi, f.read())

    md5 = hashlib.md5(open(out, 'rb').read()).hexdigest()
    print(f'产物: {out}（{os.path.getsize(out)/1e6:.1f}MB）')
    print(f'md5: {md5}')


if __name__ == '__main__':
    main()
