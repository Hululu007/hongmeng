# py 影视源写作指南（Agent 精要版）

多源合映/DsPlayer 的 Python 站点源（TVBox 系 Spider 契约）。完整基类与内置示例
在插件工程 `ext/plugin_python/app/src/main/python/base/spider.py` 与
`engine/demo_source.py`；本指南只给写源/改源/修源够用的契约面。

## 一、文件形态

- 单个 `.py` 文件，类名必须叫 `Spider`（继承插件基类 `BaseSpider`，
  或自带全套方法的独立类——导入校验只认类结构与方法集）。
- 落盘位置：`spider/hipy/<文件名>.py`，登记 key＝`local_py_<文件名去后缀>`，
  文件名即源名的主要来源（`@header` 头元数据可声明名称/开关等）。
- 实例是**单例**（基类 `__new__` 只认类自身字典的实例）：跨调用状态放
  `self._cache` 等实例字段，不要用模块级全局变量存会话状态。
- 构造签名 `__init__(self, t4_api="")`；`self.t4_api` 是壳子服务基址，
  `init(extend)` 收到的是源配置里的 ext（字符串，常见为 JSON 文本，
  自行解析）。

## 二、方法契约（按需覆写，未覆写走基类空实现不炸）

| 方法 | 入参 | 返回 |
|---|---|---|
| `init(extend)` | ext 字符串 | 任意（常用 dict 状态） |
| `homeContent(filter)` | filter 布尔 | `{"class":[{"type_id","type_name"}], "filters":{tid:{key,name,value:[{n,v}]}}}` |
| `homeVideoContent()` | — | `{"list":[vod, ...]}`（首页推荐，可空列表） |
| `categoryContent(tid, pg, filter, extend)` | 分类 id、页码（int）、筛选开关、筛选 kv | `{"list":[...], "page":pg, "pagecount":N, "limit":M, "total":T}` |
| `detailContent(ids)` | id 列表（取第一个） | `{"list":[vod详情]}` |
| `searchContent(wd, quick, pg)` | 关键词、快速标记、页码 | 同 category 的分页结构 |
| `playerContent(flag, id, vipFlags)` | 线路名、播放 id、vip 线路表 | `{"parse":0/1, "jx":0/1, "url":..., "header":{...}}` |
| `localProxy(params)` | 代理参数 dict | 五元组 `[status, contentType, content, headers?, toBytes?]`（同 dr3） |

- 返回 **dict 或 JSON 字符串都收**（demo 源两种形态混用）；但同一方法
  全程保持一种，别时 dict 时 str。
- vod 条目字段：`vod_id / vod_name / vod_pic / vod_remarks`；详情另带
  `vod_content / vod_actor / vod_director / vod_year / vod_area /
  vod_play_from / vod_play_url`。
- 播放串格式（全引擎统一）：线路名以 `$$$` 分隔（`vod_play_from`），
  每条线路内集以 `#` 分隔、集名与地址以 `$` 分隔：
  `第1集$https://...#第2集$https://...`。
- `vod_id` 必须**稳定**：列表与详情两次生成不一致会串片；用站方真实 id，
  不要用标题或序号现拼。
- 分页到头：返回空 `list` 即终止（框架自动处理），`pagecount` 给真实值。

## 三、playerContent 口径

- 直链可播：`parse: 0`、`url` 给真实媒体地址（m3u8/mp4），防盗链头放
  `header`（如 Referer/User-Agent）。
- 网页播放页：`parse: 1` 交壳子嗅探；需外部解析接口时 `jx: 1`。
- 取不到地址时返回空 `url` 并让上层报错，**不要**把详情页地址冒充直链
  （探活会判死、用户只看到「线路已失效」）。

## 四、本地代理

- 源内需要回源代理时读注入的 `proxyUrl`（模板 `getProxyUrl()` 直读），
  禁止写死端口。
- 回调 `localProxy(params)` / `proxy(params)` 返回五元组，语义同 dr3
  （见《源本地代理指南》`docs` 短名 `proxy`）。

## 五、可用库与请求

- 引擎环境已备 `requests`、`lxml`、`Crypto`（AES/RSA）、标准库
  （re/json/hashlib/zlib/gzip/base64/urllib）。
- 请求要带齐站方所需头（UA/Referer/Cookie）；GBK 站点注意
  `response.encoding` 与搜索词编码。
- 方法内异常会被引擎收成该环节失败：自己不要吞异常后返回假数据，
  空数据就老实返回空结构。

## 六、写/改/生效/验证（壳内标准流）

1. 写：`write_source(path="hipy/<名>.py", content=全文)`——写后自动
   扫描入库（force 跳节流），源管理立即可见，**免重装免重启**。
2. 生效：引擎按文件指纹（mtime:size）在下一次调用时重载新码；站行
   元数据（名/分类/开关）随扫描按文件 sha 刷新。
3. 验证：`site_ping`（测活）→ `site_home`（分类非空）→
   `site_category`（列表非空）→ 取首条 `site_detail`（线路/选集）→
   `site_play`（走完整 PlayResolver 出真链）。整站批量验用
   `site_check`（异步作业）＋`site_check_report` 看逐环节结论。
4. 修源：先 `site_check_report` / `logs_read` 看失败环节与异常原文，
   `read_source` 读原文，定点改后回第 1 步，复验失败环节到绿。
