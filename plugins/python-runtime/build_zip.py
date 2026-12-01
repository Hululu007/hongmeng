# DsPlayer Python 运行时打包脚本（构建机用，Windows + Git Bash / python 3.12）。
#
# 材料（一次性，构建机缓存）：
#   tmp/pybi/py312-musl.tar.gz        python-build-standalone cpython-3.12 aarch64-musl install_only_stripped
#   tmp/pybi/muslrt/lib/ld-musl-aarch64.so.1   Alpine v3.20 musl apk 解出（loader=libc 本体）
#   certifi cacert.pem                本机 certifi 包
#
# 产物：dist/python-<ver>-arm64.zip（根部 plugin.json + bin/ + lib/ + examples/）
# 用法：python build_zip.py [--ver 1.0.0]
import argparse
import hashlib
import os
import shutil
import sys
import tarfile
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
PYBI = os.path.join(REPO, 'tmp', 'pybi')
CERTIFI = None
try:
    import certifi
    CERTIFI = certifi.where()
except ImportError:
    pass

# 裁剪清单：T4 服务场景用不到的部分（tk/tcl 全家、头文件、man/terminfo、
# distutils 配置残留、idle）。stdlib 本体与 pip/ensurepip 保留。
PRUNE_DIRS = [
    'share',                      # terminfo + man（~6MB）
    'include',                    # C 头文件（编译扩展用不到，本包禁止本地编译）
    'lib/libtcl9.0.so', 'lib/libtcl9tk9.0.so',
    'lib/itcl4.3.8', 'lib/pkgconfig', 'lib/tcl9', 'lib/tcl9.0', 'lib/thread3.0.6', 'lib/tk9.0',
    'lib/python3.12/tkinter',
    'lib/python3.12/idlelib',
    'lib/python3.12/config-3.12-aarch64-linux-musl',
    'lib/python3.12/lib-dynload/_tkinter.cpython-312-aarch64-linux-musl.so',
    'lib/python3.12/lib-dynload/_dbm.cpython-312-aarch64-linux-musl.so',
    'lib/python3.12/lib-dynload/_crypt.cpython-312-aarch64-linux-musl.so',
]
EXEC_FILES = {'bin/python3.12', 'bin/ld-musl-aarch64.so.1'}


def copy_retry(src, dst, tries=5):
    """字节级复制 + 重试（Defender 扫描新解压 ELF 时 CopyFile2 报 WinError 32）"""
    import time
    for i in range(tries):
        try:
            with open(src, 'rb') as f, open(dst, 'wb') as o:
                shutil.copyfileobj(f, o, 1024 * 1024)
            shutil.copystat(src, dst)
            return
        except PermissionError:
            if i == tries - 1:
                raise
            time.sleep(1.5)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--ver', default='1.0.0')
    args = ap.parse_args()

    tgz = os.path.join(PYBI, 'py312-musl.tar.gz')
    loader = os.path.join(PYBI, 'muslrt', 'lib', 'ld-musl-aarch64.so.1')
    cacert = CERTIFI or os.path.join(PYBI, 'cacert.pem')
    for f, what in ((tgz, 'python-build-standalone musl 包（tmp/pybi/py312-musl.tar.gz）'),
                    (loader, 'musl loader（tmp/pybi/muslrt/lib/ld-musl-aarch64.so.1）'),
                    (cacert, 'cacert.pem（本机 certifi 或 tmp/pybi/cacert.pem）')):
        if not os.path.isfile(f):
            sys.exit(f'缺材料 {what}: {f}')

    if os.path.isdir(os.path.join(HERE, 'build')):
        shutil.rmtree(os.path.join(HERE, 'build'))
    stage = os.path.join(HERE, 'build', 'stage')
    os.makedirs(os.path.join(stage, 'bin'))

    # 解包（Windows 无 symlink 权限，忽略 tar 的 symlink 错误——实体文件都在）
    pkgdir = os.path.join(HERE, 'build', 'pkg')
    os.makedirs(pkgdir)
    with tarfile.open(tgz) as tf:
        def ok(m):
            return m.isfile() or m.isdir()
        tf.extractall(pkgdir, members=[m for m in tf.getmembers() if ok(m)], filter='tar')
    src = os.path.join(pkgdir, 'python')
    assert os.path.isfile(os.path.join(src, 'bin', 'python3.12')), '解包布局异常：缺 bin/python3.12'

    before = dir_size(src)
    for rel in PRUNE_DIRS:
        p = os.path.join(src, rel)
        if os.path.isdir(p):
            shutil.rmtree(p)
        elif os.path.isfile(p):
            os.remove(p)

    # bin：主程序 + loader（binaries.android 声明的入口即 loader）
    copy_retry(os.path.join(src, 'bin', 'python3.12'), os.path.join(stage, 'bin', 'python3.12'))
    copy_retry(loader, os.path.join(stage, 'bin', 'ld-musl-aarch64.so.1'))
    shutil.copytree(os.path.join(src, 'lib'), os.path.join(stage, 'lib'))

    # shim：site-packages 自动加载 + CA；examples：T4 demo 源
    sp = os.path.join(stage, 'lib', 'python3.12', 'site-packages')
    shutil.copy2(os.path.join(HERE, 'assets', 'sitecustomize.py'), sp)
    shutil.copy2(cacert, os.path.join(sp, 'cacert.pem'))
    shutil.copytree(os.path.join(HERE, 'assets'), os.path.join(stage, 'examples'),
                    ignore=shutil.ignore_patterns('sitecustomize.py'))
    shutil.copy2(os.path.join(HERE, 'plugin.json'), stage)

    out_dir = os.path.join(HERE, 'dist')
    os.makedirs(out_dir, exist_ok=True)
    out = os.path.join(out_dir, f'python-{args.ver}-arm64.zip')
    if os.path.isfile(out):
        os.remove(out)
    with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
        for root, _, files in os.walk(stage):
            for fn in sorted(files):
                full = os.path.join(root, fn)
                rel = os.path.relpath(full, stage).replace('\\', '/')
                zi = zipfile.ZipInfo(rel)
                zi.external_attr = (0o755 if rel in EXEC_FILES else 0o644) << 16
                zi.compress_type = zipfile.ZIP_DEFLATED
                with open(full, 'rb') as f:
                    zf.writestr(zi, f.read())

    md5 = hashlib.md5(open(out, 'rb').read()).hexdigest()
    after = dir_size(stage)
    print(f'裁剪 {before/1e6:.1f}MB -> {after/1e6:.1f}MB（磁盘），zip {os.path.getsize(out)/1e6:.1f}MB')
    print(f'产物: {out}')
    print(f'md5: {md5}')


def dir_size(p):
    return sum(os.path.getsize(os.path.join(r, f)) for r, _, fs in os.walk(p) for f in fs)


if __name__ == '__main__':
    main()
