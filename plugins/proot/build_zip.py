# DsPlayer PRoot 沙盒运行时插件打包脚本（构建机用，python 3）。
#
# 材料（入仓）：bin/ 四件套（Termux pool pinned，来源与 SHA-256 见 NOTICE）。
# 包内布局：plugin.json 在包根，四件套在 bin/（binary-runtime 整包落盘，
# bin/ 下 ELF 安装期自动补执行位——libproot_exec.so 为入口，
# loader/talloc/shmem 由本体沙盒模块按 env/LD_LIBRARY_PATH 消费）。
#
# 产物：pack/dist/proot-<ver>.zip
# 用法：python build_zip.py [--ver 1.0.0]
import argparse
import hashlib
import io
import json
import os
import sys
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))

# NOTICE 内钉定的 SHA-256（对账闸门：bin/ 二进制漂移直接拒绝打包）
EXPECT = {
    'libproot_exec.so':
        'ea47e17da8e6ff4882c169c6508861e5b4be9227e477c6020f4f14facc85c10d',
    'libproot_loader.so':
        '44ef39c1e1a18c09f6e4c4b5d6f8bba82d30596598bd155ec162d05c5122ff04',
    'libtalloc.so':
        '3c9b207c0a6ea2896b7523e03f55d9ab0d9e88baa115d4c32b84058ff4246fbb',
    'libandroid-shmem.so':
        '84475798e07c8174dbbfaec70a827fdb02f19ffa69a589380c13e7507fd0e731',
}


def sha256_file(p):
    h = hashlib.sha256()
    with open(p, 'rb') as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b''):
            h.update(chunk)
    return h.hexdigest()


def main():
    pj = json.load(io.open(os.path.join(HERE, 'plugin.json'), encoding='utf-8'))
    ap = argparse.ArgumentParser()
    ap.add_argument('--ver', default=pj['version'])
    args = ap.parse_args()
    if args.ver != pj['version']:
        sys.exit(f'--ver {args.ver} 与 plugin.json 版本 {pj["version"]} 不一致')

    for name, expect in EXPECT.items():
        p = os.path.join(HERE, 'bin', name)
        if not os.path.isfile(p):
            sys.exit(f'缺材料 bin/{name}')
        actual = sha256_file(p)
        if actual != expect:
            sys.exit(f'{name} sha256 不符（NOTICE {expect} != 本地 {actual}）')
    print('四件套 sha256 与 NOTICE 一致')

    out_dir = os.path.join(REPO, 'pack', 'dist')
    os.makedirs(out_dir, exist_ok=True)
    out = os.path.join(out_dir, f'proot-{args.ver}.zip')
    if os.path.isfile(out):
        os.remove(out)
    # ZipInfo 无 date_time 时固定 (1980,1,1)——产物可复现（md5 稳定）。
    # NOTICE 一并入包（GPL 二进制分发的来源/许可证声明随包走）
    with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
        for root, _, files in os.walk(HERE):
            for fn in sorted(files):
                if fn == 'build_zip.py':
                    continue
                full = os.path.join(root, fn)
                rel = os.path.relpath(full, HERE).replace('\\', '/')
                zi = zipfile.ZipInfo(rel)
                # ELF 可执行：外部属性 755（Android 侧安装期也会补执行位，
                # 这里保持与上游权限一致）
                zi.external_attr = (0o755 if fn.endswith('.so') else 0o644) << 16
                zi.compress_type = zipfile.ZIP_DEFLATED
                with open(full, 'rb') as f:
                    zf.writestr(zi, f.read())

    md5 = hashlib.md5(open(out, 'rb').read()).hexdigest()
    print(f'产物: {out}（{os.path.getsize(out)/1e6:.2f}MB）')
    print(f'md5: {md5}')


if __name__ == '__main__':
    main()
