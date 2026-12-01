# DsPlayer Python 运行时（Windows）打包脚本（构建机用，Windows + python 3，需联网）。
#
# 材料（一次性，构建机缓存 tmp/pc-runtime/）：
#   python-3.12.10-embed-amd64.zip   官方 embeddable amd64 zip（python.org 或华为云镜像
#                                    https://mirrors.huaweicloud.com/python/3.12.10/，
#                                    3.12 分支末代带二进制的版本）
#   get-pip.py                       https://bootstrap.pypa.io/get-pip.py
#
# 包内布局：embeddable zip 全部内容放入 bin/；python312._pth 解开 import site 并
# 追加 Lib/site-packages 行；get-pip.py（阿里源）装 pip 后预置爬虫依赖
# （与本体 py_runtime.dart 一键装清单同款）；sitecustomize.py 注入 SSL_CERT_FILE
# （embeddable 无系统证书桥接）；bin/Scripts 的 exe 存根删除（内嵌构建机绝对路径，
# 且本体 pip 通道恒走 python -m pip）。
#
# 产物：pack/dist/python-win-<ver>.zip（根部 plugin.json + bin/ + examples/）
# 用法：python build_zip_win.py [--ver 1.0.0]
import argparse
import hashlib
import os
import shutil
import subprocess
import sys
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
CACHE = os.path.join(REPO, 'tmp', 'pc-runtime')

PY_VER = '3.12.10'
PY_ZIP = f'python-{PY_VER}-embed-amd64.zip'
PY_ZIP_MD5 = 'fe8ef205f2e9c3ba44d0cf9954e1abd3'  # python.org 3.12.10 发版页官方值

ALIYUN = 'https://mirrors.aliyun.com/pypi/simple/'

# 与本体 py_runtime.dart「爬虫一键装」清单同款（bs4 元包连带 beautifulsoup4/soupsieve）
DEPS = ('requests lxml pycryptodome pyquery bs4 jsonpath json5 jinja2 cachetools')

PTH_FILE = 'python312._pth'
PTH_LINES = [
    'python312.zip',
    '.',
    'Lib/site-packages',
    '',
    '# Uncomment to run site.main() automatically',
    'import site',
    '',
]

# py 源执行引擎材料（docs/plugin/PC-PY-EXEC-DESIGN.md §5.9）：构建期从
# ext/plugin_python 拷入 bin/（单一事实源，禁止在本目录手抄副本），打印 md5
# 供构建日志对账防双源漂移。engine/__init__.py 导入即 `from . import
# http_pool`（T14 requests 连接池 patch，纯 requests 层）——http_pool.py
# 必须随拷（实施实测与设计初版 5 文件清单的偏差，__init__ 并非纯包标记）。
ENGINE_FILES = [
    'engine/manager.py',
    'engine/__init__.py',
    'engine/demo_source.py',
    'engine/http_pool.py',
    'base/spider.py',
    'base/htmlParser.py',
]
PY_SRC = os.path.join(REPO, 'plugin_python', 'app', 'src', 'main', 'python')

# 引擎全链自检（PC-PY-EXEC-DESIGN §5.9-3）：import engine.manager +
# get_manager() 可实例化 + 起 worker 子进程走 HTTP /ping → /load_source →
# /call('home') 全链断言（demo_source 零网络自测源，离线可跑）
ENGINE_SELFCHECK = r'''
import json, os, subprocess, sys, time, urllib.request
sys.path.insert(0, 'bin')
from engine.manager import get_manager, ping
assert get_manager() is not None
p = json.loads(ping())
assert p.get('success') and p.get('engine'), p
print('engine import OK: python %s engine %s' % (p['python'], p['engine']))
port = 57599
proc = subprocess.Popen([sys.executable, 'bin/py_worker_server.py', '--port', str(port)],
                        stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
try:
    info = None
    for _ in range(50):
        time.sleep(0.2)
        try:
            with urllib.request.urlopen('http://127.0.0.1:%d/ping' % port, timeout=1) as r:
                info = json.loads(r.read())
            break
        except Exception:
            info = None
    assert info and info.get('role') == 'dsplayer-py-worker', info
    req = urllib.request.Request('http://127.0.0.1:%d/load_source' % port,
        data=json.dumps({'path': os.path.abspath('bin/engine/demo_source.py')}).encode())
    with urllib.request.urlopen(req, timeout=15) as r:
        loaded = json.loads(r.read())
    assert loaded.get('success') and loaded.get('key'), loaded
    req = urllib.request.Request('http://127.0.0.1:%d/call' % port,
        data=json.dumps({'key': loaded['key'], 'method': 'home', 'env': '',
                         'args': '["1"]'}).encode())
    with urllib.request.urlopen(req, timeout=30) as r:
        env = json.loads(r.read())
    assert env.get('success') and env['result']['class'][0]['type_id'] == 'demo', env
    print('worker smoke OK: /ping /load_source /call all passed')
finally:
    proc.kill()
'''


def md5_file(p):
    h = hashlib.md5()
    with open(p, 'rb') as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b''):
            h.update(chunk)
    return h.hexdigest()


def certifi_pem():
    """构建机 certifi 的 cacert.pem——给 embeddable python 引导 TLS（get-pip 要联网）。"""
    import certifi
    return certifi.where()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--ver', default='1.0.0')
    args = ap.parse_args()

    tgz = os.path.join(CACHE, PY_ZIP)
    getpip = os.path.join(CACHE, 'get-pip.py')
    for f, what in ((tgz, f'官方 zip（tmp/pc-runtime/{PY_ZIP}）'),
                    (getpip, 'get-pip.py（tmp/pc-runtime/，bootstrap.pypa.io 下载）')):
        if not os.path.isfile(f):
            sys.exit(f'缺材料 {what}: {f}')
    actual = md5_file(tgz)
    if actual != PY_ZIP_MD5:
        sys.exit(f'md5 不符：官方 {PY_ZIP_MD5} != 本地 {actual}')
    print(f'md5 与官方一致：{actual}')

    if os.path.isdir(os.path.join(HERE, 'build')):
        shutil.rmtree(os.path.join(HERE, 'build'))
    stage = os.path.join(HERE, 'build', 'stage')
    bin_dir = os.path.join(stage, 'bin')
    os.makedirs(bin_dir)

    with zipfile.ZipFile(tgz) as zf:
        zf.extractall(bin_dir)
    assert os.path.isfile(os.path.join(bin_dir, 'python.exe')), '解包布局异常：缺 python.exe'

    # _pth：解开 import site + 追加 site-packages 行（pip/预置依赖可 import）
    with open(os.path.join(bin_dir, PTH_FILE), 'w', encoding='utf-8') as f:
        f.write('\n'.join(PTH_LINES))

    # get-pip + 依赖预置（阿里源；SSL_CERT_FILE 用构建机 certifi 引导 embeddable 的 TLS）。
    # 先装 setuptools/wheel 再 --no-build-isolation：jsonpath 只有 sdist，隔离构建
    # 环境要另联网拉 setuptools，弱网下 BackendUnavailable——预装后复用直建。
    py = os.path.join(bin_dir, 'python.exe')
    env = dict(os.environ, SSL_CERT_FILE=certifi_pem())
    r = subprocess.run([py, getpip, '--no-cache-dir', '--no-warn-script-location',
                        '-i', ALIYUN], env=env)
    if r.returncode != 0:
        sys.exit(f'get-pip 失败（exit {r.returncode}）')
    for extra_args, pkgs in (
            ([], 'setuptools wheel'),
            (['--no-build-isolation'], DEPS)):
        r = subprocess.run([py, '-m', 'pip', 'install', '--no-cache-dir',
                            '--no-warn-script-location', *extra_args,
                            '-i', ALIYUN, *pkgs.split()],
                           env=env)
        if r.returncode != 0:
            sys.exit(f'pip install {pkgs} 失败（exit {r.returncode}）')
    # exe 存根死重：内嵌构建机绝对路径，且本体 pip 通道恒走 python -m pip
    scripts = os.path.join(bin_dir, 'Scripts')
    if os.path.isdir(scripts):
        shutil.rmtree(scripts)

    # shim：SSL 证书桥（pip/requests 运行期联网用）；examples：T4 demo 源
    sp = os.path.join(bin_dir, 'Lib', 'site-packages')
    shutil.copy2(os.path.join(HERE, 'assets', 'sitecustomize.py'), sp)
    shutil.copy2(certifi_pem(), os.path.join(sp, 'cacert.pem'))
    os.makedirs(os.path.join(stage, 'examples'))
    shutil.copy2(os.path.join(REPO, 'plugins', 'python-runtime', 'assets', 't4_demo.py'),
                 os.path.join(stage, 'examples', 't4_demo.py'))
    shutil.copy2(os.path.join(HERE, 'plugin.json'), os.path.join(stage, 'plugin.json'))

    # py 源执行引擎材料拷入（PC-PY-EXEC-DESIGN §5.9）：engine/base 六文件 +
    # worker server（本仓维护件），全部落 bin/ 根（worker 位置铁律：与
    # engine/base 平级，sys.path[0] 语义）
    for rel in ENGINE_FILES:
        src = os.path.join(PY_SRC, *rel.split('/'))
        dst = os.path.join(bin_dir, *rel.split('/'))
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.copy2(src, dst)
        print(f'引擎材料 {rel} md5={md5_file(src)}')
    shutil.copy2(os.path.join(HERE, 'py_worker_server.py'),
                 os.path.join(bin_dir, 'py_worker_server.py'))

    # 自检：预置依赖可 import、pip 可用、ssl 证书桥生效
    r = subprocess.run(
        [py, '-c', 'import requests,lxml,Crypto,pyquery,bs4,jsonpath,json5,jinja2,cachetools,pip;'
                   'import ssl,os;print("selfcheck OK", ssl.get_default_verify_paths().openssl_cafile)'],
        env=env, capture_output=True, text=True)
    print(r.stdout.strip())
    if r.returncode != 0:
        sys.exit(f'自检失败：{r.stderr[-2000:]}')

    # 引擎全链自检（§5.9-3）：worker HTTP /ping→/load_source→/call 冒烟
    r = subprocess.run([py, '-c', ENGINE_SELFCHECK],
                       env=env, capture_output=True, text=True, cwd=stage)
    print(r.stdout.strip())
    if r.returncode != 0:
        sys.exit(f'引擎自检失败：{(r.stdout + r.stderr)[-2000:]}')

    out_dir = os.path.join(REPO, 'pack', 'dist')
    os.makedirs(out_dir, exist_ok=True)
    out = os.path.join(out_dir, f'python-win-{args.ver}.zip')
    if os.path.isfile(out):
        os.remove(out)
    with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
        for root, _, files in os.walk(stage):
            for fn in sorted(files):
                full = os.path.join(root, fn)
                rel = os.path.relpath(full, stage).replace('\\', '/')
                zi = zipfile.ZipInfo(rel)
                zi.external_attr = (0o755 if fn in ('python.exe', 'pythonw.exe') else 0o644) << 16
                zi.compress_type = zipfile.ZIP_DEFLATED
                with open(full, 'rb') as f:
                    zf.writestr(zi, f.read())

    md5 = hashlib.md5(open(out, 'rb').read()).hexdigest()
    print(f'产物: {out}（{os.path.getsize(out)/1e6:.1f}MB）')
    print(f'md5: {md5}')


if __name__ == '__main__':
    main()
