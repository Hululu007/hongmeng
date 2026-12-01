# -*- coding: utf-8 -*-
"""洛雪同步服务端市场包打包（type=server 应用类，2026-09-20）。

用法：python tools/pack_lx_sync_zip.py

材料来源：tmp/binary/lx-music-sync-server-v2.1.0-server.zip
（github.com/XCQ0607/lxserver v2.1.0 release 原包，node_modules 自含）。

改造两处（原包在非 linux-x64 平台启动即崩，实锤：server/server/fileCache.js
顶层 require('music-tag-native')，而包内只有 linux-x64 预编译 binding）：
1. music-tag-native/index.js：无 binding 时不再 throw，回退导出 JS stub
  （核心同步/缓存纯 JS 功能不受影响；音乐标签写入能力调用时抛错、调用侧
   已有 catch 降级）。
2. 注入根部 server.json manifest（2026-09-20 用户定名）：App 端
   MarketManager.installServerPackage 按 manifest 自动创建服务配置
   （nodejs 运行时启动，tcp 探活 9527）。

产出 zip 结构保持原顶层目录 lx-music-sync-server/，manifest 为 zip 根部
server.json（2026-09-20 用户定名），市场安装
解压到 sdcard/dsplayer/server/node/（根部 manifest 由 App 端跳过不落盘）。
"""
import hashlib
import io
import json
import os
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC_ZIP = os.path.join(
    ROOT, 'tmp', 'binary', 'lx-music-sync-server-v2.1.0-server.zip')
OUT_ZIP = os.path.join(ROOT, 'pack', 'dist', 'lx-sync-2.1.0.zip')

# 服务包 manifest（App 端 installServerPackage 消费）
MANIFEST = {
    "serviceId": "lx-sync",
    "serviceName": "洛雪同步",
    "workDir": "lx-music-sync-server",
    "entry": "index.js",
    "port": 9527,
    "healthType": "tcp",
    "version": "2.1.0",
    "desc": "洛雪音乐同步服务端 v2.1.0（来源 github.com/XCQ0607/lxserver，"
            "上游 lyswhut/lx-music-sync-server）：歌单/歌词多端同步 + Web "
            "控制台（浏览器访问 9527 端口，默认管理密码 123456，配置在 "
            "data/config.js 可改端口/用户）。需安装 nodejs 运行时插件；"
            "音乐标签写入依赖的桌面预编译库在 Android 上已降级（不影响同步）。",
}

# music-tag-native 无 binding 回退补丁（锚点为 napi-rs 模板原文）
STUB_PATCH_ANCHOR = """if (!nativeBinding) {
  if (loadErrors.length > 0) {
    throw new Error(
      `Cannot find native binding. ` +
        `npm has a bug related to optional dependencies (https://github.com/npm/cli/issues/4828). ` +
        'Please try `npm i` again after removing both package-lock.json and node_modules directory.',
      {
        cause: loadErrors.reduce((err, cur) => {
          cur.cause = err
          return cur
        }),
      },
    )
  }
  throw new Error(`Failed to load native binding`)
}"""

STUB_PATCH_NEW = """if (!nativeBinding) {
  // [DsPlayer patch] Android 等无预编译平台回退 stub：原逻辑直接 throw 会让
  // 服务启动链崩溃（server/fileCache.js 顶层 require）。降级为占位导出——
  // 核心同步/缓存功能不受影响；音乐标签写入等 tagger 能力在实例化时抛错
  //（调用侧已有 catch 降级，如 server.js MetaPicture creation failed 分支）。
  const _stubUnsupported = () => {
    throw new Error('music-tag-native: native binding unavailable on this platform (DsPlayer stub)')
  }
  class MusicTagger {
    constructor() {
      _stubUnsupported()
    }
  }
  class MetaPicture {
    constructor() {
      _stubUnsupported()
    }
  }
  nativeBinding = {
    MusicTagger,
    MetaPicture,
  }
}"""

TAGGER_ENTRY = 'lx-music-sync-server/node_modules/music-tag-native/index.js'

# archiver v8 stub（2026-09-20 真机实锤）：archiver v8 是 ESM 包
#（type:module），node24 require(ESM) 同步加载链上 core.js 的基类
# Transform（来自 readable-stream）为 undefined → 启动即崩
#（Class extends value undefined）。消费点为 WebDAV 备份与 elfinder
# 文件管理器（非同步核心）。修法 = 整包降级为 CJS stub：重写 package.json
#（type:commonjs + main:stub.cjs，去 exports）+ 注入 stub.cjs——require
# 不再进 ESM 链，archiver 能力调用时抛错由调用侧处理。
ARCHIVER_PKG_ENTRY = 'lx-music-sync-server/node_modules/archiver/package.json'
ARCHIVER_STUB_ENTRY = 'lx-music-sync-server/node_modules/archiver/stub.cjs'
ARCHIVER_PKG_STUB = json.dumps({
    "name": "archiver",
    "version": "8.0.0",
    "description": "[DsPlayer stub] streaming archiver degraded to stub on Android (ESM base class unavailable under node24 require(esm)); WebDAV backup / elfinder packaging degraded",
    "main": "stub.cjs",
}, indent=2) + '\n'
ARCHIVER_STUB_CJS = """'use strict';
// [DsPlayer stub] archiver v8 ESM 在 node24 require(esm) 链上基类 undefined
//（真机实锤 2026-09-20）。Android 上降级：创建归档时抛错，调用侧降级。
function create() {
  throw new Error('archiver: not supported on this platform (DsPlayer stub)')
}
module.exports = create
module.exports.create = create
module.exports.registerFormat = function registerFormat() {}
module.exports.isRegisteredFormat = function isRegisteredFormat() {
  return false
}
module.exports.ArchiverError = class ArchiverError extends Error {}
"""


def main() -> None:
    src = zipfile.ZipFile(SRC_ZIP)
    patched = 0
    with zipfile.ZipFile(OUT_ZIP, 'w', zipfile.ZIP_DEFLATED) as z:
        for n in src.namelist():
            if n.endswith('/'):
                continue
            if n == ARCHIVER_PKG_ENTRY:
                # 重写为 CJS stub 壳（原 ESM 入口不再被引用）
                z.writestr(n, ARCHIVER_PKG_STUB)
                z.writestr(ARCHIVER_STUB_ENTRY, ARCHIVER_STUB_CJS)
                patched += 1
                continue
            data = src.read(n)
            if n == TAGGER_ENTRY:
                text = data.decode('utf-8')
                if STUB_PATCH_ANCHOR not in text:
                    raise SystemExit(f'{n}: stub 补丁锚点未命中（材料已变？）')
                data = text.replace(STUB_PATCH_ANCHOR,
                                    STUB_PATCH_NEW).encode('utf-8')
                patched += 1
            z.writestr(n, data)
        z.writestr('server.json',
                   json.dumps(MANIFEST, ensure_ascii=False, indent=2) + '\n')
    if patched != 2:
        raise SystemExit(f'stub 补丁应用次数异常: {patched}（应=music-tag + archiver 共 2）')

    data = io.open(OUT_ZIP, 'rb').read()
    print(f'written {OUT_ZIP}')
    print(f'size {len(data)}  md5 {hashlib.md5(data).hexdigest()}')


if __name__ == '__main__':
    main()
