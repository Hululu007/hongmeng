# DsPlayer 编程调试 · Python 示例
# print 输出到下方控制台；给 _result 赋值 → 控制台 "⇒" 行显示其 repr。
print("Hello from DsPlayer Python!")

# hipy 源同款环境：base.spider 随插件内置，直接 import
from base.spider import Spider
s = Spider()
print("Spider 实例:", type(s).__name__)

# pip 预装可直接用：requests / lxml / pycryptodome / pyquery /
# beautifulsoup4 / jsonpath / json5 / jinja2 / cachetools
import requests
print("requests:", requests.__version__)

_result = s   # ⇒ <base.spider.Spider object at 0x...>
