# -*- coding: utf-8 -*-
"""弹幕 API 服务市场包打包（type=server 应用类，2026-09-20）。

用法：python tools/pack_danmu_zip.py

材料来源：github.com/huangxd-/danmu_api（上游 commit ea88a15a，2026-09-13）
本地准备目录 tmp/danmu-api-pkg/danmu-api/：
  1. 克隆上游仓库，拷入 danmu_api/、config/.env.example、LICENSE；
  2. package.json 重写为精简依赖（去 esbuild/redis/chokidar/pako——node24
     原生 require(esm) 使 esbuild shim 自动空转，其余为动态导入缺席即优雅
     降级），`npm install --omit=dev` 生成 node_modules；
  3. 裁掉 dan-any 的死重传递依赖（运行链零 import，已实测启动+搜索+弹幕
     三接口全通）：node_modules/@electric-sql、node_modules/drizzle-orm、
     node_modules/web-streams-polyfill（合计 ~62MB）。

manifest 为 zip 根部 server.json（App 端 installServerPackage 消费，
nodejs 运行时启动，tcp 探活 9321）；解压到 sdcard/dsplayer/server/node/。
entry 为 ESM（danmu-api/package.json type:module）——ServiceManager 的
--preserve-symlinks 双 flag 注入处理 sdcard FUSE realpath（见
node-sdcard-fuse-bypass 记忆），勿改回裸入口。
"""
import hashlib
import io
import json
import os
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC_DIR = os.path.join(ROOT, 'tmp', 'danmu-api-pkg', 'danmu-api')
OUT_ZIP = os.path.join(ROOT, 'pack', 'dist', 'danmu-1.0.0.zip')

MANIFEST = {
    "serviceId": "danmu-api",
    "serviceName": "弹幕 API",
    "workDir": "danmu-api",
    "entry": "danmu_api/server.js",
    "port": 9321,
    "healthType": "tcp",
    "version": "1.0.0",
    "desc": "LogVar 弹幕 API 服务 v1.0.0（来源 github.com/huangxd-/danmu_api "
            "commit ea88a15a）：兼容弹弹play 协议的弹幕聚合接口，直连爱优腾芒"
            "哔咪等平台取弹幕。安装后自动创建「弹幕 API」服务（需 nodejs 运行"
            "时插件），启动后在 设置→播放器 把弹幕接口改为 http://127.0.0.1:9321 "
            "即可自动匹配弹幕；浏览器访问 http://<设备IP>:9321 可搜索调试。"
            "另监听 5321 代理端口；已裁剪桌面专用依赖（pglite/drizzle 等），"
            "配置热重载在 Android 上不可用。",
}

# 排除：本地联调产物 .env（含机器环境残留）、sourcemap、npm 锁文件
#（顶层 package-lock.json 记录的是裁剪前完整依赖树，入包会误导）
EXCLUDE_SUFFIX = ('/.env', '.map', '/.package-lock.json', '/package-lock.json')


def main() -> None:
    entries = []
    for base, _dirs, files in os.walk(SRC_DIR):
        for fn in files:
            full = os.path.join(base, fn)
            rel = os.path.relpath(full, SRC_DIR).replace(os.sep, '/')
            skip = False
            for s in EXCLUDE_SUFFIX:
                if rel == s.lstrip('/') or rel.endswith(s):
                    skip = True
                    break
            if skip:
                continue
            entries.append((rel, full))
    entries.sort()

    with zipfile.ZipFile(OUT_ZIP, 'w', zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for rel, full in entries:
            z.write(full, f'danmu-api/{rel}')
        z.writestr('server.json',
                   json.dumps(MANIFEST, ensure_ascii=False, indent=2) + '\n')

    data = io.open(OUT_ZIP, 'rb').read()
    print(f'written {OUT_ZIP}  ({len(entries)} files)')
    print(f'size {len(data)}  md5 {hashlib.md5(data).hexdigest()}')


if __name__ == '__main__':
    main()
