#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""DsPlayer PC 端 py 源执行 worker（docs/plugin/PC-PY-EXEC-DESIGN.md §5.1/§六）。

常驻 127.0.0.1 HTTP 服务，复用 engine.manager（与移动端 Chaquopy 插件同一份
代码，构建期从 plugin_python/app/src/main/python/ 拷入，禁止手抄副本）；
「init 后带缓存」由 manager 的实例 LRU 天然继承。

位置铁律：本脚本必须与 engine/、base/ 平级放 bin/ 根下——`python <script>`
的 sys.path[0] = 脚本所在目录，放 bin/ 根下 `import engine.manager` 直接可用；
embeddable 的 _pth 隔离模式忽略 PYTHONPATH，包内路径全靠 python312._pth 既有
三行（python312.zip / . / Lib/site-packages），spawn 侧不传 PYTHONPATH。

协议（§六）：全部 JSON in/out，envelope 与移动端 AIDL 完全一致（manager
模块级函数返回的 JSON 串原样作为响应体，Dart 侧 _parseJson/decodeResult
零适配消费）：
  GET  /ping           → {"success":true,"role":"dsplayer-py-worker","python":...,"engine":...}
  POST /load_source    {"path":"<本机绝对路径>"} → {"success":true,"key":"<sha256>"}
  POST /call           {"key","method","env","args"} → envelope 原样（manager.call 直通）
  POST /unload_source  {"key"} → {"success":true,"evicted":<n>}
  POST /set_fs_guard   {"mode"} → success 桩（PC 无 fs_guard 概念；
                        Dart applyFsGuardMode 静默消费，此路由只为日志干净）
"""
import argparse
import hashlib
import json
import os
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))  # bin/（engine/base 所在层）

from engine.manager import call as mgr_call, ping as mgr_ping, evict_script  # noqa: E402

SOURCES_DIR = Path(__file__).resolve().parent.parent / 'py_worker_sources'
ROLE = 'dsplayer-py-worker'


def _engine_md5() -> str:
    # 引擎指纹（收养判定的版本检查）：插件升级后残留旧 worker 会被收养
    # 复用——新引擎修复不生效且极难排查（1.1.5 slot 修复实测踩到）。Dart
    # 侧拿包内 manager.py 的 md5 对比，不一致不收养（换口 spawn 新 worker）
    try:
        return hashlib.md5(
            (Path(__file__).resolve().parent / 'engine' / 'manager.py')
            .read_bytes()).hexdigest()
    except OSError:
        return ''


ENGINE_MD5 = _engine_md5()

_last_active = time.time()


def _touch():
    global _last_active
    _last_active = time.time()


def _sniff_ext(head: bytes) -> str:
    if head[:4] == b'\x7fELF':
        return '.so'
    if head[:4] == b'\xcb\r\r\n':  # CPython 3.12 pyc magic（与 PySpiderService.kt 同款）
        return '.pyc'
    return '.py'


def load_source(path: str) -> dict:
    data = Path(path).read_bytes()  # Dart 侧传本机绝对路径
    if not data:
        return {'success': False, 'error': 'empty source file'}
    key = hashlib.sha256(data).hexdigest()
    dst = SOURCES_DIR / (key + _sniff_ext(data[:4]))
    if not dst.exists():
        SOURCES_DIR.mkdir(parents=True, exist_ok=True)
        # 临时文件 + rename 原子落盘，进程被杀不残留半截文件（Kotlin 层同款）
        tmp = dst.with_name(dst.name + '.tmp')
        tmp.write_bytes(data)
        try:
            os.replace(tmp, dst)
        except OSError:
            try:
                tmp.unlink()
            except OSError:
                pass
            # 同内容并发/残留场景：rename 失败但目标已存在则视为成功
            if not dst.exists():
                return {'success': False, 'error': 'rename failed'}
    return {'success': True, 'key': key}


def source_file_of(key: str):
    # 三形态查找 .so > .pyc > .py（PySpiderService.kt:228-234 同款）。
    # 热路径缓存（1.2.1 性能重构）：/call 每次都查三次文件系统 stat 是纯
    # 浪费——key→路径 dict 缓存（GIL 原子读写免锁；unload_source 删除源
    # 时同步逐出缓存项防悬空）
    cached = _src_path_cache.get(key)
    if cached is not None:
        return cached
    for ext in ('.so', '.pyc', '.py'):
        f = SOURCES_DIR / (key + ext)
        if f.exists():
            _src_path_cache[key] = f
            return f
    return None


_src_path_cache: dict = {}


def unload_source(key: str) -> dict:
    _src_path_cache.pop(key, None)  # 路径缓存逐出（防删后悬空命中）
    f = source_file_of(key)
    evicted = evict_script(str(f)) if f else 0
    if f:
        try:
            f.unlink()
        except OSError:
            pass
    return {'success': True, 'evicted': evicted}


class Handler(BaseHTTPRequestHandler):
    # 热路径日志静音（1.2.1）：ThreadingHTTPServer 每请求调 log_request →
    # print+flush 到 stdout 管道（Dart 侧逐行读），高频 /call 下是固定开销
    # ——请求级日志关闭，仅错误/异常走 except 分支打印
    def log_request(self, code='-', size='-'):
        pass

    def log_message(self, fmt, *args):  # 错误路径收敛为单行 stdout
        print(f'[py_worker] {fmt % args}', flush=True)

    def _send_json(self, obj, status=200):
        body = json.dumps(obj, ensure_ascii=False).encode('utf-8')
        self.send_response(status)
        self.send_header('Content-Type', 'application/json; charset=utf-8')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _send_raw(self, raw: bytes):
        # envelope JSON 串原样直通（manager 返回值不做二次包装）
        self.send_response(200)
        self.send_header('Content-Type', 'application/json; charset=utf-8')
        self.send_header('Content-Length', str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def _read_chunked(self) -> bytes:
        # Dart 侧 HttpClient（flutter_tester/真 app 引擎）POST 恒走
        # Transfer-Encoding: chunked（实测无 Content-Length 头）——按
        # RFC 7230 逐 chunk 解码（size 行 hex（可带 ;ext）→ data → CRLF）
        out = bytearray()
        while True:
            size = int(self.rfile.readline(64).split(b';')[0].strip() or b'0', 16)
            if size == 0:
                self.rfile.readline(64)  # trailer 段后的终 CRLF
                break
            out += self.rfile.read(size)
            self.rfile.readline(64)  # chunk 数据后的 CRLF
        return bytes(out)

    def _read_body(self) -> dict:
        te = (self.headers.get('Transfer-Encoding') or '').lower()
        if 'chunked' in te:
            raw = self._read_chunked()
        else:
            n = int(self.headers.get('Content-Length') or 0)
            raw = self.rfile.read(n) if n > 0 else b''
        if not raw:
            return {}
        return json.loads(raw.decode('utf-8'))

    def do_GET(self):
        _touch()
        if self.path.rstrip('/') == '/ping':
            info = json.loads(mgr_ping())
            info['role'] = ROLE  # 收养扫描的 worker 身份标识
            info['engine_md5'] = ENGINE_MD5  # 引擎指纹（收养版本检查）
            self._send_json(info)
        else:
            self._send_json({'success': False, 'error': f'no route: {self.path}'}, 404)

    def do_POST(self):
        _touch()
        try:
            body = self._read_body()
        except Exception as e:
            self._send_json({'success': False, 'error': f'bad json body: {e}'})
            return
        route = self.path.rstrip('/')
        try:
            if route == '/load_source':
                self._send_json(load_source(body.get('path', '')))
            elif route == '/call':
                f = source_file_of(body.get('key', ''))
                if f is None:
                    # 与 PySpiderService.kt:157 同文案——PySpiderClient 的
                    # unknown-key 自愈链按此串判定，勿改
                    self._send_json({'success': False, 'error': 'unknown key (source not loaded)'})
                else:
                    raw = mgr_call(str(f), body.get('method', ''),
                                   body.get('env', ''), body.get('args', '[]'))
                    self._send_raw(raw.encode('utf-8'))
            elif route == '/unload_source':
                self._send_json(unload_source(body.get('key', '')))
            elif route == '/set_fs_guard':
                self._send_json({'success': True, 'mode': body.get('mode', 'audit')})
            else:
                self._send_json({'success': False, 'error': f'no route: {self.path}'}, 404)
        except Exception as e:
            import traceback
            print(f'[py_worker] {route} failed: {e}\n{traceback.format_exc()}', flush=True)
            self._send_json({'success': False, 'error': str(e)})


class WorkerServer(ThreadingHTTPServer):
    # HTTPServer 默认 allow_reuse_address=1：Windows 的 SO_REUSEADDR 语义是
    # 「可重复绑同一端口」，会放行双 worker 并存——关掉保单实例严格语义
    #（第二实例 bind 即 EADDRINUSE 崩退）
    allow_reuse_address = False
    daemon_threads = True


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--port', type=int, required=True)  # Dart 侧探测选定后传入，必传
    args = ap.parse_args()
    srv = WorkerServer(('127.0.0.1', args.port), Handler)
    print(f'[py_worker] ready 127.0.0.1:{args.port} pid={os.getpid()} '
          f'sources={SOURCES_DIR}', flush=True)
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == '__main__':
    main()
