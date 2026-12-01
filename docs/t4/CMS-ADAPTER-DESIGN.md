# CMS 资源站适配器设计（t0/t1）

> 状态：已实施（真机验收：2026-09-18 `11d173d` CMS gzip 未解压根修后 t0/t1 真机可用，随 v0.4.5 发版——release notes 明文「t0/t1 资源站真机真正可用」） ｜ 最后更新：2026-10-01 ｜ 关联代码：lib/services/t4/cms_client.dart
> 注：离线单测已补（test/cms_client_test.dart 15 例，XML/JSON/GBK/分页/分流/导入）；
> 真实站点端到端待真机。
> 协议基准：FongMi TV（`<FongMi-TV>`）`SiteApi.java` + `Result.java`/`Vod.java` 双注解。
> 目标：让 TVBox 配置里的 type=0（CMS XML 资源站）与 type=1（CMS JSON 资源站）像 t3/t4 一样进点播/首页/搜索/详情/播放全链路。

## 一、协议事实（FongMi 基准，调研结论）

### 1.1 接口形态（全部 GET，参数拼 query）

CMS 资源站 = MacCMS 体系的采集接口，`site.api` 即接口根地址（如 `https://api.example.com/api.php/provide/vod`）。两类的差异只有**响应格式**与 **ac 参数值**：

| 操作 | type 0（XML） | type 1（JSON） |
|---|---|---|
| 首页 | GET 裸 api（零参数）→ XML | GET 裸 api（零参数）→ JSON |
| 分类 | `ac=videolist&t=<tid>&pg=<n>` | `ac=detail&t=<tid>&pg=<n>`（有筛选另带 `f=<JSON>`） |
| 详情 | `ac=videolist&ids=<id>` | `ac=detail&ids=<id>` |
| 搜索 | `wd=<kw>&pg=<n>&quick=&extend=`（extend 恒空串） | 同左 |
| 播放 | **不发请求**，集 URL 即播放地址 | 同左 |

- ac 规则（FongMi `SiteApi.ac()`）：`type==0 → "videolist"`，否则 `"detail"`。详情/分类/补图统一用该函数取值。
- 分页字段：`page / pagecount / limit / total`——JSON 为顶层键；XML 为 `<list>` 元素属性（`<list page="1" pagecount="233" limit="20" total="4656">`）。

### 1.2 响应结构

**JSON（type 1）**——与 drpyS/T4 已有的 list/detail 结构完全同构，零新模型：

```json
{ "class": [{"type_id": 1, "type_name": "动作片"}],
  "list": [{"vod_id": 1, "vod_name": "xx", "vod_pic": "...", "vod_remarks": "HD",
            "vod_year": "2023", "vod_area": "大陆", "vod_actor": "...", "vod_director": "...",
            "vod_content": "...", "vod_play_from": "线路A$$$线路B",
            "vod_play_url": "第01集$url1#第02集$url2$$$第01集$urlA"}],
  "page": 1, "pagecount": 233, "limit": 20, "total": 4656 }
```

**XML（type 0）**——根 `<rss>`，字段名短形态：

```xml
<rss>
  <class><ty id="1">动作片</ty><ty id="2">喜剧片</ty></class>
  <list page="1" pagecount="9" limit="20" total="170">
    <video>
      <id>1</id><name>片名</name><type>动作片</type><pic>http://..</pic>
      <note>HD</note><year>2023</year><area>大陆</area><director>..</director>
      <actor>..</actor><des>简介</des>
      <dl><dd flag="线路A">第01集$url1#第02集$url2</dd><dd flag="线路B">第01集$urlA</dd></dl>
    </video>
  </list>
</rss>
```

字段映射（XML→我方模型）：`id→vod_id`、`name→vod_name`、`type→type_name`、`pic→vod_pic`、`note→vod_remarks`、`year→vod_year`、`area→vod_area`、`director→vod_director`、`actor→vod_actor`、`des→vod_content`、`dl/dd@flag→vod_play_from`（`$$$` 连接）、`dl/dd 文本→vod_play_url`（`$$$` 连接）。

### 1.3 选集与播放（关键差异）

- 选集串三级分隔符与 T4 完全一致：线路 `$$$`、分集 `#`、`集名$url`（`$` 切分，缺名兜底「第N集」）。**`T4Vod.lines` 已实现，CMS 直接复用**。
- 播放**没有 ac=play 一步**：集 URL 就是最终媒体直链（m3u8/mp4 等）。FongMi 决策式：`parse = isVideoFormat(url) ? 0 : 1`——直链格式 → 直接播；否则当网页进 WebView 嗅探。
- `site.playUrl` 前缀（jx 前缀，网页付费站）：FongMi 拼 `playUrl + url` 走解析。**本仓一期裁剪不实现**（真实 TVBox t0/t1 资源站均为直链形态，撞到再按 SOURCE-COMPAT 规则补表）。

### 1.4 补图（fetchPic）

`videolist`/首页裸响应常缺 `pic`。FongMi：**首页与搜索**结果首条无图时，按 ids 集合重拉一次 `ac=<ac()>&ids=<逗号拼接>` 换回带图列表；**分类页不补**（性能取舍，保持一致）。ids 过滤：site.categories 声明了分类白名单时只补白名单内条目（本仓 CMS 源无此声明场景，恒全量）。

### 1.5 编码

老 XML 站常见 **GBK/GB2312**。FongMi 由 OkHttp 按 Content-Type charset 自动解码。我方 `T4Request._responseDecoder` 恒 utf8（allowMalformed）——GBK 体会变替换符且不可逆，**CMS 请求必须走 bytes 通道自解码**。

## 二、方案设计

### 2.1 总体

沿用现有「`T4Client` 唯一分发收口」架构（py/qjs/drpy3 同款模式）：新增 `CmsClient` 协议适配器，`T4Client` 六方法内部按 `site.isCms` 转发。**调用点（点播/首页/搜索/详情/换源/收藏/历史）零改动**。

```
DetailController / VodController / HomeController / SearchController
        │ 统一调 T4Client 六方法（不变）
        ▼
     T4Client ── isPy→PySpiderClient / isQjs→QjsSpiderClient / isDrpy3→Drpy3SpiderClient
        └── isCms→CmsClient（新增：XML/JSON 双格式 + GBK 解码 + fetchPic 补图）
        ▼
   PlayResolver.resolve() ── site.isCms 前置分流（新增）：
        媒体后缀直链 → PlayType.direct
        其余        → PlayType.sniff（复用既有嗅探页/WebView/headless 全链）
```

### 2.2 模型层（`lib/models/t4/t4.dart`）

`T4Site.sourceType` 扩展两值：`'cms0'`（XML）/ `'cms1'`（JSON）。新增 getter：

```dart
bool get isCms => sourceType == 'cms0' || sourceType == 'cms1';
int get cmsType => sourceType == 'cms0' ? 0 : sourceType == 'cms1' ? 1 : -1;
```

- 配置导入（`_parseConfigInto`）：`type=0 → cms0`、`type=1 → cms1`，category 缺省补「影视」（对齐 py/qjs 收录口径）。
- `toDbMap/fromDbMap` 已透传 sourceType 字符串，持久化零 schema 变更。
- 手动添加（`addManualSite`）加可选参数 `sourceType`（默认 't4' 不变）。

### 2.3 适配器（新文件 `lib/services/t4/cms_client.dart`）

`CmsClient(T4Site site)`，方法与 T4Client 同构（返回类型一致，调用点无感）：

| 方法 | CMS 实现 |
|---|---|
| `home()` | GET 裸 api → 解析 → `(classes, filters: {}, list)`；首条无图触发补图 |
| `category(tid, pg, ext)` | `ac=<t0?videolist:detail>&t&pg`（ext 忽略，CMS 无筛选数据）→ T4Page |
| `detail(vodId)` | `ac=<同上>&ids=` → 单条 T4Vod（vod_id 缺失用请求 id 回填，对齐 T4Client） |
| `search(keyword, pg)` | `wd&pg` → T4Page；首条无图触发补图 |
| `ping()` | `detail('1')` 可达即活（对齐 py 分支模式） |
| `playRaw/action` | **不实现**（resolver 前置分流 + CMS 无 action 条目，调用不到） |

内部构件（全在本文件内，不外溢）：

1. **请求层**：复用 `T4Request.dio` 单例（重试拦截器/超时/UA 全继承），`Options(responseType: ResponseType.bytes)` 拿原始字节；编码判定 = Content-Type charset 参数 → `decodeTxtBytes`（BOM → UTF-8 严格 → GBK 兜底，`lib/utils/txt_codec.dart` 已有）。
2. **XML 解析层**：`xml` 包 7.0.1（**已在 pubspec.lock 传递依赖，零新增下载**，仅 pubspec.yaml 转直接依赖）。`cms0` 全部响应按 §1.2 映射表转 T4Category/T4Vod/T4Page；分页 hasNext 读 `<list>` 属性 pagecount（同 `_resolveHasNext` 语义：pagecount 优先 → 空列表兜底）。
3. **坏 XML 容错**：CMS 站常见裸 `&`（未转义）。首解失败 → 正则替换非实体 `&` 为 `&amp;` 重试一次；再失败返回空结果（不抛，保持首页/搜索可渲染）。
4. **补图 fetchPic**：对齐 FongMi——home/search 结果**首条**无图时，取全部 ids 拼逗号重拉 `ac=<ac()>&ids=` 换回带图列表（一页约 20 条，URL 长度无虞）；category 不补。
5. **site.api 自带 query 合并**：沿用 `_uri` 同款 `{...base.queryParameters, ...params}` 铁律（pwd 类参数不丢）。

### 2.4 播放分流（`lib/services/play_resolver.dart`）

`_resolveInner` 在 push 拦截之后加 CMS 分支（不发起任何请求）：

```dart
if (client.site.isCms) {
  final direct = _isDirectMedia(playUrl);   // .m3u8/.mp4/.flv/.mkv/.avi/.ts/.mp3/... 后缀判定
  return direct
      ? T4PlayResult(type: PlayType.direct, url: playUrl)   // applyProxy 照常收口
      : T4PlayResult(type: PlayType.sniff, url: playUrl);   // 网页 → 既有嗅探链
}
```

- 判定正则与 `_mediaSuffixRe` 同族扩容（补 .mkv/.avi/.webm 等，与 `SnifferService.priorityOf` 口径一致从宽——CMS 直链后缀花样多，宁可多走 direct，播不了由内核报错换集）。
- direct 结果照常过 `applyProxy`（代理播放对 CMS 直链同样有意义）；sniff 走既有 Android 嗅探页/Windows headless 链路，零新增。
- 预解析缓存（`_prefetchNext`）对 CMS 天然命中（resolve 无请求），无碍。

### 2.5 接线清单

| # | 位置 | 改动 |
|---|---|---|
| W1 | `models/t4/t4.dart` | sourceType 两新值 + `isCms`/`cmsType` getter |
| W2 | `services/t4/cms_client.dart` | 新文件（§2.3） |
| W3 | `services/t4/t4_client.dart` | home/category/detail/search 四处 `if (site.isCms)` 转发 + ping 分支 + `_srcLabel` 补 `[cms]` |
| W4 | `services/play_resolver.dart` | `_resolveInner` CMS 分流（§2.4） |
| W5 | `services/site_service.dart` | `_parseConfigInto` 收录 type 0/1 → cms0/cms1；`addManualSite` 加 sourceType 参数 |
| W6 | `pages/settings/tabs/site_manage_tab.dart` | 手动添加对话框加类型选择（T4 / CMS(XML) / CMS(JSON)） |
| W7 | `pubspec.yaml` | `xml: ^7.0.1` 转直接依赖（lock 已有，离线可解） |

### 2.6 不做 / 裁剪项

- `site.playUrl` jx 前缀、`site.click` WebView 点击脚本：一期不实现（真实资源站均为直链；网页付费站撞到按 SOURCE-COMPAT 规则补表再议）。
- t1 筛选 `f=` 参数：CMS 站无筛选元数据下发（filters 恒空），参数位无数据可传。
- XML 站点 `<ty>` 分类的父级/排序属性：MacCMS 无此结构，不需要。
- CMS 源的 cr 跳转 / action / folder / mergeList：均为 T4 生态语义，CMS 无此概念。

## 三、测试计划

`test/cms_client_test.dart`（离线单测，纯逻辑注入固定响应体）：

1. **XML 解析**：home（class+list+分页属性）、category（videolist 无图列表）、detail（dl/dd 多线路 → lines 选集名/url 断言）。
2. **JSON（t1）**：category 分页 hasNext、detail 复用 T4Vod.lines。
3. **编码**：GBK XML 字节 → 正确中文（charset 头 + 声明双路径）。
4. **容错**：裸 `&` XML 重试成功；彻底坏文本返回空不抛。
5. **resolver 分流**：直链 m3u8 → direct；`xxx.com/play?id=1` → sniff。
6. **导入**：`_parseConfigInto` 对 type=0/1 条目产出 cms0/cms1 源。

门禁：`flutter analyze --no-pub` 0 error + `flutter test --no-pub` 全绿。

## 四、验收

- 单测覆盖 §三。
- 桌面 T4 全链路自测（`DS_SELFTEST=detail`，drpyS :5757）不受影响（回归）。
- 真机：导入含 t0/t1 的 TVBox 配置 → 点播页分类/翻页/搜索 → 详情选集 → 播放出画（Exo 直链）；手动添加 CMS(XML) 源全链路同验。
- SOURCE-COMPAT 补 #27（CMS t0/t1 协议适配，指向本文档）。
