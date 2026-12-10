# 实验室·网盘管理设计（ds.netdisks 跟官方补齐）

> 状态：已实施（代码与契约测试落树；analyze/测试待 CI，真机全链待验）
> ｜ 最后更新：2026-12-02 ｜ 关联代码：lib/services/netdisk/（netdisk_account.dart / netdisk_store.dart / netdisk_tester.dart / netdisk_station_sync.dart）、lib/services/web/web_bridge.dart（netdisks 域）、lib/services/web/web_ds_js.dart（ds.netdisks）、lib/pages/lab/lab_netdisks_page.dart、lib/pages/lab/lab_page.dart（网盘管理卡）、assets/py/nd_spider.py

## 一、是什么

跟 DS 官方 1.2.7 补齐的成体系功能：自建服务器（Emby / WebDAV / Alist）
账号管理。两张脸读写同一份数据：

1. **实验室「网盘管理」页**（路由 `/lab/netdisks`，官方同名）：账号
   增删改 / 启停 / 连通性测试 / 打开站点；
2. **网页源桥 `ds.netdisks`**：配置助手.html 等 HTML 源经桥读写同一
   批账号（页面 `if (ds.netdisks)` 守卫——桥在，网盘区亮起）。

账号启用后自动**成站**：官方 `nd_spider.py`（随包资产，首启释放到
应用支持目录）注册为 py-local 站点进片库站点列表，ext 携带该账号的
连接配置。与五家网盘（115/夸克/阿里/百度/139，底栏「网盘」页）完全
分开记账——这里是用户自建服务器；Emby 只经此成站浏览，**不接媒体墙**。

## 二、桥协议（官方档案＋配置助手.html 双证逐字段）

| 方法 | 入参 | 返回 |
|---|---|---|
| `list()` | — | `{list: [{id, name, url, enabled, type, user, passMasked}]}` |
| `add(cfg)` | 单对象 `{ndType, url, user, pass, name}`（可带 token/root） | `{ok, message, test: {ok, message, count, ms}}` |
| `test(id)` | `{id}` | `{ok, message, count, ms}` |
| `toggle(id, want)` | 位置参数（注入 JS 收进 `{args: [id, want]}`） | `{ok, enabled}` |
| `remove(id)` | `{id}` | `{ok}` |

语义钉死：`add` 的 `ok` = 账号已建；连通性只看 `test` 子对象（页面
据此提示「已添加但连接失败」）。名称为空回落地址主机名（页面同款
兜底）。未知方法错误串 `unknown netdisks method: <m>`。

**安全红线**：密码/令牌永不回桥面——list 只出 `passMasked`
（有密码 `'******'`、无密码 `''`）；凭据经五家网盘同一份
CloudCredentialStore 混淆存储（每安装随机密钥 XOR+SHA-256，与仓库
既有凭据同等保护等级，非系统级安全存储，文件头注释已如实标注），
providerId = `netdisk_<账号id>`，fields = `{pass, token}`。元数据
（不含凭据）以 JSON 存 SharedPreferences 键 `netdisks_accounts_v1`。

## 三、连通性测试（三型实测，count/ms 不伪造）

- **Emby**：`POST /Users/AuthenticateByName` 认证（或直用已存令牌）
  → `GET /Users/<id>/Views`（无 id 回落 `/Library/MediaFolders`），
  count = Items 数；
- **WebDAV**：`PROPFIND` 根路径 Depth:1（Basic 或 Bearer），
  count = multistatus `<response>` 数 − 1（去自身）；
- **Alist**：`POST /api/auth/login`（或直用令牌）→ `POST /api/fs/list`
  根路径，count = content 数。

日志前缀 `[netdisk_test]`（官方同名）。失败 message 经
`humanNetdiskError` 中文化，不外泄英文异常整串。测试由壳侧 Dart
直连（不经 py 引擎）——无引擎时测试照样可用。

## 四、成站（nd_spider.py）

- 站点 key `py-netdisk-<账号id>`（含官方 `py-netdisk` 命名），
  sourceType `py-local`、分类「影视」；
- ext = 蜘蛛配置 JSON：`ndType/url/user/pass/token/root/insecure/
  timeout/showAll`，字段语义经官方蜘蛛源码坐实：token = 访问令牌
  （Emby 直登令牌 / Alist 令牌 / WebDAV 令牌字段），root = 浏览根
  路径（默认 `/`）；
- 蜘蛛文件经 PySourceStore 外部路径注册指向释放副本；账号停用 /
  删除 / 成站总开关关 → 站点连带下线（删除确认文案与官方一致：
  「会一并移除对应的网盘站点」）；
- WebDAV 播放在蜘蛛内走壳网关 `/mediaProxy`（本地网关已实装该
  路由）；播放链依赖市场 **Python 引擎插件**，管理页顶部有中文
  引导，缺引擎不静默失败；
- 成站总开关：设置 → 外观 →「网盘服务器成站」（`showNetdiskTab`，
  默认开）——多源合映底栏无网盘管理页签，本开关管成站露出而非页签
  显隐，与官方键名对应、语义按我方壳形态落地。

## 五、与配置助手的对账点

配置助手.html 五调用点（list/add/test/toggle/remove）与本桥逐点
同形；页面守卫 `if (ds.netdisks) loadNd();` 在桥注入后成立，网盘
区（列表/添加/测试/启停/删除）整体点亮。反向对账表见施工报告
REPORT_NETDISKS.md。

## 六、未验

- analyze / 契约测试待 CI（本机 Flutter 版本与钉版不合＋离线拉不到
  依赖，与既往各批同口径登记）；
- 真机：实验室加 Emby/WebDAV/Alist 各一台 → 配置助手网盘区亮起且
  双向同步 → 成站可浏览可播（需先装 Python 引擎插件）；
- Emby token 直登形态、Alist 公开（免登录）形态未逐一实测。
