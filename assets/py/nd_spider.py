#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# —— 多源合映移植注记（2026-12-02）：本文件为 DS 官方 1.2.7 随包
# nd_spider.py 原文（实验室网盘管理主源，Emby/WebDAV/Alist 三协议），
# 由壳侧 NetdiskStationSync 释放到应用支持目录 netdisks/ 后经
# PySourceStore 外部路径注册为 py-local 站点，账号配置走站点 ext。
"""网盘管理主源（实验室·WebDAV / Alist / Emby 三协议客户端）。

设计唯一事实源：docs/lab/NETDISK-DESIGN.md（v2 校审版）。壳子只提供账号
UI 与站点同步；本文件按 ext 配置的 ndType 分发三个客户端，六方法全部
薄壳转发。协议端点/参数以设计文档 §一~§三 事实表为准（drpy-node
emby.py ∪ Emby[优].js / webdav[盘] ∪ webdav影视 ∪ utils/webdav.js /
alist.js 全功能点并集），不自行臆造。

形态要点：
- vod_id 自包含编码（§6.2）：目录 ``vdir://<b64(路径)>``、文件
  ``vitem://<b64(路径)>``（字幕尾缀 ``@@@<b64(字幕路径)>``）、Emby
  ``emby://<itemId>``——路径含 ``$#/`` 等 T4 分隔符/URL 语义冲突字符，
  b64 一劳永逸，解码仅在本源内做，壳子全程不透明串。
- WebDAV 播放走壳子现成 ``/mediaProxy`` 流式代理（独立 isolate、Range
  透传/206），Basic Auth 不随直链下发播放器；同时带 rawUrl/rawHeaders
  供宿主代理端点失效时直连自愈。**严禁 py localProxy 整 body 方案**
  （4GB 电影会整段进内存，§2.3/§7.1 已废除）。
- 顶部只 import 标准库；requests 延迟到 _http_request 内 import——
  ``python -I nd_spider.py`` 直跑 _selftest() 零依赖零网络可过（http
  层注入 stub，见文件尾）。
"""

import base64
import datetime
import json
import math
import re
import sys
import time
import urllib.parse
import uuid
import xml.etree.ElementTree as ET

try:
    from base.spider import BaseSpider
except ImportError:  # pragma: no cover - 引擎内恒命中上一分支
    try:
        from t4.base.spider import BaseSpider
    except ImportError:
        class _LocalBase(object):
            """本机直跑兜底基类（仅 ``python -I nd_spider.py`` 自检用；
            引擎环境恒命中上面的 base.spider 分支）。"""

            def __init__(self, query_params=None, t4_api=None):
                self.query_params = query_params or {}
                self.t4_api = t4_api or ''
                self._cache = {}

            def getCache(self, key):
                item = self._cache.get(key)
                if item is None:
                    return None
                if item['expire'] and time.time() > item['expire']:
                    del self._cache[key]
                    return None
                return item['value']

            def setCache(self, key, value, expire=None):
                self._cache[key] = {
                    'value': value,
                    'expire': (time.time() + expire) if expire else None,
                }

        BaseSpider = _LocalBase

# ==================== 常量与公共工具（§6.1 公共模块） ====================

VDIR = 'vdir://'
VITEM = 'vitem://'
EMBY_ID = 'emby://'
SUB_MARK = '@@@'
ALL_MARK = '#all#'        # show=all 标记（detail 本目录线路排首）
SINGLE_MARK = '#single#'  # show=single 标记（detail 仅此文件线路排首）
SEARCH_MARK = '#search#'  # 搜索结果标记（detail vod_name 加 [搜]）
NO_DATA = 'no_data'
PAGE_SIZE = 100           # 虚拟分页（W12：全量拉取→排序→100/页）
UA = 'Mozilla/5.0'
EMBY_UA = 'Yamby/1.0.2(Android'

# showAll=false 排除表（webdav影视 excludeExts 全表照搬，W6）
EXT_EXCLUDE = (
    'nfo', 'txt', 'pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx',
    'jpg', 'jpeg', 'png', 'gif', 'bmp', 'webp', 'ico', 'svg',
    'zip', 'rar', '7z', 'tar', 'gz', 'bz2',
    'exe', 'msi', 'bat', 'cmd', 'sh', 'dmg', 'pkg',
    'ini', 'cfg', 'conf', 'config', 'xml', 'json', 'yml', 'yaml',
    'url', 'lnk', 'torrent', 'md', 'log', 'db', 'sqlite',
)

# 字幕扩展名（alist.js is_subt；A9）
SUB_EXTS = ('srt', 'ass', 'scc', 'stl', 'ttml')

# 可播媒体扩展名（alist.js isMedia 全表照搬）
MEDIA_EXTS = ('dff', 'dsf', 'mp3', 'aac', 'wav', 'wma', 'cda', 'flac',
              'm4a', 'mid', 'mka', 'mp2', 'mpa', 'mpc', 'ape', 'ofr',
              'ogg', 'ra', 'wv', 'tta', 'ac3', 'dts', 'tak', 'webm',
              'wmv', 'mpeg', 'mov', 'ram', 'swf', 'mp4', 'avi', 'rm',
              'rmvb', 'flv', 'mpg', 'mkv', 'm3u8', 'ts', '3gp', 'asf')

MEDIA_RE = re.compile(r'\.(%s)$' % '|'.join(MEDIA_EXTS), re.I)
SUB_RE = re.compile(r'\.(%s)$' % '|'.join(SUB_EXTS), re.I)
EXCLUDE_RE = re.compile(r'\.(%s)$' % '|'.join(EXT_EXCLUDE), re.I)

# 排序 filters（9 档 order + show 单集/全集；W7/A15）
FILTER_ORDER_VALUE = [
    {'n': '名称⬆️', 'v': 'vod_name_asc'}, {'n': '名称⬇️', 'v': 'vod_name_desc'},
    {'n': '中英⬆️', 'v': 'vod_cn_asc'}, {'n': '中英⬇️', 'v': 'vod_cn_desc'},
    {'n': '时间⬆️', 'v': 'vod_time_asc'}, {'n': '时间⬇️', 'v': 'vod_time_desc'},
    {'n': '大小⬆️', 'v': 'vod_size_asc'}, {'n': '大小⬇️', 'v': 'vod_size_desc'},
    {'n': '无', 'v': 'none'},
]
FILTER_SHOW_VALUE = [{'n': '单集', 'v': 'single'}, {'n': '全集', 'v': 'all'}]

# 排序模式记忆（对齐 alist.js detail_order 全局态：选过「无」后未传
# order 的调用不再自动排序）
_detail_order = 'name'


def b64e(text):
    return base64.b64encode(str(text).encode('utf-8')).decode('utf-8')


def b64d(text):
    try:
        return base64.b64decode(text).decode('utf-8')
    except Exception:
        return ''


def strip_marks(vid):
    """剥 show/search 标记（b64 载体前必须剥，否则解码失败）"""
    return str(vid).replace(ALL_MARK, '').replace(SINGLE_MARK, '') \
        .replace(SEARCH_MARK, '')


def human_size(sz):
    """人性化大小（alist.js get_size 全量照搬：B/KB/MB/GB/TB，.00 压缩）"""
    try:
        sz = int(sz)
    except (TypeError, ValueError):
        return ''
    if sz <= 0:
        return ''
    if sz > 1024 * 1024 * 1024 * 1024.0:
        sz /= (1024 * 1024 * 1024 * 1024.0)
        filesize = 'TB'
    elif sz > 1024 * 1024 * 1024.0:
        sz /= (1024 * 1024 * 1024.0)
        filesize = 'GB'
    elif sz > 1024 * 1024.0:
        sz /= (1024 * 1024.0)
        filesize = 'MB'
    elif sz > 1024.0:
        sz /= 1024.0
        filesize = 'KB'
    else:
        filesize = 'B'
    size_str = ('%.2f' % sz) + filesize
    index = size_str.find('.')
    if index >= 0 and size_str[index + 1:index + 3] == '00':
        return size_str[:index] + filesize  # '5.00MB' → '5MB'（照 JS 压缩）
    return size_str


def _natural_key(s):
    """naturalSort 数字段感知键（『第2集 < 第10集』；大小写敏感，与
    alist.js naturalSort caseSensitive: true 语义对齐；数字段排纯文本段前）"""
    s = '' if s is None else str(s)
    out = []
    for t in re.split(r'(\d+)', s):
        if t == '':
            continue
        if t.isdigit():
            out.append((0, int(t), ''))
        else:
            out.append((1, 0, t))
    return out


def _sort_by_name(items, key='vod_name', order='asc'):
    return sorted(items, key=lambda x: _natural_key(x.get(key, '')),
                  reverse=(order == 'desc'))


def _sort_by_cn(items, key='vod_name', order='asc'):
    # ponytail: 中文 localeCompare 需 ICU/拼音表，无依赖环境下退化为
    # 码点序（与名称排序同序；该档在纯 CJK 名称下与「名称」档等效，
    # 升级路径=引入拼音表或引擎侧 locale）
    return sorted(items, key=lambda x: str(x.get(key, '')),
                  reverse=(order == 'desc'))


def _time_int(s):
    if not s:
        return 0
    try:
        t = str(s).replace('Z', '+00:00')
        return datetime.datetime.fromisoformat(t).timestamp()
    except Exception:
        pass
    try:
        return datetime.datetime.strptime(
            str(s)[:29], '%a, %d %b %Y %H:%M:%S %Z').timestamp()
    except Exception:
        pass
    try:
        return datetime.datetime.strptime(
            str(s)[:25], '%a, %d %b %Y %H:%M:%S').timestamp()
    except Exception:
        return 0


def _sort_by_time(items, key='vod_time', order='asc'):
    return sorted(items, key=lambda x: _time_int(x.get(key, '')),
                  reverse=(order == 'desc'))


def _to_num(v):
    try:
        return float(v)
    except (TypeError, ValueError):
        return 0


def _sort_by_size(items, key='vod_size', order='asc'):
    return sorted(items, key=lambda x: _to_num(x.get(key)),
                  reverse=(order == 'desc'))


def apply_order(all_list, fl):
    """排序消费（alist.js category 排序段照搬；未传 order 默认名称正序）"""
    global _detail_order
    order = (fl or {}).get('order')
    if order:
        key = '_'.join(order.split('_')[:-1])
        o = order.split('_')[-1]
        if 'name' in key:
            _detail_order = 'name'
            return _sort_by_name(all_list, key, o)
        if 'cn' in key:
            _detail_order = 'cn'
            return _sort_by_cn(all_list, 'vod_name', o)
        if 'time' in key:
            _detail_order = 'time'
            return _sort_by_time(all_list, key, o)
        if 'size' in key:
            _detail_order = 'size'
            return _sort_by_size(all_list, key, o)
        if order == 'none':
            _detail_order = 'none'
        return all_list
    if _detail_order != 'none':
        return _sort_by_name(all_list, 'vod_name', 'asc')
    return all_list


def paginate(all_list, pg):
    """虚拟分页（W12）：全量列表已排好序，按 PAGE_SIZE 切页"""
    total = len(all_list)
    pagecount = max(1, int(math.ceil(total / float(PAGE_SIZE))))
    page = max(1, int(pg or 1))
    start = (page - 1) * PAGE_SIZE
    return {
        'page': page,
        'pagecount': pagecount,
        'limit': PAGE_SIZE,
        'total': total,
        'list': all_list[start:start + PAGE_SIZE],
    }


def sanitize_name(name):
    """列表名清洗（A8：$#/ 均为 T4/路径语义字符）"""
    return str(name or '').replace('$', '').replace('#', '')


def sanitize_ep_name(name):
    """选集名清洗（E13，py emby 版防炸替换）"""
    return str(name or '').replace('#', '-').replace('$', '|').strip()


def no_data_entry(err=''):
    """A11 错误哨兵条目（防无限请求；错误信息进 vod_actor 便于诊断）"""
    return {
        'vod_id': NO_DATA,
        'vod_name': '无数据，防无限请求',
        'vod_remarks': '不要点，会崩的',
        'vod_actor': str(err or '')[:300],
    }


def levenshtein(a, b):
    if a == b:
        return 0
    if not a:
        return len(b)
    if not b:
        return len(a)
    prev = list(range(len(b) + 1))
    for i, ca in enumerate(a):
        cur = [i + 1]
        for j, cb in enumerate(b):
            cur.append(min(prev[j + 1] + 1, cur[j] + 1,
                           prev[j] + (0 if ca == cb else 1)))
        prev = cur
    return prev[-1]


def similarity(a, b):
    """相似度 = 100 - 100*编辑距离/maxlen（alist.js levenshteinDistance）"""
    m = max(len(str(a)), len(str(b)))
    if m == 0:
        return 100.0
    return 100 - 100.0 * levenshtein(str(a), str(b)) / m


def match_subtitles(vod_files, sub_names):
    """A9 字幕匹配（alist.js category 字幕段照搬）：单视频取最高相似度
    （含 chs 简体加权 +100）；多视频逐个取相似度 >60 的最佳字幕。
    返回 {vod_files 索引: 字幕名}。"""
    mounted = {}
    if not sub_names:
        return mounted
    if len(vod_files) == 1:
        if len(sub_names) == 1:
            mounted[0] = sub_names[0]
        else:
            def score(name):
                return (100 if 'chs' in name else 0) + similarity(
                    name, vod_files[0].get('vod_name', ''))
            mounted[0] = max(sub_names, key=score)
        return mounted
    for i, vod in enumerate(vod_files):
        best, best_sim = None, 60.0
        for s in sub_names:
            sim = similarity(s, vod.get('vod_name', ''))
            if sim > best_sim:
                best, best_sim = s, sim
        if best:
            mounted[i] = best
    return mounted


def _local(tag):
    """XML 宽松局部名（兼容 Nginx dav/NextCloud/Alist 内置 dav 方言）"""
    t = tag
    if isinstance(t, str) and '}' in t:
        t = t.rsplit('}', 1)[-1]
    return t.lower() if isinstance(t, str) else ''


def make_filters():
    return [{
        'key': 'order',
        'name': '排序',
        'value': FILTER_ORDER_VALUE,
    }, {
        'key': 'show',
        'name': '播放展示',
        'value': FILTER_SHOW_VALUE,
    }]


def _http_request(method, url, **kw):
    """统一 http 出口：requests 延迟导入（顶部只进标准库；引擎内有真实
    requests，_selftest 直跑时向 sys.modules 注入 stub）。verify 默认
    False 对齐账号 allowInsecure 容忍自签语义。"""
    import requests  # noqa: 延迟导入见 docstring
    kw.setdefault('timeout', 30)
    kw.setdefault('verify', False)
    kw.setdefault('allow_redirects', True)
    return requests.request(method, url, **kw)


def parse_filters(extend, filter_on):
    """extend 形态归一：py 通道 category 的 extend 是对象/空串（filter=1
    恒置位）；过滤选择在 extend dict 里（order/show）。"""
    fl = {}
    if not filter_on:
        return fl
    if isinstance(extend, dict):
        fl = dict(extend)
    elif isinstance(extend, str) and extend.strip():
        try:
            parsed = json.loads(extend)
            if isinstance(parsed, dict):
                fl = parsed
        except Exception:
            pass
    return fl


def _san_str(v):
    return str(v) if v is not None else ''


def _media_proxy_base(spider):
    """壳子 /mediaProxy 基址派生（t4_api = <origin>/api/<key>/proxy?...）。
    网关未就绪（proxyUrl 空）返回空串——调用方回落直连 + header 通道。"""
    api = getattr(spider, 't4_api', '') or ''
    if '/api/' in api:
        return api.split('/api/')[0] + '/mediaProxy'
    return ''


def _quote_url(url):
    return urllib.parse.quote(str(url), safe='')


def _d_url(server, path):
    """Alist /d 直拼（encodeURI 语义：保留路径结构与常用标点）"""
    return urllib.parse.quote(str(server) + '/d' + str(path),
                              safe="/:=&?+$,;@()!*'#")


# ==================== NdWebdavClient（§二） ====================

class NdWebdavClient(object):
    """WebDAV 客户端（webdav[盘] ∪ webdav影视 ∪ utils/webdav.js ∪
    webdav-proxy.js 功能并集；W1-W12/W15）。"""

    def __init__(self, cfg, spider):
        self._spider = spider
        self.base = str(cfg.get('url') or '').strip().rstrip('/')
        self.user = str(cfg.get('user') or '')
        self.pwd = str(cfg.get('pass') or '')
        self.insecure = cfg.get('insecure', True)
        self.timeout = int(_to_num(cfg.get('timeout') or 30)) or 30
        self.show_all = bool(cfg.get('showAll'))
        self.headers = dict(cfg.get('headers') or {})
        self.root = str(cfg.get('root') or '/') or '/'

    # ---- http ----
    def _req(self, method, path, depth=None, body=None):
        hdrs = {'Content-Type': 'application/xml'}
        if self.user:
            cred = base64.b64encode(
                ('%s:%s' % (self.user, self.pwd)).encode('utf-8')).decode()
            hdrs['Authorization'] = 'Basic ' + cred
        hdrs.update(self.headers)
        if depth is not None:
            hdrs['Depth'] = str(depth)
        return _http_request(method, self._file_url(path), headers=hdrs,
                             data=body, timeout=self.timeout)

    # ---- 路径 ----
    def _base_path(self):
        try:
            p = urllib.parse.urlsplit(self.base).path or ''
        except Exception:
            p = ''
        if p and not p.startswith('/'):
            p = '/' + p
        return p

    def _file_url(self, path):
        return self.base + urllib.parse.quote(str(path), safe='/')

    def _normalize_response_path(self, href):
        base_path = self._base_path()
        if base_path and href.startswith(base_path):
            href = href[len(base_path):]
        if not href.startswith('/'):
            href = '/' + href
        return href

    # ---- PROPFIND（W3/W4）----
    def _parse_multistatus(self, xml_text):
        items = []
        try:
            root = ET.fromstring(xml_text)
        except Exception as e:
            raise RuntimeError('PROPFIND 响应解析失败（方言兼容）: %s' % e)
        for resp in root.iter():
            if _local(resp.tag) != 'response':
                continue
            href = ''
            prop = None
            for el in resp.iter():
                t = _local(el.tag)
                if t == 'href' and not href:
                    href = (el.text or '').strip()
                elif t == 'propstat' and prop is None:
                    cur, stat_ok = None, True
                    for sub in el.iter():
                        st = _local(sub.tag)
                        if st == 'prop':
                            cur = sub
                        elif st == 'status' and '200' not in (sub.text or ''):
                            stat_ok = False
                    if stat_ok:
                        prop = cur
            if not href or prop is None:
                continue
            try:
                href = urllib.parse.unquote(href)
            except Exception:
                pass
            path = self._normalize_response_path(href)
            if not path or path == '/':
                continue
            name = path.rstrip('/').rsplit('/', 1)[-1]
            item = {'name': name, 'path': path, 'isDirectory': False,
                    'size': 0, 'contentType': None, 'lastModified': None,
                    'etag': None}
            for el in prop.iter():
                t = _local(el.tag)
                if t == 'resourcetype':
                    if any(_local(c.tag) == 'collection' for c in el):
                        item['isDirectory'] = True
                elif t == 'getcontentlength':
                    try:
                        item['size'] = int((el.text or '0').strip())
                    except ValueError:
                        pass
                elif t == 'getlastmodified':
                    item['lastModified'] = (el.text or '').strip()
                elif t == 'getcontenttype':
                    item['contentType'] = (el.text or '').strip()
                elif t == 'getetag':
                    item['etag'] = (el.text or '').strip()
            items.append(item)
        return items

    def list(self, path=None):
        """W3 PROPFIND Depth:1 列目录（30s 元数据缓存）"""
        path = path if path is not None else self.root
        key = 'wd_list:%s' % path
        cached = self._spider.getCache(key)
        if cached is not None:
            return cached
        body = ('<?xml version="1.0" encoding="utf-8" ?>'
                '<D:propfind xmlns:D="DAV:"><D:allprop/></D:propfind>')
        r = self._req('PROPFIND', path, depth=1, body=body)
        if r.status_code == 401:
            raise RuntimeError('WebDAV 认证失败（HTTP 401）')
        if r.status_code == 404:
            raise RuntimeError('目录不存在（HTTP 404）: %s' % path)
        if r.status_code >= 400:
            raise RuntimeError('PROPFIND 失败（HTTP %s）: %s'
                               % (r.status_code, path))
        # 目录自身条目跳过（Depth:1 响应含 self，utils/webdav.js 同语义）
        items = [it for it in self._parse_multistatus(r.text)
                 if it['path'].rstrip('/') != str(path).rstrip('/')]
        self._spider.setCache(key, items, 30)
        return items

    def get_info(self, path):
        """W4 PROPFIND Depth:0 文件详情（5min 缓存，utils getInfo 语义）"""
        key = 'wd_info:%s' % path
        cached = self._spider.getCache(key)
        if cached is not None:
            return cached
        body = ('<?xml version="1.0" encoding="utf-8" ?>'
                '<D:propfind xmlns:D="DAV:"><D:allprop/></D:propfind>')
        r = self._req('PROPFIND', path, depth=0, body=body)
        if r.status_code >= 400:
            raise RuntimeError('获取文件信息失败（HTTP %s）: %s'
                               % (r.status_code, path))
        items = self._parse_multistatus(r.text)
        target = None
        for it in items:
            if it['path'].rstrip('/') == str(path).rstrip('/'):
                target = it
                break
        if target is None and items:
            target = items[0]  # Depth:0 严格响应只含自身，取首条兜底
        if target is None:
            raise RuntimeError('资源无可读属性: %s' % path)
        self._spider.setCache(key, target, 300)
        return target

    # ---- 播放（W10/W11，v2：mediaProxy + rawUrl 双保险）----
    def auth_headers(self):
        headers = {}
        if self.user:
            cred = base64.b64encode(
                ('%s:%s' % (self.user, self.pwd)).encode('utf-8')).decode()
            headers['Authorization'] = 'Basic ' + cred
        headers.update(self.headers)
        return headers

    def play(self, path):
        url = self._file_url(path)
        headers = self.auth_headers()
        base = _media_proxy_base(self._spider)
        if base:
            proxied = '%s?url=%s&headers=%s' % (
                base, _quote_url(url), _quote_url(json.dumps(headers)))
            # Basic Auth 经代理注入，播放器零头；rawUrl/rawHeaders 供宿主
            # 防污染自愈直连（W11）
            return {'parse': 0, 'url': proxied, 'header': {},
                    'rawUrl': url, 'rawHeaders': headers}
        # 网关未就绪：直连兜底（头走 header 通道）
        return {'parse': 0, 'url': url, 'header': headers}

    # ---- 六方法数据面 ----
    def root_tid(self):
        root = self.root if self.root.endswith('/') else self.root + '/'
        return VDIR + b64e(root)

    def home(self, fl):
        tid = self.root_tid()
        return {'class': [{'type_id': tid, 'type_name': '根目录'}],
                'filters': {tid: make_filters()} if fl else {}}

    def entry_item(self, it):
        """W5/W6/W7 条目映射：folder/file tag + b64 vod_id + remarks"""
        is_dir = bool(it.get('isDirectory'))
        name = it.get('name') or ''
        path = it.get('path') or ''
        if is_dir:
            return {
                'vod_id': VDIR + b64e(path if path.endswith('/')
                                      else path + '/'),
                'vod_name': sanitize_name(name),
                'vod_tag': 'folder',
                'vod_remarks': '',
                'vod_content': '',
            }
        if not self.show_all and EXCLUDE_RE.search(name):
            return None
        return {
            'vod_id': VITEM + b64e(path),
            'vod_name': sanitize_name(name),
            'vod_tag': 'file',
            'vod_remarks': human_size(it.get('size') or 0),
            'vod_content': it.get('contentType') or '',
        }

    def category(self, tid, pg, extend, filter_on):
        pure = strip_marks(str(tid))
        path = b64d(pure[len(VDIR):]) if pure.startswith(VDIR) else self.root
        items = self.list(path)
        all_list = []
        vod_files = []
        for it in items:
            entry = self.entry_item(it)
            if entry is None:
                continue
            all_list.append(entry)
            if entry['vod_tag'] == 'file' and \
                    MEDIA_RE.search(entry['vod_name']):
                vod_files.append(entry)
        fl = parse_filters(extend, filter_on)
        show = fl.get('show')
        for entry in vod_files:
            if show == 'all' and not entry['vod_id'].endswith(ALL_MARK):
                entry['vod_id'] += ALL_MARK
            elif show == 'single' and \
                    not entry['vod_id'].endswith(SINGLE_MARK):
                entry['vod_id'] += SINGLE_MARK
        all_list = apply_order(all_list, fl)
        return paginate(all_list, pg)

    def detail(self, ids):
        """W4/W8：文件详情 + 双线路（本目录$$$仅此文件，§6.4）"""
        raw = str(ids[0])
        pure = strip_marks(raw)
        path = b64d(pure[len(VITEM):]) if pure.startswith(VITEM) else pure
        info = self.get_info(path)
        name = info.get('name') or path.rstrip('/').rsplit('/', 1)[-1]
        mtime = ''
        if info.get('lastModified'):
            ti = _time_int(info['lastModified'])
            if ti:
                mtime = datetime.datetime.fromtimestamp(ti).strftime(
                    '%Y-%m-%d %H:%M:%S')
        vod = {
            'vod_id': raw,
            'vod_name': sanitize_name(name),
            'vod_pic': '',
            'type_name': '网盘文件',
            'vod_remarks': human_size(info.get('size') or 0),
            # W4：路径+mtime/size/etag/contentType 诊断字段
            'vod_content': '%s\n上次修改时间:%s' % (path, mtime),
            'vod_director': info.get('etag') or '',
            'vod_actor': info.get('contentType') or '',
        }
        single = '%s$%s' % (sanitize_ep_name(name), pure)
        dir_path = path.rsplit('/', 1)[0] + '/'
        siblings = []
        try:
            page = self.category(VDIR + b64e(dir_path), 1, {}, False)
            for entry in page.get('list') or []:
                if entry['vod_tag'] == 'file' and \
                        MEDIA_RE.search(entry['vod_name']) and \
                        entry['vod_id'] != pure:
                    siblings.append(entry)
        except Exception:
            siblings = []
        urls_all = '#'.join(
            ['%s$%s' % (sanitize_ep_name(name), pure)] +
            ['%s$%s' % (sanitize_ep_name(s['vod_name']), s['vod_id'])
             for s in siblings])
        from_line, play_url = '本目录$$$仅此文件', '%s$$$%s' % (urls_all, single)
        if pure.endswith(SINGLE_MARK):
            from_line = '仅此文件$$$本目录'
            play_url = '%s$$$%s' % (single, urls_all)
        vod['vod_play_from'] = from_line
        vod['vod_play_url'] = play_url
        return {'list': [vod]}

    def play_content(self, flag, vid):
        pure = strip_marks(str(vid))
        path = b64d(pure[len(VITEM):]) if pure.startswith(VITEM) else pure
        return self.play(path)


# ==================== NdAlistClient（§三） ====================

class NdAlistClient(object):
    """Alist/OpenList 客户端（alist.js 全功能点；A1-A18）。"""

    def __init__(self, cfg, spider):
        self._spider = spider
        self.server = str(cfg.get('url') or '').strip().rstrip('/')
        self.user = str(cfg.get('user') or '')
        self.pwd = str(cfg.get('pass') or '')
        self.token = str(cfg.get('token') or '')
        self.root = str(cfg.get('root') or '/') or '/'
        self.show_all = bool(cfg.get('showAll'))
        self.timeout = int(_to_num(cfg.get('timeout') or 30)) or 30
        self.headers = dict(cfg.get('headers') or {})
        self.passwords = dict(cfg.get('passwords') or {})
        if self.pwd and '/' not in self.passwords:
            self.passwords['/'] = self.pwd  # root 密码归一（A3）
        self._path_param = sorted(self.passwords.keys(), key=len)
        self.settings = None

    # ---- http ----
    def _req(self, method, url, data=None):
        hdrs = {'User-Agent': UA, 'content-type': 'application/json'}
        if self.token:
            hdrs['Authorization'] = self.token
        elif self.user:
            cred = base64.b64encode(
                ('%s:%s' % (self.user, self.pwd)).encode('utf-8')).decode()
            hdrs['Authorization'] = 'Basic ' + cred
        hdrs.update(self.headers)
        return _http_request(method, url, data=data, headers=hdrs,
                             timeout=self.timeout)

    def get_params(self, path):
        """A3 目录密码前缀注入（_path_param 按长度升序，首个前缀命中；
        账号模型 passwords 是 path→pwd 明文表，请求体取 'password' 键）"""
        pwd = None
        for k in self._path_param:
            if str(path).startswith(k):
                pwd = self.passwords.get(k)
                break
        params = {'path': path}
        if isinstance(pwd, dict):
            params.update(pwd)
        elif pwd:
            params['password'] = str(pwd)
        return params

    # ---- A1 v2/v3 探测 ----
    def detect(self):
        if self.settings is not None:
            return self.settings
        key = 'alist_settings:%s' % self.server
        cached = self._spider.getCache(key)
        if cached is not None:
            self.settings = cached
            return cached
        r = self._req('GET', self.server + '/api/public/settings')
        if r.status_code >= 400:
            raise RuntimeError('Alist settings 探测失败（HTTP %s）'
                               % r.status_code)
        try:
            body = json.loads(r.text)
        except Exception as e:
            raise RuntimeError('Alist settings 响应异常: %s' % e)
        data = body.get('data') if isinstance(body, dict) else body
        settings = {'v3': False, 'title': '', 'version': ''}
        if isinstance(data, list):
            # 响应数组 = v2（含 key/value 项）
            for it in data:
                if not isinstance(it, dict):
                    continue
                if it.get('key') == 'title':
                    settings['title'] = str(it.get('value') or '')
                elif it.get('key') == 'version':
                    settings['version'] = str(it.get('value') or '')
        elif isinstance(data, dict):
            # 响应对象 = v3（data.version；OpenList 同形态）
            settings['v3'] = True
            settings['title'] = str(data.get('title') or '')
            settings['version'] = str(data.get('version') or '')
        self.settings = settings
        self._spider.setCache(key, settings, 300)
        return settings

    def api_list(self):
        return '/api/fs/list' if self.detect()['v3'] else '/api/public/path'

    def api_file(self):
        return '/api/fs/get' if self.detect()['v3'] else '/api/public/path'

    # ---- A4 列目录 ----
    def list(self, path=None):
        path = path if path is not None else self.root
        r = self._req('POST', self.server + self.api_list(),
                      data=json.dumps(self.get_params(path)))
        try:
            body = json.loads(r.text)
        except Exception:
            return [dict(name='error', value='响应异常（HTTP %s）'
                         % r.status_code)]
        if not isinstance(body, dict):
            return [dict(name='error', value='响应异常')]
        if body.get('code') not in (None, 200):
            return [dict(name='error',
                         value=str(body.get('message') or body.get('msg')
                                   or body.get('code')))]
        data = body.get('data')
        try:
            return data['content'] if self.detect()['v3'] else data['files']
        except Exception as e:
            return [dict(name='error', value='列目录解析失败: %s' % e)]

    @staticmethod
    def is_folder(item):
        return item.get('type') == 1  # A5：文件夹 type===1（v2/v3 同）

    def is_playable(self, item):
        # A5：可播 v3 {2,0,3} / v2 {3,0,4}（视频/其他/音频）
        t = item.get('type')
        return t in ({2, 0, 3} if self.detect()['v3'] else {3, 0, 4})

    @staticmethod
    def get_pic(item):
        return item.get('thumb') or item.get('thumbnail') or ''  # A6

    @staticmethod
    def get_time(item):
        t = item.get('updated_at') or item.get('time_str') \
            or item.get('modified') or ''
        try:
            parts = str(t).split('T')
            date = parts[0]
            clock = parts[1].split('Z')[0].split('.')[0] \
                if len(parts) > 1 else ''
            return (date + ' ' + clock).strip()
        except Exception:
            return ''

    # ---- 条目映射（A6-A9）----
    def entry_item(self, item, parent_path, show):
        name = item.get('name') or ''
        is_dir = self.is_folder(item)
        vod_time = self.get_time(item)
        vod_size = human_size(item.get('size') or 0)
        day = vod_time.split(' ')[0]
        remark = (day[5:] if len(day) > 5 else day) + '\t' + vod_size
        base = (parent_path if parent_path.endswith('/')
                else parent_path + '/') + name
        if is_dir:
            return {
                'vod_id': VDIR + b64e(base + '/'),
                'vod_name': sanitize_name(name),
                'vod_pic': self.get_pic(item),
                'vod_tag': 'folder',
                'vod_remarks': remark + ' 文件夹',
            }
        if not self.show_all and not self.is_playable(item):
            return None
        vid = VITEM + b64e(base)
        if show == 'all' and not vid.endswith(ALL_MARK):
            vid += ALL_MARK
        elif show == 'single' and not vid.endswith(SINGLE_MARK):
            vid += SINGLE_MARK
        return {
            'vod_id': vid,
            'vod_name': sanitize_name(name),
            'vod_pic': self.get_pic(item),
            'vod_tag': 'file',
            'vod_remarks': remark,
        }

    def category(self, tid, pg, extend, filter_on):
        pure = strip_marks(str(tid))
        if pure.startswith(VDIR):
            path = b64d(pure[len(VDIR):])
        elif pure.startswith(VITEM):
            path = b64d(pure[len(VITEM):])
        else:
            path = self.root
        id_path = path if path.endswith('/') else path + '/'
        items = self.list(path)
        if items and isinstance(items[0], dict) and \
                items[0].get('name') == 'error':
            # A11 no_data 哨兵（防无限请求；错误信息随条目诊断）
            return {'page': 1, 'pagecount': 1, 'limit': 1, 'total': 1,
                    'list': [no_data_entry(items[0].get('value'))]}
        fl = parse_filters(extend, filter_on)
        show = fl.get('show')
        all_list = []
        vod_files = []
        sub_names = []
        for item in items:
            if not isinstance(item, dict):
                continue
            name = item.get('name') or ''
            if not self.is_folder(item) and SUB_RE.search(name):
                sub_names.append(name)
            entry = self.entry_item(item, id_path, show)
            if entry is None:
                continue
            all_list.append(entry)
            if entry['vod_tag'] == 'file':
                vod_files.append(entry)
        # A9 字幕匹配挂载（@@@b64 尾缀 + 🏷️）
        for i, sub in match_subtitles(vod_files, sub_names).items():
            vod_files[i]['vod_id'] += SUB_MARK + b64e(id_path + sub)
            vod_files[i]['vod_remarks'] += '🏷️'
        all_list = apply_order(all_list, fl)
        return paginate(all_list, pg)

    # ---- A10 detail 三形态 ----
    def detail(self, ids):
        raw = str(ids[0])
        is_search = SEARCH_MARK in raw
        is_all = ALL_MARK in raw
        single_only = raw.endswith(SINGLE_MARK)
        pure = strip_marks(raw)
        try:
            if pure.startswith(VDIR):
                path = b64d(pure[len(VDIR):])
                return self._detail_dir(raw, path, is_search)
            if pure.startswith(VITEM):
                path = b64d(pure[len(VITEM):])
                if is_all:
                    parent = path.rsplit('/', 1)[0] + '/'
                    return self._detail_dir(raw, parent, is_search)
                return self._detail_file(raw, path, is_search, single_only)
            raise RuntimeError('无法识别的条目: %s' % raw[:60])
        except RuntimeError:
            raise
        except Exception as e:
            return {'list': [dict(no_data_entry(e),
                                  vod_director=pure, vod_content=raw)]}

    def _dir_name(self, path):
        segs = [s for s in str(path).split('/') if s]
        return segs[-1] if segs else (self.detect().get('title') or '根目录')

    def _flat_episodes(self, path, cur_pure=None):
        """目录 → 全部可播文件平铺选集（getAll 连播语义；A10/A18）"""
        items = self.list(path)
        if items and isinstance(items[0], dict) and \
                items[0].get('name') == 'error':
            raise RuntimeError(items[0].get('value') or '列目录失败')
        id_path = path if path.endswith('/') else path + '/'
        subs = []
        files = []
        for item in items:
            if not isinstance(item, dict):
                continue
            name = item.get('name') or ''
            if self.is_folder(item):
                continue
            if SUB_RE.search(name):
                subs.append(name)
                continue
            if not self.is_playable(item):
                continue
            files.append((name, id_path + name))
        eps = [(sanitize_ep_name(n), VITEM + b64e(p)) for n, p in files]
        for i, sub in match_subtitles(
                [{'vod_name': n} for n, _ in eps], subs).items():
            eps[i] = (eps[i][0], eps[i][1] + SUB_MARK + b64e(id_path + sub))
        if cur_pure:
            cur_base = cur_pure.split(SUB_MARK)[0]
            for i, (n, v) in enumerate(eps):
                if v.split(SUB_MARK)[0] == cur_base:
                    eps.insert(0, eps.pop(i))
                    break
        return eps

    def _detail_dir(self, raw, path, is_search):
        eps = self._flat_episodes(path)
        name = self._dir_name(path) + ('[搜]' if is_search else '')
        vod = {
            'vod_id': raw,
            'vod_name': sanitize_name(name),
            'vod_pic': '',
            'type_name': '文件夹',
            'vod_tag': 'folder',
            'vod_remarks': self.detect().get('title') or '',
            'vod_content': path,
            'vod_play_from': self.detect().get('title') or 'Alist',
            'vod_play_url': '#'.join('%s$%s' % (n, v) for n, v in eps),
        }
        return {'list': [vod]}

    def _detail_file(self, raw, path, is_search, single_only):
        name = path.rstrip('/').rsplit('/', 1)[-1]
        single = '%s$%s' % (sanitize_ep_name(name), raw)
        vod = {
            'vod_id': raw,
            'vod_name': sanitize_name(name) + ('[搜]' if is_search else ''),
            'vod_pic': '',
            'type_name': '文件',
            'vod_remarks': self.detect().get('title') or '',
            'vod_content': path,
        }
        try:
            eps = self._flat_episodes(path.rsplit('/', 1)[0] + '/',
                                      cur_pure=strip_marks(raw))
        except Exception:
            eps = []
        urls_all = '#'.join('%s$%s' % (n, v) for n, v in eps)
        if urls_all and not single_only:
            vod['vod_play_from'] = '本目录$$$仅此文件'
            vod['vod_play_url'] = '%s$$$%s' % (urls_all, single)
        elif urls_all and single_only:
            vod['vod_play_from'] = '仅此文件$$$本目录'
            vod['vod_play_url'] = '%s$$$%s' % (single, urls_all)
        else:
            vod['vod_play_from'] = self.detect().get('title') or 'Alist'
            vod['vod_play_url'] = single
        return {'list': [vod]}

    # ---- A12-A14 播放 ----
    def get_raw(self, path):
        """A12 直链：fs/get raw_url（v2 data.url）+ /d 兜底 + 异常回落；
        5min 缓存（raw_url 时效由兜底兜住）"""
        key = 'alist_raw:%s' % path
        cached = self._spider.getCache(key)
        if cached is not None:
            return cached
        fallback = _d_url(self.server, path)
        raw_url = ''
        try:
            r = self._req('POST', self.server + self.api_file(),
                          data=json.dumps(self.get_params(path)))
            body = json.loads(r.text)
            data = body.get('data')
            if not self.detect()['v3'] and isinstance(data, dict):
                files = data.get('files') or []
                if files and isinstance(files[0], dict):
                    data = dict(files[0])
                    data['raw_url'] = data.get('url')  # v2 的 url 与 v3 不同
            if isinstance(data, dict) and data.get('raw_url'):
                raw_url = str(data['raw_url'])
        except Exception:
            raw_url = ''  # A12 异常回落兜底 URL
        if not raw_url:
            raw_url = fallback
        self._spider.setCache(key, raw_url, 300)
        return raw_url

    def play_headers(self):
        headers = {'User-Agent': UA, 'Referer': self.server}
        headers.update(self.headers)
        return headers

    def play(self, vid):
        parts = strip_marks(str(vid)).split(SUB_MARK)
        main = b64d(parts[0][len(VITEM):]) if parts[0].startswith(VITEM) \
            else parts[0]
        result = {'parse': 0, 'playUrl': '', 'url': self.get_raw(main),
                  'header': self.play_headers()}
        if len(parts) >= 2:
            sub_path = b64d(parts[1])
            # A14 字幕走 /d 直拼（不走 fs/get——时效签名对字幕无谓）
            sub_url = _d_url(self.server, sub_path)
            ext = sub_path.rsplit('.', 1)[-1] if '.' in sub_path else 'srt'
            result['subs'] = [{'name': sub_path.rsplit('/', 1)[-1],
                               'url': sub_url, 'lang': 'zh', 'format': ext}]
            result['subt'] = sub_url  # TVBox 兼容字段（壳子不消费不报错）
        return result

    def play_content(self, flag, vid):
        return self.play(vid)

    # ---- A16/A17 搜索 ----
    def search(self, wd, pg=1):
        if self.detect()['v3']:
            try:
                r = self._req('POST', self.server + '/api/fs/search',
                              data=json.dumps({
                                  'parent': self.root,
                                  'keywords': str(wd or ''),
                                  'page': max(1, int(pg or 1)),
                                  'per_page': 200,
                              }))
                body = json.loads(r.text)
                content = (body.get('data') or {}).get('content')
                if body.get('code') == 200 and content:
                    out = []
                    for it in content:
                        if not isinstance(it, dict):
                            continue
                        fpath = str(it.get('path') or '')
                        if not fpath:
                            continue
                        is_dir = bool(it.get('is_dir'))
                        if is_dir and not fpath.endswith('/'):
                            fpath += '/'
                        out.append({
                            'vod_id': (VDIR if is_dir else VITEM)
                                      + b64e(fpath) + SEARCH_MARK,
                            'vod_name': sanitize_name(it.get('name') or ''),
                            'vod_tag': 'folder' if is_dir else 'file',
                            'vod_remarks': human_size(it.get('size') or 0),
                        })
                    if out:
                        return {'list': out[:200]}
            except Exception:
                pass  # fs/search 失败/空（未建索引）→ 小雅回退
        return self._xiaoya_search(wd)

    def _xiaoya_search(self, wd):
        """A17 小雅 /search?box= HTML 刮削兼容回退（部分魔改站仅此通道）"""
        try:
            kw = '+'.join(x for x in str(wd).split(' ') if x.strip())
            r = self._req('GET',
                          '%s/search?box=%s&url=' % (self.server, kw))
            html = r.text or ''
            out = []
            exclude = re.compile(r'\.(pdf|epub|mobi|txt|doc|lrc)$', re.I)
            for href, text in re.findall(
                    r'<a[^>]+href="([^"]+)"[^>]*>(.*?)</a>', html,
                    re.I | re.S)[:200]:
                try:
                    href = urllib.parse.unquote(href)
                except Exception:
                    pass
                if not href or exclude.search(href):
                    continue
                plain = re.sub(r'<[^>]+>', '', text or '').strip()
                vid = ((VITEM if MEDIA_RE.search(href) else VDIR)
                       + b64e(href if href.startswith('/') else '/' + href)
                       + SEARCH_MARK)
                out.append({
                    'vod_id': vid,
                    'vod_name': sanitize_name(
                        plain or href.rsplit('/', 1)[-1]),
                    'vod_tag': 'file' if MEDIA_RE.search(href) else 'folder',
                    'vod_remarks': '小雅',
                })
            return {'list': out[:200]}
        except Exception as e:
            return {'list': [no_data_entry(e)]}

    # ---- home ----
    def root_tid(self):
        root = self.root if self.root.endswith('/') else self.root + '/'
        return VDIR + b64e(root)

    def home(self, fl):
        tid = self.root_tid()
        return {'class': [{'type_id': tid, 'type_name': '根目录'}],
                'filters': {tid: make_filters()} if fl else {}}


# ==================== NdEmbyClient（§一，P1） ====================

class NdEmbyClient(object):
    """Emby 客户端（emby.py ∪ Emby[优].js 功能并集；E1-E19）。"""

    def __init__(self, cfg, spider):
        self._spider = spider
        self.server = str(cfg.get('url') or '').strip().rstrip('/')
        self.user = str(cfg.get('user') or '')
        self.pwd = str(cfg.get('pass') or '')
        self.token_cfg = str(cfg.get('token') or '')
        self.timeout = int(_to_num(cfg.get('timeout') or 30)) or 30
        self.headers_cfg = dict(cfg.get('headers') or {})
        # E3 稳定 deviceId：账号派生 uuid5（避免每次登录 uuid4 污染设备列表）
        seed = 'dsplayer.netdisk|%s|%s' % (self.server, self.user)
        self.device_id = str(uuid.uuid5(uuid.NAMESPACE_URL, seed))
        self._infos = None

    def ua(self):
        return EMBY_UA

    def _req(self, method, url, params=None, data=None):
        hdrs = {'User-Agent': self.ua(),
                'Content-Type': 'application/json; charset=UTF-8'}
        hdrs.update(self.headers_cfg)
        if params:
            url = url + ('&' if '?' in url else '?') \
                + urllib.parse.urlencode(params)
        return _http_request(method, url, data=data, headers=hdrs,
                             timeout=self.timeout)

    # ---- E1/E2 认证（登录缓存长效；token 直填免密）----
    def auth(self):
        if self._infos is not None:
            return self._infos
        key = 'emby_auth:%s:%s:%s' % (self.server, self.user, self.pwd)
        cached = self._spider.getCache(key)
        if cached is not None:
            self._infos = cached
            return cached
        if self.token_cfg:
            # E2 token 直填（JS 版形态）：username = userId，会话信息合成
            infos = {
                'User': {'Id': self.user},
                'AccessToken': self.token_cfg,
                'SessionInfo': {
                    'Client': 'DsPlayer', 'DeviceName': 'DsPlayer',
                    'DeviceId': self.device_id,
                    'ApplicationVersion': '1.0.2',
                },
            }
        else:
            r = self._req('POST',
                          self.server + '/emby/Users/AuthenticateByName',
                          params={
                              'Username': self.user,
                              'Password': self.pwd,
                              'Pw': self.pwd,
                              'X-Emby-Client': 'Yamby',
                              'X-Emby-Device-Name': 'Yamby',
                              'X-Emby-Device-Id': self.device_id,
                              'X-Emby-Client-Version': '1.0.2',
                          }, data=json.dumps({}))
            if r.status_code == 401:
                raise RuntimeError('Emby 认证失败（HTTP 401，检查用户名/密码）')
            if r.status_code >= 400:
                raise RuntimeError('Emby 登录失败（HTTP %s）' % r.status_code)
            try:
                infos = json.loads(r.text)
            except Exception as e:
                raise RuntimeError('Emby 登录响应异常: %s' % e)
        self._infos = infos
        self._spider.setCache(key, infos, 86400)  # token 长效缓存
        return infos

    def uid(self):
        return self.auth()['User']['Id']

    def token(self):
        return self.auth()['AccessToken']

    def session(self, k):
        return (self.auth().get('SessionInfo') or {}).get(k) or ''

    def api_headers(self):
        """E4 X-Emby-* 全套（SessionInfo 值）+ UA Yamby"""
        return {
            'X-Emby-Client': self.session('Client') or 'Yamby',
            'X-Emby-Device-Name': self.session('DeviceName') or 'Yamby',
            'X-Emby-Device-Id': self.session('DeviceId') or self.device_id,
            'X-Emby-Client-Version':
                self.session('ApplicationVersion') or '1.0.2',
            'X-Emby-Token': self.token(),
        }

    # ---- E10 海报 ----
    @staticmethod
    def poster(server, item_id, item):
        tags = item.get('ImageTags') or {}
        if 'Primary' not in tags:
            return ''
        return ('%s/emby/Items/%s/Images/Primary?maxWidth=400&tag=%s'
                '&quality=90') % (server, item_id, tags['Primary'])

    @staticmethod
    def is_folder_type(item):
        # E9：Folder/BoxSet/CollectionFolder → folder tag
        return str(item.get('Type')) in (
            'Folder', 'BoxSet', 'CollectionFolder', 'Series')

    def _vod_of(self, item):
        is_folder = self.is_folder_type(item)
        vod = {
            'vod_id': EMBY_ID + str(item.get('Id')),
            'vod_name': _san_str(item.get('Name')),
            'vod_pic': self.poster(self.server, item.get('Id'), item),
            'vod_remarks': _san_str(item.get('ProductionYear') or ''),
        }
        if is_folder:
            vod['vod_tag'] = 'folder'
        return vod

    # ---- E5 Views 分类（过滤播放列表/相机）----
    def home(self, fl):
        r = self._req('GET', '%s/emby/Users/%s/Views'
                      % (self.server, self.uid()), params=self.api_headers())
        if r.status_code >= 400:
            raise RuntimeError('媒体库读取失败（HTTP %s）' % r.status_code)
        items = (json.loads(r.text) or {}).get('Items') or []
        classes = []
        for it in items:
            name = _san_str(it.get('Name'))
            if '播放列表' in name or '相机' in name:
                continue
            classes.append({'type_id': EMBY_ID + str(it.get('Id')),
                            'type_name': name})
        return {'class': classes, 'filters': {}}

    # ---- E6 homeVod 最近入库 40 ----
    def home_vod(self):
        r = self._req('GET', '%s/emby/Users/%s/Items'
                      % (self.server, self.uid()),
                      params=dict(self.api_headers(), **{
                          'SortBy': 'DateCreated',
                          'SortOrder': 'Descending',
                          'IncludeItemTypes': 'Movie,Series,Folder',
                          'Recursive': 'true',
                          'Limit': '40',
                          'Fields': 'BasicSyncInfo,CanDelete,Container,'
                                    'PrimaryImageAspectRatio,ProductionYear,'
                                    'CommunityRating,CriticRating,Path,'
                                    'Overview,IsFolder',
                          'EnableImageTypes': 'Primary,Backdrop,Thumb,Banner',
                          'ImageTypeLimit': '1',
                      }))
        items = (json.loads(r.text) or {}).get('Items') or []
        return {'list': [self._vod_of(it) for it in items]}

    # ---- E7/E8 分类列表（DateLastContentAdded desc + Folder 下钻）----
    def category(self, tid, pg, extend, filter_on):
        parent = strip_marks(str(tid))
        if parent.startswith(EMBY_ID):
            parent = parent[len(EMBY_ID):]
        page = max(1, int(pg or 1))
        r = self._req('GET', '%s/emby/Users/%s/Items'
                      % (self.server, self.uid()),
                      params=dict(self.api_headers(), **{
                          'SortBy': 'DateLastContentAdded,SortName',
                          'IncludeItemTypes': 'Movie,Series,Folder',  # E8
                          'SortOrder': 'Descending',
                          'ParentId': parent,
                          'Recursive': 'true',
                          'Limit': '30',
                          'ImageTypeLimit': '1',
                          'StartIndex': str((page - 1) * 30),
                          'EnableImageTypes': 'Primary,Backdrop,Thumb,Banner',
                          'Fields': 'BasicSyncInfo,CanDelete,Container,'
                                    'PrimaryImageAspectRatio,ProductionYear,'
                                    'CommunityRating,Status,CriticRating,'
                                    'EndDate,Path',
                          'EnableUserData': 'true',
                      }))
        if r.status_code >= 400:
            raise RuntimeError('分类读取失败（HTTP %s）' % r.status_code)
        body = json.loads(r.text) or {}
        items = body.get('Items') or []
        videos = [self._vod_of(it) for it in items]
        # E7 服务端分页 30 + TotalRecordCount pagecount（py 版语义）
        total = int(_to_num(body.get('TotalRecordCount') or 0))
        pagecount = page + 1 if page * 30 < total else page
        return {'page': page, 'pagecount': pagecount, 'limit': len(videos),
                'total': total, 'list': videos}

    # ---- E11-E15 详情（单条/Series 多季多线路/Folder 兜底）----
    def detail(self, ids):
        raw = strip_marks(str(ids[0]))
        item_id = raw[len(EMBY_ID):] if raw.startswith(EMBY_ID) else raw
        r = self._req('GET', '%s/emby/Users/%s/Items/%s'
                      % (self.server, self.uid(), item_id),
                      params=dict(self.api_headers(), **{
                          'Fields': 'BasicSyncInfo,CanDelete,Container,'
                                    'PrimaryImageAspectRatio,ProductionYear,'
                                    'Status,EndDate,CommunityRating,'
                                    'CriticRating,Path,Overview,People,'
                                    'Studios,RunTimeTicks,MediaStreams,'
                                    'Genres',
                      }))
        if r.status_code >= 400:
            raise RuntimeError('详情读取失败（HTTP %s）' % r.status_code)
        info = json.loads(r.text) or {}
        vod = self._rich_vod(info, item_id, raw)
        if not info.get('IsFolder'):
            # E11 单条详情 + 单选集（集名防炸清洗 E13）
            name = sanitize_ep_name(info.get('Name') or '播放')
            vod['vod_play_from'] = 'EMBY'
            vod['vod_play_url'] = '%s$%s' % (name, raw)
        elif str(info.get('Type')) == 'Series':
            from_lines, url_lines = self._series_lines(item_id)  # E12
            vod['vod_play_from'] = '$$$'.join(from_lines)
            vod['vod_play_url'] = '$$$'.join(url_lines)
        else:
            # E14 非 Series Folder 兜底：Seasons 失败 → ParentId 列子项
            try:
                from_lines, url_lines = self._series_lines(item_id)
            except Exception:
                from_lines = ['EMBY']
                url_lines = [self._folder_line(item_id)]
            vod['vod_play_from'] = '$$$'.join(from_lines)
            vod['vod_play_url'] = '$$$'.join(url_lines)
        return {'list': [vod]}

    def _folder_line(self, item_id):
        r = self._req('GET', '%s/emby/Users/%s/Items'
                      % (self.server, self.uid()),
                      params=dict(self.api_headers(), **{
                          'ParentId': item_id,
                          'Fields': 'BasicSyncInfo,CanDelete,Container,'
                                    'PrimaryImageAspectRatio,ProductionYear,'
                                    'CommunityRating,CriticRating',
                          'ImageTypeLimit': '1',
                          'StartIndex': '0',
                          'EnableUserData': 'true',
                      }))
        items = (json.loads(r.text) or {}).get('Items') or []
        return '#'.join(
            '%s$%s' % (sanitize_ep_name(v.get('Name') or ''),
                       EMBY_ID + str(v.get('Id'))) for v in items)

    def _series_lines(self, series_id):
        """E12 多季多线路：每季一条线路，集名『第N集 名$Id』（JS 版）"""
        r = self._req('GET', '%s/emby/Shows/%s/Seasons'
                      % (self.server, series_id),
                      params=dict(self.api_headers(), **{
                          'UserId': self.uid(),
                          'EnableImages': 'true',
                          'Fields': 'BasicSyncInfo,CanDelete,Container,'
                                    'PrimaryImageAspectRatio,ProductionYear,'
                                    'CommunityRating,Path,Overview',
                          'EnableUserData': 'true',
                          'EnableTotalRecordCount': 'false',
                      }))
        if r.status_code >= 400:
            raise RuntimeError('Seasons 读取失败（HTTP %s）' % r.status_code)
        seasons = (json.loads(r.text) or {}).get('Items') or []
        from_lines, url_lines = [], []
        for season in seasons:
            er = self._req('GET', '%s/emby/Shows/%s/Episodes'
                           % (self.server, series_id),
                           params=dict(self.api_headers(), **{
                               'SeasonId': season.get('Id'),
                               'ImageTypeLimit': '1',
                               'UserId': self.uid(),
                               'Fields': 'Overview,PrimaryImageAspectRatio',
                               'Limit': '1000',
                           }))
            episodes = (json.loads(er.text) or {}).get('Items') or []
            eps = []
            for ep in episodes:
                num = ep.get('IndexNumber')
                head = ('第%s集' % num) if num else '未知集数'
                full = head + (' ' + _san_str(ep.get('Name'))
                               if ep.get('Name') else head)
                eps.append('%s$%s' % (sanitize_ep_name(full),
                                      EMBY_ID + str(ep.get('Id'))))
            if eps:
                from_lines.append(_san_str(season.get('Name')) or '第 %s 季'
                                  % (season.get('IndexNumber') or '?'))
                url_lines.append('#'.join(eps))
        if not from_lines:
            raise RuntimeError('剧集无季/集数据')
        return from_lines, url_lines

    def _rich_vod(self, info, item_id, raw):
        """E15 富字段（JS 版全量 + py 的 Overview 清洗）"""
        people = info.get('People') or []
        directors = [p.get('Name') for p in people
                     if p.get('Type') == 'Director'
                     or (p.get('Role') and 'Director' in p['Role'])]
        actors = [p.get('Name') for p in people
                  if p.get('Type') == 'Actor'
                  or (p.get('Role') and 'Actor' in p['Role'])]
        area = ' / '.join([s.get('Name') for s in (info.get('Studios') or [])
                           if s.get('Name')])
        langs = []
        for s in (info.get('MediaStreams') or []):
            if s.get('Type') == 'Audio' and s.get('Language') \
                    and s['Language'] not in langs:
                langs.append(s['Language'])
        duration = ''
        ticks = info.get('RunTimeTicks')
        if ticks:
            mins = int(ticks / 600000000)
            hours = mins // 60
            duration = ('%d小时%d分钟' % (hours, mins % 60)) if hours \
                else '%d分钟' % mins
        rating = info.get('CommunityRating')
        overview = _san_str(info.get('Overview')).replace(
            '\xa0', ' ').replace('\n\n', '\n').strip()
        return {
            'vod_id': raw,
            'vod_name': _san_str(info.get('Name')),
            'vod_pic': self.poster(self.server, item_id, info),
            'type_name': ' '.join(info.get('Genres') or []),
            'vod_year': _san_str(info.get('ProductionYear') or ''),
            'vod_remarks': ('评分：%s' % rating) if rating else '',
            'vod_content': overview,
            'vod_director': ' / '.join([d for d in directors if d]),
            'vod_actor': ' / '.join([a for a in actors if a]),
            'vod_area': area,
            'vod_lang': ' / '.join(langs),
            'vod_time': duration,
        }

    # ---- E16 搜索（分页 50）----
    def search(self, wd, pg=1):
        page = max(1, int(pg or 1))
        r = self._req('GET', '%s/emby/Users/%s/Items'
                      % (self.server, self.uid()),
                      params=dict(self.api_headers(), **{
                          'SortBy': 'SortName',
                          'SortOrder': 'Ascending',
                          'Fields': 'BasicSyncInfo,CanDelete,Container,'
                                    'PrimaryImageAspectRatio,ProductionYear,'
                                    'Status,EndDate',
                          'StartIndex': str((page - 1) * 50),
                          'EnableImageTypes': 'Primary,Backdrop,Thumb',
                          'ImageTypeLimit': '1',
                          'Recursive': 'true',
                          'SearchTerm': _san_str(wd),
                          'IncludeItemTypes': 'Movie,Series,BoxSet',
                          'GroupProgramsBySeries': 'true',
                          'Limit': '50',
                          'EnableTotalRecordCount': 'true',
                      }))
        if r.status_code >= 400:
            raise RuntimeError('搜索失败（HTTP %s）' % r.status_code)
        items = (json.loads(r.text) or {}).get('Items') or []
        return {'list': [self._vod_of(it) for it in items]}

    # ---- E17-E19 播放 ----
    def play_content(self, flag, vid):
        item_id = strip_marks(str(vid))
        if item_id.startswith(EMBY_ID):
            item_id = item_id[len(EMBY_ID):]
        device_profile = json.dumps({
            'DeviceProfile': {
                'MaxStaticBitrate': 140000000,   # JS 版 140M 直连上限（E17 并集）
                'MaxStreamingBitrate': 140000000,
                'DirectPlayProfiles': [{
                    'Container': 'mov,mp4,mkv,hls,webm',
                    'Type': 'Video',
                    'VideoCodec': 'h264,hevc,dvhe,dvh1,hev1,mpeg4,vp9',
                    'AudioCodec': 'aac,mp3,wav,ac3,eac3,flac,truehd,dts,'
                                  'dca,opus,pcm,pcm_s24le',
                }],
                'TranscodingProfiles': [{
                    'Container': 'ts',
                    'AudioCodec': 'aac,mp3,wav,ac3,eac3,flac,opus',
                    'VideoCodec': 'hevc,h264,mpeg4',
                    'BreakOnNonKeyFrames': True,
                    'Type': 'Video',
                    'MaxAudioChannels': '6',
                    'Protocol': 'hls',
                    'Context': 'Streaming',
                    'MinSegments': 2,
                }],
                # 字幕 Profile 全量（py 版：Embed + External）
                'SubtitleProfiles': [
                    {'Method': 'Embed', 'Format': 'ass'},
                    {'Method': 'Embed', 'Format': 'ssa'},
                    {'Method': 'Embed', 'Format': 'subrip'},
                    {'Method': 'Embed', 'Format': 'sub'},
                    {'Method': 'Embed', 'Format': 'pgssub'},
                    {'Method': 'External', 'Format': 'subrip'},
                    {'Method': 'External', 'Format': 'sub'},
                    {'Method': 'External', 'Format': 'ass'},
                    {'Method': 'External', 'Format': 'ssa'},
                    {'Method': 'External', 'Format': 'vtt'},
                ],
                'CodecProfiles': [
                    {'Codec': 'h264', 'Type': 'Video', 'ApplyConditions': [
                        {'Property': 'IsAnamorphic', 'Value': 'true',
                         'Condition': 'NotEquals', 'IsRequired': False},
                        {'IsRequired': False,
                         'Value': 'high|main|baseline|constrained baseline',
                         'Condition': 'EqualsAny',
                         'Property': 'VideoProfile'},
                        {'IsRequired': False, 'Value': '80',
                         'Condition': 'LessThanEqual',
                         'Property': 'VideoLevel'},
                        {'IsRequired': False, 'Value': 'true',
                         'Condition': 'NotEquals',
                         'Property': 'IsInterlaced'},
                    ]},
                    {'Codec': 'hevc', 'Type': 'Video', 'ApplyConditions': [
                        {'Property': 'IsAnamorphic', 'Value': 'true',
                         'Condition': 'NotEquals', 'IsRequired': False},
                        {'IsRequired': False, 'Value': 'high|main|main 10',
                         'Condition': 'EqualsAny',
                         'Property': 'VideoProfile'},
                        {'Property': 'VideoLevel', 'Value': '175',
                         'Condition': 'LessThanEqual', 'IsRequired': False},
                        {'IsRequired': False, 'Value': 'true',
                         'Condition': 'NotEquals',
                         'Property': 'IsInterlaced'},
                    ]},
                ],
                'ResponseProfiles': [
                    {'MimeType': 'video/mp4', 'Type': 'Video',
                     'Container': 'm4v'}],
                'ContainerProfiles': [],
                'MusicStreamingTranscodingBitrate': 40000000,
            }
        })
        r = self._req('POST',
                      '%s/emby/Items/%s/PlaybackInfo' % (self.server, item_id),
                      params=dict(self.api_headers(), **{
                          'UserId': self.uid(),
                          'IsPlayback': 'false',
                          'AutoOpenLiveStream': 'false',
                          'StartTimeTicks': '0',
                          'MaxStreamingBitrate': '2147483647',
                      }), data=device_profile)
        if r.status_code >= 400:
            raise RuntimeError('PlaybackInfo 失败（HTTP %s）' % r.status_code)
        body = json.loads(r.text) or {}
        sources = body.get('MediaSources') or []
        if not sources:
            # E19 无 MediaSources 兜底（JS 版：parse:1 + PlaybackInfo URL）
            return {
                'parse': 1,
                'url': '%s/emby/Items/%s/PlaybackInfo'
                       % (self.server, item_id),
                'header': self.api_headers(),
                'msg': '没有可用的媒体源',
            }
        ms = sources[0]
        # E18 直链双轨：DirectStreamUrl（含 HLS 转码流）优先，否则静态式
        if ms.get('DirectStreamUrl'):
            url = ms['DirectStreamUrl']
            if url.startswith('/'):
                url = self.server + url
        else:
            url = ('%s/emby/videos/%s/stream?Static=true&MediaSourceId=%s'
                   '&DeviceId=%s&api_key=%s&PlaySessionId=%s') % (
                self.server, item_id, ms.get('Id') or '',
                self.device_id, self.token(),
                body.get('PlaySessionId') or '')
        # api_key 在 query（零头依赖），UA 随 header 通道
        return {'parse': 0, 'url': url,
                'header': {'User-Agent': self.ua()}}


# ==================== Spider 主类（§6.1 骨架） ====================

def _make_client(cfg, spider):
    nd = str(cfg.get('ndType') or 'webdav').lower()
    if nd == 'alist':
        return NdAlistClient(cfg, spider)
    if nd == 'emby':
        return NdEmbyClient(cfg, spider)
    if nd == 'webdav':
        return NdWebdavClient(cfg, spider)
    raise RuntimeError('未知网盘类型 ndType=%s' % nd)


class Spider(BaseSpider):

    def __init__(self, query_params=None, t4_api=None):
        super().__init__(query_params=query_params, t4_api=t4_api)
        self.cli = None

    def getName(self):
        return '网盘管理'

    def init(self, extend=''):
        # 引擎懒初始化约定：首次任意方法调用（home('1') 等）触发实例创建时，
        # init 收到的形参是该方法首参（如 filter='1'）而非账号配置——真正的
        # ext 由 manager._spider_init 经 setExtendInfo 注入 self.extend
        # （emby.py/资源管理.py 同款约定）。配置一律读 self.extend，形参仅
        # 兼容 dict 直传（服务端 ac=extend 形态）。
        cfg = {}
        for cand in (getattr(self, 'extend', ''), extend):
            if isinstance(cand, dict):
                cfg = cand
                break
            if isinstance(cand, str) and cand.strip():
                try:
                    parsed = json.loads(cand)
                except Exception:
                    continue
                if isinstance(parsed, dict):
                    cfg = parsed
                    break
        if not cfg.get('url'):
            raise RuntimeError('网盘账号配置缺失 url（站点 ext 异常）')
        self.cli = _make_client(cfg, self)

    # ---- 六方法薄壳（§6.1）----
    def homeContent(self, filter):
        if self.cli is None:
            return {'class': [], 'filters': {}}
        return self.cli.home(bool(filter))

    def homeVideoContent(self):
        if isinstance(self.cli, NdEmbyClient):
            try:
                return self.cli.home_vod()
            except Exception:
                return {}
        # WebDAV/Alist：文件管理器形态（2026-11-20 用户拍板整改）——
        # 推荐位恒空，内容入口 = 「根目录」分类（folder 下钻），壳子侧
        # 网盘 tab 强制浏览器形态不再有推荐流（原 A19 startPage 首批
        # 替代方案随独立 tab 整改废除；原腾讯热榜本就不做）
        return {'list': []}

    def categoryContent(self, tid, pg, filter, extend):
        if self.cli is None:
            raise RuntimeError('源未初始化（ext 异常）')
        return self.cli.category(tid, pg, extend, bool(filter))

    def detailContent(self, ids):
        if self.cli is None:
            raise RuntimeError('源未初始化（ext 异常）')
        return self.cli.detail(ids if isinstance(ids, list) else [ids])

    def searchContent(self, key, quick, pg=1):
        if self.cli is None:
            return {'list': []}
        if isinstance(self.cli, NdEmbyClient):
            return self.cli.search(key, pg)
        if isinstance(self.cli, NdAlistClient):
            return self.cli.search(key, pg)
        return {'list': []}  # W15：WebDAV 无搜索（searchable=0）

    def playerContent(self, flag, id, vipFlags=None):
        if self.cli is None:
            raise RuntimeError('源未初始化（ext 异常）')
        return self.cli.play_content(flag, id)

    def localProxy(self, params):
        # v2 设计：WebDAV 播放走壳子 /mediaProxy，不走 py localProxy
        #（整 body 不可流式，§2.3/§7.1）
        return [404, 'text/plain', 'netdisk: use mediaProxy', {}, 1]


# ==================== 离线自检（_selftest，零依赖零网络） ====================

def _selftest():
    """python -I nd_spider.py 直跑：注入 http stub，断言协议纯逻辑。

    覆盖：b64 vod_id 编解码 / human_size / natural sort / 名称清洗 /
    字幕匹配（chs 加权）/ WebDAV multiStatus 解析+mediaProxy 包装 /
    Alist v2v3 探测+列目录+直链+字幕+哨兵 / Emby 认证缓存+多季多线路
    装配+播放双轨兜底。全部零网络。"""

    class FakeResponse(object):
        def __init__(self, status=200, text=''):
            self.status_code = status
            self.text = text

    class FakeRequests(object):
        """按 URL 正则路由 canned 响应的 http stub；entry['match'] 可选，
        供同端点按请求体分流（v2 list/file 同走 /api/public/path）"""
        routes = []

        @classmethod
        def request(cls, method, url, **kw):
            for pat, entry in cls.routes:
                if not re.search(pat, url):
                    continue
                match = entry.get('match')
                if match is not None and not match(method, url, kw):
                    continue
                entry['calls'].append((method, url))
                return FakeResponse(**entry['resp'])
            raise AssertionError('stub 未路由: %s %s' % (method, url))

    sys.modules['requests'] = FakeRequests

    # ---------- 公共工具 ----------
    assert human_size(0) == ''
    assert human_size(5 * 1024 * 1024) == '5MB', human_size(5 * 1024 * 1024)
    assert human_size(1536) == '1.50KB', human_size(1536)
    assert human_size(3 * 1024 * 1024 * 1024) == '3GB'
    assert human_size(1048576) == '1024KB'  # 原版严格大于语义（1048576 不入 MB 档）

    ordered = [x['vod_name'] for x in _sort_by_name(
        [{'vod_name': n} for n in
         ['第1集', '第10集', '第2集', 'B.mp4', 'a.mp4', 'A.mp4']])]
    assert ordered.index('第2集') < ordered.index('第10集'), ordered
    assert ordered.index('A.mp4') < ordered.index('B.mp4') \
        < ordered.index('a.mp4'), ordered  # caseSensitive 语义

    assert sanitize_name('a$b#c') == 'abc'
    assert sanitize_ep_name('a#b$c') == 'a-b|c'
    assert b64d(b64e('/影视/$$.mkv#')) == '/影视/$$.mkv#'
    assert strip_marks('vitem://xx#all##search#') == 'vitem://xx'

    files = [{'vod_name': 'Movie.2024.mkv'}]
    subs = ['Movie.2024.eng.srt', 'Movie.2024.chs.ass']
    assert match_subtitles(files, subs)[0].endswith('chs.ass')  # chs 加权
    files2 = [{'vod_name': 'Movie.A.mkv'}, {'vod_name': 'Movie.B.mkv'}]
    mounted = match_subtitles(files2, ['Movie.A.srt', 'Movie.B.srt'])
    assert mounted[0] == 'Movie.A.srt' and mounted[1] == 'Movie.B.srt'

    # ---------- WebDAV（W1-W12）----------
    propfind_xml = '''<?xml version="1.0" encoding="utf-8"?>
    <D:multistatus xmlns:D="DAV:">
      <D:response><D:href>/dav/</D:href>
        <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype>
        </D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat>
      </D:response>
      <D:response><D:href>/dav/%E7%94%B5%E5%BD%B1/</D:href>
        <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype>
          <D:getlastmodified>Thu, 20 Nov 2026 10:00:00 GMT</D:getlastmodified>
        </D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat>
      </D:response>
      <D:response><D:href>/dav/%E7%94%B5%E5%BD%B1/a.mp4</D:href>
        <D:propstat><D:prop>
          <D:getcontentlength>1500000</D:getcontentlength>
          <D:getcontenttype>video/mp4</D:getcontenttype>
          <D:getetag>"abc123"</D:getetag>
        </D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat>
      </D:response>
      <D:response><D:href>/dav/%E7%94%B5%E5%BD%B1/note.txt</D:href>
        <D:propstat><D:prop><D:getcontentlength>10</D:getcontentlength>
        </D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat>
      </D:response>
    </D:multistatus>'''
    dav_entry = {'resp': {'text': propfind_xml}, 'calls': []}
    FakeRequests.routes = [(r'/dav', dav_entry)]
    spider = Spider(t4_api='http://127.0.0.1:9978/api/dsnd_x/proxy?do=py')
    spider.init({'ndType': 'webdav', 'url': 'http://nas:5005/dav',
                 'user': 'u', 'pass': 'p', 'root': '/'})
    cli = spider.cli
    assert isinstance(cli, NdWebdavClient)
    root_tid = cli.root_tid()
    assert root_tid.startswith(VDIR)
    page = spider.categoryContent(root_tid, 1, {}, False)
    names = [v['vod_name'] for v in page['list']]
    assert '电影' in names and 'a.mp4' in names, names
    # W6 showAll=false：txt 命中 excludeExts 被滤
    assert not any(v['vod_name'] == 'note.txt' for v in page['list'])
    # W3/W5：folder tag + b64 vod_id
    movie_entry = [v for v in page['list'] if v['vod_name'] == '电影'][0]
    assert movie_entry['vod_tag'] == 'folder' \
        and movie_entry['vod_id'].startswith(VDIR)
    # 二级目录
    page2 = spider.categoryContent(movie_entry['vod_id'], 1, {}, False)
    assert [v['vod_name'] for v in page2['list']] == ['a.mp4'], page2['list']
    # W4 详情 + §6.4 双线路
    fid = page2['list'][0]['vod_id']
    det = spider.detailContent([fid])
    vod = det['list'][0]
    assert vod['vod_play_from'] == '本目录$$$仅此文件'
    assert vod['vod_remarks'] == '1.43MB', vod['vod_remarks']
    assert '"abc123"' in vod['vod_director']
    assert '上次修改时间' in vod['vod_content']
    assert 'video/mp4' in vod['vod_actor']
    # W10/W11 播放：mediaProxy 包装 + rawUrl/rawHeaders 兜底 + 播放器零头
    play = spider.playerContent('', fid)
    assert play['parse'] == 0
    assert play['url'].startswith('http://127.0.0.1:9978/mediaProxy?url=')
    assert 'rawUrl' in play \
        and play['rawUrl'] == 'http://nas:5005/dav/%E7%94%B5%E5%BD%B1/a.mp4'
    assert play['rawHeaders']['Authorization'].startswith('Basic ')
    assert play['header'] == {}
    # W12 虚拟分页：150 条 → 2 页（清实例目录缓存——单例 _instance 语义下
    # 同 Spider 实例跨测试段复用，30s 目录缓存会吞掉路由替换）
    spider._cache.clear()
    big_xml = '<D:multistatus xmlns:D="DAV:">' + ''.join(
        '<D:response><D:href>/dav/f%03d.mp4</D:href><D:propstat>'
        '<D:prop><D:getcontentlength>1</D:getcontentlength></D:prop>'
        '<D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>'
        % i for i in range(150)) + '</D:multistatus>'
    FakeRequests.routes = [(r'/dav',
                            {'resp': {'text': big_xml}, 'calls': []})]
    p150 = spider.categoryContent(root_tid, 2, {}, False)
    assert p150['pagecount'] == 2 and len(p150['list']) == 50, \
        (p150['pagecount'], len(p150['list']))
    # W8 show=all 标记进 vod_id（detail 本目录线路排首）
    spider._cache.clear()
    FakeRequests.routes = [(r'/dav', dav_entry)]
    p_all = spider.categoryContent(movie_entry['vod_id'], 1, True,
                                   {'show': 'all'})
    assert p_all['list'][0]['vod_id'].endswith(ALL_MARK)
    p_single = spider.categoryContent(movie_entry['vod_id'], 1, True,
                                      {'show': 'single'})
    assert p_single['list'][0]['vod_id'].endswith(SINGLE_MARK)

    # ---------- Alist（A1-A18）----------
    settings_v3 = json.dumps(
        {'data': {'title': 'Xiaoya', 'version': '3.30'}})
    settings_v2 = json.dumps({'data': [
        {'key': 'title', 'value': 'Old'}, {'key': 'version', 'value': 'v2'}]})
    list_body = json.dumps({'code': 200, 'data': {'content': [
        {'name': 'movies', 'type': 1, 'size': 0,
         'updated_at': '2026-11-01T10:00:00Z'},
        {'name': 'a.mkv', 'type': 2, 'size': 2048,
         'updated_at': '2026-11-02T10:00:00Z', 'thumb': 'http://t/1.png'},
        {'name': 'a.chs.srt', 'type': 5, 'size': 8},
        {'name': 'doc.pdf', 'type': 4, 'size': 8},
    ]}})
    get_body = json.dumps({'code': 200, 'data': {
        'raw_url': 'http://oss.example.com/a.mkv?sig=1', 'sign': 'x'}})
    FakeRequests.routes = [
        (r'/api/fs/list', {'resp': {'text': list_body}, 'calls': []}),
        (r'/api/fs/get', {'resp': {'text': get_body}, 'calls': []}),
        (r'/api/public/settings',
         {'resp': {'text': settings_v3}, 'calls': []}),
    ]
    spider2 = Spider(t4_api='http://127.0.0.1:9978/api/dsnd_y/proxy?do=py')
    spider2.init({'ndType': 'alist', 'url': 'http://nas:5244',
                  'pass': 'rootpwd', 'root': '/'})
    cli2 = spider2.cli
    assert isinstance(cli2, NdAlistClient)
    assert cli2.detect()['v3'] is True and cli2.detect()['title'] == 'Xiaoya'
    assert cli2.passwords['/'] == 'rootpwd'  # A3 root 密码归一
    tid = cli2.root_tid()
    page_a = spider2.categoryContent(tid, 1, {}, False)
    names_a = [v['vod_name'] for v in page_a['list']]
    assert 'movies' in names_a and 'a.mkv' in names_a, names_a
    # A5 showAll=false：pdf（type 4 非 v3 可播集 {2,0,3}）与 srt（type 5）被滤
    assert not any(v['vod_name'] in ('doc.pdf', 'a.chs.srt')
                   for v in page_a['list'])
    # A6 缩略图 + A7 remarks 日期\t大小
    mkv = [v for v in page_a['list'] if v['vod_name'] == 'a.mkv'][0]
    assert mkv['vod_pic'] == 'http://t/1.png'
    assert mkv['vod_remarks'].startswith('11-02\t'), mkv['vod_remarks']
    # A9 字幕挂载：@@@b64 尾缀 + 🏷️（单视频路径）
    assert SUB_MARK in mkv['vod_id'] and mkv['vod_remarks'].endswith('🏷️')
    assert b64d(mkv['vod_id'].split(SUB_MARK)[1]).endswith('a.chs.srt')
    # A10 目录 detail 平铺
    det_dir = spider2.detailContent([VDIR + b64e('/')])
    assert 'a.mkv$' in det_dir['list'][0]['vod_play_url']
    # A12/A13/A14 播放：raw_url + Referer/UA 头 + subs
    play_a = spider2.playerContent('', mkv['vod_id'])
    assert play_a['url'] == 'http://oss.example.com/a.mkv?sig=1'
    assert play_a['header']['Referer'] == 'http://nas:5244'
    assert play_a['header']['User-Agent'] == UA
    assert play_a['subs'][0]['url'].startswith('http://nas:5244/d/')
    assert play_a['subt'] == play_a['subs'][0]['url']
    # v2 探测（数组响应）+ data.url（A1/A12）
    list_v2 = json.dumps({'code': 200, 'data': {'files': [
        {'name': 'b.mp4', 'type': 3, 'size': 10,
         'modified': '2026-11-03T08:00:00Z'}]}})
    get_v2 = json.dumps({'code': 200, 'data': {'files': [
        {'url': 'http://direct.example.com/b.mp4'}]}})
    FakeRequests.routes = [
        (r'/api/public/path', {'resp': {'text': get_v2}, 'calls': [],
         'match': lambda m, u, kw: json.loads(kw.get('data') or '{}')
             .get('path', '').endswith('.mp4')}),
        (r'/api/public/path', {'resp': {'text': list_v2}, 'calls': []}),
        (r'/api/public/settings',
         {'resp': {'text': settings_v2}, 'calls': []}),
    ]
    spider3 = Spider(t4_api='')
    spider3._cache.clear()  # 单例跨段复用：清掉上段的 settings/raw 缓存
    spider3.init({'ndType': 'alist', 'url': 'http://old:5244', 'root': '/'})
    assert spider3.cli.detect()['v3'] is False
    page_v2 = spider3.categoryContent(spider3.cli.root_tid(), 1, {}, False)
    assert [v['vod_name'] for v in page_v2['list']] == ['b.mp4']
    play_v2 = spider3.playerContent('', page_v2['list'][0]['vod_id'])
    assert play_v2['url'] == 'http://direct.example.com/b.mp4', play_v2
    # A11 no_data 哨兵（列目录异常；错误信息进 vod_actor）
    err_body = json.dumps({'code': 403, 'message': 'invalid password'})
    FakeRequests.routes = [
        (r'/api/public/path', {'resp': {'text': err_body}, 'calls': []}),
        (r'/api/public/settings',
         {'resp': {'text': settings_v2}, 'calls': []}),
    ]
    page_err = spider3.categoryContent(spider3.cli.root_tid(), 1, {}, False)
    assert page_err['list'][0]['vod_id'] == NO_DATA
    assert page_err['list'][0]['vod_actor'] == 'invalid password'

    # ---------- Emby（E1-E19，P1）----------
    auth_body = json.dumps({'User': {'Id': 'uid1'}, 'AccessToken': 'tok1',
                            'SessionInfo': {
                                'Client': 'Yamby', 'DeviceName': 'Yamby',
                                'DeviceId': 'dev1',
                                'ApplicationVersion': '1.0.2'}})
    views_body = json.dumps({'Items': [
        {'Id': 'lib1', 'Name': '电影', 'ImageTags': {'Primary': 'tag1'}},
        {'Id': 'lib2', 'Name': '播放列表'}, {'Id': 'lib3', 'Name': '相机卷'}]})
    items_body = json.dumps({'Items': [
        {'Id': 'm1', 'Name': ' Movie #1$', 'ProductionYear': 2024,
         'ImageTags': {'Primary': 'p1'}, 'Type': 'Movie'},
        {'Id': 's1', 'Name': '剧集', 'Type': 'Series'}],
        'TotalRecordCount': 35})
    info_s1 = json.dumps({'Id': 's1', 'Name': '剧集', 'Type': 'Series',
                          'IsFolder': True, 'Genres': ['剧情'],
                          'ProductionYear': 2023, 'CommunityRating': 8.5,
                          'People': [{'Name': 'D1', 'Type': 'Director'},
                                     {'Name': 'A1', 'Type': 'Actor',
                                      'Role': '主角'}],
                          'Studios': [{'Name': 'ST'}],
                          'MediaStreams': [{'Type': 'Audio', 'Language': 'chi'},
                                           {'Type': 'Audio',
                                            'Language': 'chi'},
                                           {'Type': 'Audio',
                                            'Language': 'eng'}],
                          'RunTimeTicks': 27000000000,
                          'Overview': '简介\xa0文字'})
    seasons_body = json.dumps({'Items': [
        {'Id': 'se1', 'Name': '第 1 季', 'IndexNumber': 1}]})
    eps_body = json.dumps({'Items': [
        {'Id': 'e1', 'Name': 'Pilot#1', 'IndexNumber': 1},
        {'Id': 'e2', 'Name': 'Second', 'IndexNumber': 2}]})
    pb_body = json.dumps({'MediaSources': [
        {'Id': 'ms1', 'DirectStreamUrl': '/emby/Videos/m1/original.mp4'}],
        'PlaySessionId': 'psid1'})
    auth_entry = {'resp': {'text': auth_body}, 'calls': []}
    FakeRequests.routes = [
        (r'AuthenticateByName', auth_entry),
        (r'/Views', {'resp': {'text': views_body}, 'calls': []}),
        (r'/Users/uid1/Items\?',
         {'resp': {'text': items_body}, 'calls': []}),
        (r'/Items/s1\?', {'resp': {'text': info_s1}, 'calls': []}),
        (r'/Shows/s1/Seasons',
         {'resp': {'text': seasons_body}, 'calls': []}),
        (r'/Shows/s1/Episodes', {'resp': {'text': eps_body}, 'calls': []}),
        (r'PlaybackInfo', {'resp': {'text': pb_body}, 'calls': []}),
    ]
    spider4 = Spider(t4_api='http://127.0.0.1:9978/api/dsnd_e/proxy?do=py')
    spider4.init({'ndType': 'emby', 'url': 'http://emby:8096/',
                  'user': 'u', 'pass': 'p'})
    cli4 = spider4.cli
    assert isinstance(cli4, NdEmbyClient)
    home = spider4.homeContent(True)
    # E5 Views 过滤「播放列表/相机」
    assert [c['type_name'] for c in home['class']] == ['电影']
    assert home['class'][0]['type_id'] == EMBY_ID + 'lib1'
    assert len(spider4.homeVideoContent()['list']) == 2  # E6
    # E7 pagecount（TotalRecordCount 35 → pg1 有下页）
    cat = spider4.categoryContent(EMBY_ID + 'lib1', 1, {}, False)
    assert cat['pagecount'] == 2 and len(cat['list']) == 2
    # E8/E9：Series 条目 folder tag（可下钻）
    series_entry = [v for v in cat['list'] if v['vod_name'] == '剧集'][0]
    assert series_entry['vod_tag'] == 'folder'
    # E15 富字段
    det_e = spider4.detailContent([EMBY_ID + 's1'])
    evod = det_e['list'][0]
    assert evod['vod_director'] == 'D1' and evod['vod_actor'] == 'A1'
    assert evod['vod_area'] == 'ST'
    assert evod['vod_lang'] == 'chi / eng'  # 音频语言去重
    assert evod['vod_time'] == '45分钟'
    assert evod['vod_remarks'] == '评分：8.5'
    assert '简介 文字' in evod['vod_content']  # \xa0 清洗
    # E12 多季多线路 + E13 集名清洗（#→- $→|）
    assert evod['vod_play_from'] == '第 1 季'
    eps_line = evod['vod_play_url']
    assert '第1集 Pilot-1$emby://e1' in eps_line, eps_line
    assert '第2集 Second$emby://e2' in eps_line
    # E18 双轨：DirectStreamUrl 优先
    play_e = spider4.playerContent('', EMBY_ID + 'e1')
    assert play_e['url'] == 'http://emby:8096/emby/Videos/m1/original.mp4'
    assert play_e['parse'] == 0
    # E1 登录缓存（第二次 auth 不再发请求）
    calls_before = len(auth_entry['calls'])
    cli4.auth()
    assert len(auth_entry['calls']) == calls_before
    # E2 token 直填免密
    spider5 = Spider(t4_api='')
    spider5.init({'ndType': 'emby', 'url': 'http://emby:8096',
                  'user': 'uidX', 'token': 'tkX'})
    assert spider5.cli.auth()['AccessToken'] == 'tkX'
    assert spider5.cli.uid() == 'uidX'
    # E18 静态式兜底 + E19 无 MediaSources
    pb_static = json.dumps({'MediaSources': [{'Id': 'ms9'}],
                            'PlaySessionId': 'ps9'})
    pb_empty = json.dumps({'MediaSources': []})
    FakeRequests.routes = [
        (r'PlaybackInfo', {'resp': {'text': pb_static}, 'calls': []})]
    play_s = spider4.playerContent('', EMBY_ID + 'e1')
    assert '/emby/videos/e1/stream?' in play_s['url'] \
        and 'Static=true' in play_s['url'] \
        and 'api_key=tok1' in play_s['url'], play_s['url']
    FakeRequests.routes = [
        (r'PlaybackInfo', {'resp': {'text': pb_empty}, 'calls': []})]
    play_n = spider4.playerContent('', EMBY_ID + 'e1')
    assert play_n['parse'] == 1 and play_n['msg'] == '没有可用的媒体源'

    # ---------- 过滤/排序/分页杂项 ----------
    fl = parse_filters({'order': 'vod_size_desc', 'show': 'all'}, True)
    assert fl['order'] == 'vod_size_desc' and fl['show'] == 'all'
    assert parse_filters('', False) == {}
    rows = [{'vod_size': 3}, {'vod_size': 1}, {'vod_size': 2}]
    assert [r['vod_size'] for r in _sort_by_size(rows, order='desc')] == \
        [3, 2, 1]
    assert make_filters()[0]['value'][-1]['v'] == 'none'

    print('nd_spider selftest: all assertions passed')


if __name__ == '__main__':
    _selftest()
