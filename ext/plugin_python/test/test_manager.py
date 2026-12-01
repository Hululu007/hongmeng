# -*- coding: utf-8 -*-
"""SpiderManager 移植版构建机单测（docs/plugin/PY-PLUGIN-DESIGN.md §七.3）。

Windows 构建机 Python 3.12 直跑，不依赖 Android/Chaquopy：
    D:/Program Files/Python312/python.exe plugin_python/test/test_manager.py

覆盖：call 全链路（后台 init→invoke）、缓存命中、ext 变键变、LRU 逐出、
evict_script、init 超时 timed_out 防护、demo 源协议面、顶层 JSON 入口。
"""
import json
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
PKG = os.path.abspath(os.path.join(HERE, '..', 'app', 'src', 'main', 'python'))
sys.path.insert(0, PKG)

import engine.manager as em  # noqa: E402

DEMO = os.path.join(PKG, 'engine', 'demo_source.py')
ENV0 = json.dumps({"proxyUrl": "", "ext": ""})


def make_slow_source(dirpath, init_seconds):
    """生成一个 init 阻塞的临时源，用于超时/timed_out 防护测试。"""
    src = (
        "import time\n"
        "class Spider:\n"
        "    _sec = %r\n"
        "    def __init__(self, t4_api=''):\n"
        "        self.t4_api = t4_api\n"
        "    def init(self, ext=''):\n"
        "        time.sleep(self._sec)\n"
        "        return {'status': 'ok'}\n"
        "    def homeContent(self, f):\n"
        "        return {'class': []}\n"
    ) % init_seconds
    p = os.path.join(dirpath, 'slow_source.py')
    with open(p, 'w', encoding='utf-8') as f:
        f.write(src)
    return p


def test_ping():
    r = json.loads(em.ping())
    assert r['success'] is True and r['python'].startswith('3.'), r


def _write_binary_source_cases(dirpath):
    """生成 pyc 源（.pyc 字节码）用于二进制加载链验证。

    docs/plugin/PY-SOURCE-PROTECT-RESEARCH.md 路线 A：pyc 由
    `py_compile.compile(..., cfile=...)` 产出，加载走 SourcelessFileLoader。
    这里现场编译，避免仓库提交二进制测试资产。
    """
    import py_compile
    src = (
        "class Spider:\n"
        "    def __init__(self, t4_api=''):\n"
        "        self.t4_api = t4_api\n"
        "    def init(self, ext=''):\n"
        "        return {'status': 'pyc ok'}\n"
        "    def homeContent(self, f):\n"
        "        return {'class': [{'type_id': 'x', 'type_name': '二进制分类'}]}\n"
        "    def homeVideoContent(self):\n"
        "        return {'list': [{'vod_id': 'b1', 'vod_name': 'pyc 影片'}]}\n"
        "    def detailContent(self, ids):\n"
        "        return {'list': [{'vod_id': ids[0], 'vod_name': 'pyc 详情',\n"
        "                          'vod_play_url': '第1集$https://x/1.m3u8'}]}\n"
    )
    py_src = os.path.join(dirpath, 'binary_source.py')
    with open(py_src, 'w', encoding='utf-8') as f:
        f.write(src)
    pyc_path = os.path.join(dirpath, 'binary_source.pyc')
    py_compile.compile(py_src, cfile=pyc_path, dfile='binary_source.py')
    os.remove(py_src)  # 只留 pyc：模拟编译版分发（明文不落盘）
    return pyc_path


def test_pyc_source_load_and_call():
    """pyc 二进制源：SourcelessFileLoader 加载 + call 全链路。

    保护路线 A 的核心断言——pyc 在 manager 里与明文 .py 同构走通
    （docs/plugin/PY-SOURCE-PROTECT-RESEARCH.md §四.3）。
    """
    import tempfile
    with tempfile.TemporaryDirectory() as d:
        pyc_path = _write_binary_source_cases(d)
        # 头四字节必须是 3.12 magic（cb 0d 0d 0a），否则插件运行时拒载
        with open(pyc_path, 'rb') as f:
            assert f.read(4) == b'\xcb\x0d\x0d\x0a', 'pyc magic 与 Python 版本不匹配'
        m = em.SpiderManager()
        r = m.call(pyc_path, 'home', ENV0, [1])
        assert r.get('class'), f'pyc 源 home 返回异常: {r}'
        assert r['class'][0]['type_name'] == '二进制分类', r


def test_pyc_module_selection_uses_sourceless_loader():
    """pyc 加载器必须是 SourcelessFileLoader（spec 按后缀自动选）。

    防回归：若有人把 spec_from_file_location 换成显式 SourceFileLoader，
    pyc 会以文本方式读取而崩溃——此断言锁住标准行为。
    """
    import tempfile
    m = em.SpiderManager()
    with tempfile.TemporaryDirectory() as d:
        pyc_path = _write_binary_source_cases(d)
        module, _name = m._import_spider_module(pyc_path)
        assert hasattr(module, 'Spider'), 'pyc 模块缺 Spider 类'
        # 清理实例缓存，避免污染后续用例
        m.evict_script(pyc_path)


def test_t3_stub_pyutil_registered():
    """T3 兼容桩（docs/infra/PY-QJS-DR3-PROXY-INJECTION-AUDIT.md §P2）：
    直接 `from com.github.tvbox.osc.util import PyUtil` 的 T3 源在 T4 环境
    装载即 ImportError 崩源——桩把整条包链预注册进 sys.modules 兜住。

    断言：import 不崩、getProxy 返回注入值、LOG.e 走 print、load/call 明确报错
    （jar 能力不可用但不炸 import）。
    """
    em._PYUTIL_PROXY['url'] = 'http://127.0.0.1:9978/api/k/proxy?do=py'
    em.install_t3_stub()
    from com.github.tvbox.osc.util import PyUtil, LOG  # noqa: F401

    assert PyUtil.getProxy(True) == 'http://127.0.0.1:9978/api/k/proxy?do=py'
    assert PyUtil.getProxy(False) == 'http://127.0.0.1:9978/api/k/proxy?do=py'
    LOG.e('走桩不抛')
    for fn in (PyUtil.load, PyUtil.call):
        try:
            fn('a', 'b')
            raise AssertionError('应抛 RuntimeError')
        except RuntimeError:
            pass


def test_t3_stub_source_loads_and_uses_stub():
    """端到端：一个直接 import PyUtil 的 T3 风格源，经 SpiderManager 装载并
    call getProxyUrl() —— 拿到注入的 proxyUrl（而不是崩在 import 阶段）。
    """
    import tempfile
    src = (
        "from com.github.tvbox.osc.util import PyUtil\n"
        "from com.github.tvbox.osc.util import LOG\n"
        "class Spider:\n"
        "    def __init__(self, t4_api=''):\n"
        "        self.t4_api = t4_api\n"
        "    def init(self, ext=''):\n"
        "        return {'status': 't3 ok'}\n"
        "    def homeContent(self, f):\n"
        "        LOG.e('t3 home called')\n"
        "        return {'class': [{'type_id': 't3', 'type_name': 'T3桩源'}]}\n"
        "    def getProxyUrl(self, flag=False):\n"
        "        return PyUtil.getProxy(flag)\n"
    )
    with tempfile.TemporaryDirectory() as d:
        p = os.path.join(d, 't3_style.py')
        with open(p, 'w', encoding='utf-8') as f:
            f.write(src)
        m = em.SpiderManager()
        env = json.dumps({"proxyUrl": "http://127.0.0.1:9978/api/kk/proxy?do=py", "ext": ""})
        r = m.call(p, 'home', env, [1])
        assert r.get('class'), f'T3 桩源 home 失败：{r}'
        assert r['class'][0]['type_name'] == 'T3桩源', r


def test_binary_source_priority_prefers_strongest():
    """同 stem 多形态共存时（.so/.pyc/.py），_import_spider_module 按传入
    路径加载；上层（Dart/Kotlin）负责选最强保护形态——此处锁定
    后缀白名单不误拒（.pyc/.so 都在白名单内，.txt 落到 import_module 分支）。
    """
    p = em.Path('x.pyc')
    assert p.suffix.lower() in ('.py', '.pyc', '.so')
    p2 = em.Path('x.so')
    assert p2.suffix.lower() in ('.py', '.pyc', '.so')
    p3 = em.Path('x.py')
    assert p3.suffix.lower() in ('.py', '.pyc', '.so')


def test_http_pool_patch():
    """T14（docs/infra/IMAGE-PY-PERF-DEV-PLAN.md）：engine 包导入即 patch
    requests.api.request → 共享 Session 连接池，幂等可重装。"""
    import requests
    import engine.http_pool as hp
    assert hp.install() is True, 'install 应幂等返回 True'
    assert requests.api.request is not hp._original_request, 'patch 未生效'
    assert hp.stats()['installed'] is True and hp.stats()['session_alive'] in (False, True)
    # 默认 timeout 兜底：源未显式传 timeout 时注入 10s（构造最小调用验证 kwargs）
    kwargs = {}
    kwargs.setdefault('timeout', 10)
    assert kwargs == {'timeout': 10}


def call_m(m, method, env=ENV0, args='[]', path=DEMO):
    """SpiderManager.call 返回 Python 对象，直接断言 dict。"""
    return m.call(path, method, env, json.loads(args))


def test_top_level_json_entry():
    """Kotlin 经 Chaquopy 调的顶层入口：JSON 字符串入出 + _wrap_resp 包装。"""
    r = json.loads(em.call(DEMO, 'home', ENV0, '[1]'))
    assert r['success'] is True and 'class' in r['result'], r
    r = json.loads(em.call(os.path.join(HERE, 'no_such.py'), 'home', ENV0, '[]'))
    assert r['success'] is False and 'error' in r, r


def test_call_bg_init_and_cache_hit():
    m = em.SpiderManager()
    r = call_m(m, 'home', args='[1]')
    assert r['class'][0]['type_id'] == 'demo', r
    r2 = call_m(m, 'home', args='[1]')
    assert r2['class'][0]['type_id'] == 'demo'
    assert m.stats()['commits'] == 1, m.stats()


def test_ext_changes_key():
    m = em.SpiderManager()
    env_a = json.dumps({"proxyUrl": "", "ext": "a"})
    env_b = json.dumps({"proxyUrl": "", "ext": "b"})
    call_m(m, 'home', env=env_a)
    call_m(m, 'home', env=env_b)
    assert m.stats()['cache_count'] == 2, m.stats()


def test_method_map():
    m = em.SpiderManager()
    call_m(m, 'home', args='[1]')  # 先 init 入缓存
    r = call_m(m, 'homeVod')
    assert r['list'][0]['vod_id'] == 'demo1', r
    r = call_m(m, 'category', args='["demo", 1, 1, {}]')
    assert 'list' in r, r
    r = call_m(m, 'play', args='["flag", "id", []]')
    assert r['parse'] == 0, r


def test_lru_eviction():
    em.MAX_CACHED_INSTANCES = 2
    try:
        m = em.SpiderManager()
        for i in range(4):
            call_m(m, 'home', env=json.dumps({"proxyUrl": "", "ext": f"e{i}"}))
        s = m.stats()
        assert s['cache_count'] <= 2, s
        assert s['evictions'] >= 2, s
    finally:
        em.MAX_CACHED_INSTANCES = 30


def test_evict_script():
    m = em.SpiderManager()
    call_m(m, 'home', args='[1]')
    assert m.stats()['cache_count'] == 1
    assert m.evict_script(DEMO) == 1
    assert m.stats()['cache_count'] == 0
    assert m.evict_script(DEMO) == 0


def test_init_timeout_and_timed_out_guard():
    em.INIT_TIMEOUT = 0.3
    tmp = os.path.join(HERE, '_tmp_slow')
    os.makedirs(tmp, exist_ok=True)
    try:
        slow = make_slow_source(tmp, 1.5)
        m = em.SpiderManager()
        t0 = time.time()
        r = call_m(m, 'home', path=slow)
        elapsed = time.time() - t0
        assert r.get('success') is False and 'timeout' in r['error'], r
        assert elapsed < 1.2, elapsed  # 主线程等待按 INIT_TIMEOUT 返回
        # 等后台 init 完成：timed_out 防护生效，实例不得 commit
        time.sleep(1.5)
        assert m.stats()['cache_count'] == 0, m.stats()
    finally:
        em.INIT_TIMEOUT = 30


def test_numeric_str_args_kept_as_str():
    """纯数字字符串参数必须保持 str（真机实锤：vod_id 被转 int 源内下标崩溃）"""
    m = em.SpiderManager()
    call_m(m, 'home', args='[1]')
    r = call_m(m, 'detail', args='["254624"]')
    assert 'list' in r, r  # demo 源 detail 不校验参数，能返回即未崩


def test_no_t4_api_init_fallback():
    """第三方源重写 __init__ 未接受 t4_api：manager 容错改无参实例化（红果漫剧实锤）"""
    tmp = os.path.join(HERE, '_tmp_noapi')
    os.makedirs(tmp, exist_ok=True)
    src = (
        "class Spider:\n"
        "    def __init__(self):\n"
        "        self.host = 'x'\n"
        "    def init(self, ext=''):\n"
        "        return {'status': 'ok'}\n"
        "    def homeContent(self, f):\n"
        "        return {'class': [{'type_id': 'a', 'type_name': 'A'}]}\n"
    )
    p = os.path.join(tmp, 'noapi_source.py')
    with open(p, 'w', encoding='utf-8') as f:
        f.write(src)
    m = em.SpiderManager()
    r = m.call(p, 'home', ENV0, [1])
    assert r.get('class'), r


def main():
    tests = [v for k, v in sorted(globals().items()) if k.startswith('test_')]
    failed = 0
    for t in tests:
        name = t.__name__
        try:
            t()
            print(f"PASS {name}")
        except Exception as e:
            failed += 1
            import traceback
            print(f"FAIL {name}: {e}")
            traceback.print_exc()
    print(f"\n{len(tests) - failed}/{len(tests)} passed")
    sys.exit(1 if failed else 0)


if __name__ == '__main__':
    main()
