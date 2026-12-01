# DsPlayer Python 运行时 shim（musl-on-Android）
# 随包安装在 lib/python3.12/site-packages/ 下，解释器启动自动加载，无需 PYTHONPATH。
#
# 职责三件：
# 1. DNS 解析：musl 硬编码读 /etc/resolv.conf（Android 不存在）→ getaddrinfo
#    域名恒 Errno -3。patch socket.getaddrinfo：原版先行（数字 IP 原版必成），
#    失败时回落自查询。服务器收集顺序（参照 CNB2API Go 版 dns 包策略）：
#    DS_PY_DNS 环境变量 → /etc/resolv.conf → getprop net.dns1-4（探测，
#    app 域多半读不到但无害）→ /proc/net/route 默认网关（家用路由器通常
#    就是 DNS）→ 内置静态列表。查询 UDP 失败回落 TCP 53。结果缓存 5 分钟。
# 2. CA 证书：Android 无标准 CA bundle → ssl 首次用时读 SSL_CERT_FILE，
#    此处 setdefault 指向随包 cacert.pem（晚于解释器启动、早于任何 ssl 用）。
# 3. 可执行入口自愈：python3.12 的 INTERP=/lib/ld-musl-aarch64.so.1 在
#    Android 不存在，pip/multiprocessing 等 spawn sys.executable 必挂——
#    生成 bin/py.sh wrapper（#!/system/bin/sh + exec loader python "$@"）
#    并把 sys.executable 指过去。覆盖安装到新路径时 wrapper 自动重写。
import os
import random
import socket
import struct
import subprocess
import sys
import threading

_SHIM_DIR = os.path.dirname(os.path.abspath(__file__))
_PLUGIN_ROOT = os.path.dirname(os.path.dirname(os.path.dirname(_SHIM_DIR)))  # site-packages → python3.12 → lib → 插件根

# ---------- CA ----------
os.environ.setdefault('SSL_CERT_FILE', os.path.join(_SHIM_DIR, 'cacert.pem'))

# ---------- 可写目录（TMPDIR/HOME）----------
# Android 无 /tmp；部分 ROM（鸿蒙 4.2 实锤）app 进程 env 无 HOME、进程
# cwd 不可写 → tempfile 候选全灭，pip 下载/解包直接 FileNotFoundError
# （报错列表尾部 '~' 字面量 = HOME 未设时 expanduser 的占位）。显式指到
# 插件内可写目录，pip 临时文件与缓存全部落此。
_CACHE = os.path.join(_PLUGIN_ROOT, 'cache')
try:
    os.makedirs(_CACHE, exist_ok=True)
    os.environ.setdefault('TMPDIR', _CACHE)
    os.environ.setdefault('HOME', _CACHE)
except OSError:
    pass

# ---------- DNS ----------
_STATIC_DNS = ['223.5.5.5', '119.29.29.29', '114.114.114.114', '8.8.8.8', '1.1.1.1']
_dns_lock = threading.Lock()
_dns_servers = None          # 收集结果（进程内单次）
_ip_cache = {}               # host -> (ips, expire_ts)
_hosts_names = None          # /etc/hosts 本地名表（首用懒加载）


def _collect_dns_servers():
    servers, seen = [], set()

    def add(ip):
        ip = (ip or '').strip()
        if ip and ip not in seen:
            seen.add(ip)
            servers.append(ip)

    # 1. 环境变量 DS_PY_DNS（逗号/空白分隔，可带 :port）
    env = os.environ.get('DS_PY_DNS', '')
    for tok in env.replace(',', ' ').split():
        add(tok.split(':')[0])
    if servers:
        return servers

    # 2. /etc/resolv.conf（Android 通常不存在，探测无害）
    try:
        with open('/etc/resolv.conf') as f:
            for line in f:
                parts = line.split()
                if len(parts) >= 2 and parts[0] == 'nameserver':
                    add(parts[1])
    except OSError:
        pass
    if servers:
        return servers

    # 3. Android 系统属性探测（net.dns*；untrusted_app 域多半读不到）
    for prop in ('net.dns1', 'net.dns2', 'net.dns3', 'net.dns4'):
        try:
            out = subprocess.run(['getprop', prop], capture_output=True,
                                 timeout=2).stdout.decode(errors='ignore').strip()
            if out and _is_ipv4(out):
                add(out)
        except Exception:
            pass
    if servers:
        return servers

    # 4. 默认网关兜底（/proc/net/route 小端 hex；路由器通常兼 DNS）
    try:
        with open('/proc/net/route') as f:
            next(f)
            for line in f:
                cols = line.split()
                if len(cols) >= 3 and cols[1] == '00000000' and len(cols[2]) == 8:
                    try:
                        b = bytes.fromhex(cols[2])[::-1]
                    except ValueError:
                        continue
                    ip = '.'.join(str(x) for x in b)
                    if ip != '0.0.0.0':
                        add(ip)
                        break
    except OSError:
        pass

    # 5. 内置静态
    for ip in _STATIC_DNS:
        add(ip)
    return servers


def _is_ipv4(s):
    parts = s.split('.')
    if len(parts) != 4:
        return False
    try:
        return all(0 <= int(p) <= 255 for p in parts)
    except ValueError:
        return False


def _hosts_has(host):
    """host 是否为 /etc/hosts 里的本地名（localhost 等）。

    首次调用读一次建表（进程内缓存）；hosts 命中由原版解析（纯本地文件，
    不触 DNS 超时）。读取失败按普通域名处理（返回 False）。
    """
    global _hosts_names
    if _hosts_names is None:
        names = set()
        try:
            with open('/etc/hosts') as f:
                for line in f:
                    line = line.split('#', 1)[0].strip()
                    if not line:
                        continue
                    for name in line.split()[1:]:
                        names.add(name.lower())
        except OSError:
            pass
        _hosts_names = names
    return host.lower() in _hosts_names


def _skip_name(buf, pos, n):
    while pos < n:
        b = buf[pos]
        if b == 0:
            return pos + 1
        if b & 0xC0 == 0xC0:
            return pos + 2
        pos += b + 1
    return -1


def _dns_query_one(server, name, use_tcp):
    tid = random.randint(0, 65535)
    header = struct.pack('>HHHHHH', tid, 0x0100, 1, 0, 0, 0)
    q = b''.join(bytes([len(p)]) + p.encode() for p in name.rstrip('.').split('.')) + b'\x00'
    pkt = header + q + struct.pack('>HH', 1, 1)
    if use_tcp:
        s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    else:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.settimeout(3)
        if use_tcp:
            s.connect((server, 53))
            s.sendall(struct.pack('>H', len(pkt)) + pkt)
        else:
            s.sendto(pkt, (server, 53))
        data = s.recv(1024 if use_tcp else 512)
    except OSError:
        return []
    finally:
        s.close()
    if use_tcp:
        if len(data) < 2:
            return []
        ln = struct.unpack('>H', data[:2])[0]
        data = data[2:2 + ln]
    if len(data) < 12 or data[3] & 0x0F != 0:
        return []
    qdcount, ancount = struct.unpack('>HH', data[4:8])
    pos = 12
    for _ in range(qdcount):
        pos = _skip_name(data, pos, len(data))
        if pos < 0 or pos + 4 > len(data):
            return []
        pos += 4
    ips = []
    for _ in range(ancount):
        pos = _skip_name(data, pos, len(data))
        if pos < 0 or pos + 10 > len(data):
            break
        rtype, _, _, rdlen = struct.unpack('>HHIH', data[pos:pos + 10])
        pos += 10
        if pos + rdlen > len(data):
            break
        if rtype == 1 and rdlen == 4:
            ips.append('.'.join(str(b) for b in data[pos:pos + 4]))
        pos += rdlen
    return ips


def _resolve(host):
    import time
    now = time.time()
    with _dns_lock:
        hit = _ip_cache.get(host)
    if hit and hit[1] > now:
        return hit[0]
    global _dns_servers
    with _dns_lock:
        if _dns_servers is None:
            _dns_servers = _collect_dns_servers()
    ips = []
    for ns in _dns_servers:
        ips = _dns_query_one(ns, host, use_tcp=False) or _dns_query_one(ns, host, use_tcp=True)
        if ips:
            break
    with _dns_lock:
        _ip_cache[host] = (ips, now + 300)
    return ips


_orig_getaddrinfo = socket.getaddrinfo


def _patched_getaddrinfo(host, port, family=0, type=0, proto=0, flags=0):
    # 非字符串 / 空 / IP literal（v4 数字、含冒号的 v6）：原版不经 DNS
    # 立即返回，直通（数字地址原版必成）
    if not isinstance(host, str) or not host or _is_ipv4(host) or ':' in host:
        return _orig_getaddrinfo(host, port, family, type, proto, flags)
    # /etc/hosts 本地名（localhost 等）：原版走 hosts 文件解析，不触 DNS 超时
    if _hosts_has(host):
        return _orig_getaddrinfo(host, port, family, type, proto, flags)
    # 真域名：musl 缺 /etc/resolv.conf 时按默认 nameserver 127.0.0.1 黑洞死等
    # timeout(5s) 才抛 gaierror——原「原版先行」顺序让每次域名解析必先白等
    # 5 秒；播放链（ysp-live 等独立服务每拉流解析多个域名）/服务起播全被拖死
    #（2026-10-17 真机实锤：python 运行时直跑版每域名 5s，沙盒版因 rootfs
    # 有 resolv.conf 毫秒级）。自查询放前把域名解析拉回毫秒级（5 分钟 TTL
    # 缓存）；自查询全败才回落原版——保留 hosts 变体与错误语义的最终兜底
    #（届时才付 5s 超时，可接受）
    ips = _resolve(host)
    if not ips:
        return _orig_getaddrinfo(host, port, family, type, proto, flags)
    fam = family if family in (socket.AF_INET, socket.AF_INET6) else socket.AF_INET
    typ = type or socket.SOCK_STREAM
    return [(fam, typ, proto, '', (ip, port)) for ip in ips]


socket.getaddrinfo = _patched_getaddrinfo

# ---------- 可执行入口自愈 ----------
_WRAPPER_PATH = os.path.join(_PLUGIN_ROOT, 'bin', 'py.sh')
_LOADER = os.path.join(_PLUGIN_ROOT, 'bin', 'ld-musl-aarch64.so.1')
_PYBIN = os.path.join(_PLUGIN_ROOT, 'bin', 'python3.12')


def _ensure_wrapper():
    if not (os.path.isfile(_LOADER) and os.path.isfile(_PYBIN)):
        return  # 布局不符（如被单独拷走）：不动
    want = f'#!/system/bin/sh\nexec "{_LOADER}" "{_PYBIN}" "$@"\n'
    try:
        if os.path.isfile(_WRAPPER_PATH):
            with open(_WRAPPER_PATH) as f:
                if f.read() == want:
                    return
        with open(_WRAPPER_PATH, 'w') as f:
            f.write(want)
        os.chmod(_WRAPPER_PATH, 0o755)
    except OSError:
        return  # 只读环境（如宿主只读视图）下静默


_ensure_wrapper()
if os.path.isfile(_WRAPPER_PATH):
    sys.executable = _WRAPPER_PATH

# ---------- pip 平台标签修复：musllinux wheel 识别 ----------
# 本环境 loader 不在 /lib/ld-musl-<arch>.so.1（packaging._musllinux 的
# 探测路径），pip 判不出 musl → musllinux wheel 全被跳过 → C 扩展包
#（lxml/numpy 等）回落源码编译必败（设备无编译器/开发库）。patch 探测
# 函数：失败时按随包 musl 1.2 伪造 → musllinux_1_2 及以下标签全生成。
# 仅 '-m' 场景启用（pip 子进程；普通服务脚本 argv 无此 token 零开销；
# 注意 loader 显式调用形态下 -m 的模块名 token 在本处已被 runpy 消费，
# 不能判 'pip' in argv——真机实锤 sys.argv=['-m','--version']）。
def _patch_musllinux_tags():
    if '-m' not in sys.argv:
        return
    import importlib
    try:
        m = importlib.import_module('pip._vendor.packaging._musllinux')
        orig = m._get_musl_version
        vi = m._MuslVersion  # pip 26 vendored 版仅 (major, minor) 两字段
    except Exception:
        return

    def patched(executable=None, _o=orig, _v=vi):
        try:
            v = _o(executable)
        except Exception:
            # 原版探测会 spawn sys.executable——部分 ROM（鸿蒙 4.2 实锤）
            # app 域 fork/exec 受限直接 OSError，未捕获会整个 pip 装包失败
            #（'/lib/ld-musl-aarch64.so.1' ENOENT 冒泡）。spawn 失败一律
            # 伪造：musllinux 标签照常生成，wheel 由已加载 musl 满足 NEEDED
            v = None
        return v if v is not None else _v(1, 2)

    m._get_musl_version = patched


_patch_musllinux_tags()
