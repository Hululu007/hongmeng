# T4 源兼容性矩阵（SOURCE-COMPAT）

> 状态：持续维护 ｜ 最后更新：2026-12-02
> 用途：每实测一个新源遇到协议/数据差异，**先在本表追加一条（含根因与处置），再改代码**。
> 避免重复踩坑，也让后续源测活/自动化有据可依。处置列注明「已修 / 待办 / 不处理」。

## 一、协议与解析差异

| # | 现象 | 根因 | 处置（涉及文件） | 状态 |
|---|---|---|---|---|
| 1 | 详情「获取详情失败」，个别源全挂 | 源返回 `vod_id: null`，被 `isValid` 误杀 | 放宽 `T4Vod.isValid`；`T4Client.detail` 用请求 id 回填（`models/t4/t4.dart`、`t4_client.dart`） | ✅ 已修 |
| 2 | 部分源所有接口 404/鉴权失败 | `site.api` 自带 query（如 `pwd=dzyyds`），`Uri.replace(queryParameters:)` 会覆盖丢 pwd | `_uri()` 合并 `{...base.queryParameters, ...params}`（`t4_client.dart`） | ✅ 已修 |
| 3 | 个别源请求握手失败 errorCode 10 | 源仅支持 HTTP/1.1，Http2Adapter 强升 h2 失败 | T4Request 固定 `IOHttpClientAdapter`，不启用 h2（`http/init.dart`） | ✅ 已修 |
| 4 | 分类/搜索翻页永不终止或提前终止 | 分页字段名不一（`pagecount/totalPages`、`total/recordcount`）；部分源以 `vod_id='no_data'` 哨兵表空页 | `_resolveHasNext`：pagecount 优先 → no_data → 空 list；各处过滤 `no_data`（`t4_client.dart`、`t4.dart`） | ✅ 已修 |
| 5 | 选集名缺失/乱码 | `vod_play_url` 条目缺 `name$` 前缀 | `_parseLines` 缺名用「第N集」兜底（`t4.dart`） | ✅ 已修 |
| 6 | 播放头注入无效 | 字段名 `headers`/`header` 双写法；值可能为 JSON 字符串 | `play_resolver.dart` 双字段兼容 + 字符串反序列化 | ✅ 已修 |
| 7 | ext 传参丢失筛选 | 部分源配置 `ext` 是对象非字符串 | `T4Site.fromJson` 对象则 `jsonEncode` | ✅ 已修 |
| 8 | `vod_tag=action` 条目当普通片点开 | 特殊动作条目（如刷新/签到） | 数据层保留渲染（`_parseVodList` 不再过滤）；VodCard 补「动作」角标；详情页入口拦截报「该条目为源内动作」（实测「设置中心」源全量 action 条目）（`t4_client.dart`、`vod_card.dart`、`detail_controller.dart`） | ✅ 已修 |
| 9 | 选集 url 为外站 jump 页（非直链非页面嗅探可解） | 部分源 play 返回 302/jump url | 已由嗅探分支覆盖（非 http 特征交给 webSniff）；jump 失败提示换线路 | ✅ 覆盖 |
| 10 | `co_xxx`/`co@` 聚合标识当 url 电视失败 | 网盘聚合源标识，非 http 资源 | `PlayResolver.resolvePush`：嗅探失败后经 push_agent 兜底一次（`play_resolver.dart`、`detail_page.dart`）；无 push_agent 报「暂不支持该链接」 | ✅ 已修（单测 push_test） |
| 11 | 选集 URL `push://` 前缀 | 推送协议，需 push_agent 源中转 | `resolve()` 前置拦截 `_resolvePush`：push_agent `ac=detail&ids=` 解析第一线路第一集后走常规状态机；只递归一层防环；缺失明确报错（`play_resolver.dart`） | ✅ 已修（单测 push_test） |
| 12 | 快速翻页/搜索被源限流（429/空响应） | 源防刷 | `loadMore` 失败即停（已做）；搜索请求间加 300ms 间隔（实施时补）；**不做自动重试放大** | ⏳ 待办（轻） |

## 二、播放差异

| # | 现象 | 根因 | 处置 | 状态 |
|---|---|---|---|---|
| 13 | 「有声无画」（MPV，Windows） | media_kit D3D11 硬渲与 Impeller 冲突 | 默认软渲 `Pref.hwRender=false` + `androidAttachSurfaceAfterVideoParameters` | ✅ 已修 |
| 14 | Exo 播放器换源后画面滞留 | controller 复用旧 texture | `VideoPlayer` key 绑 `dataSource`（`exo_video_view.dart`） | ✅ 已修 |
| 15 | 带 headers 的直链 403 | media_kit fork 的 `Media` 无 httpHeaders 参数 | `NativePlayer.setMediaHeader(headers:)` 注入；Exo 走 `networkUrl(httpHeaders:)` | ✅ 已修 |
| 16 | parse=1 / 非 http url 无法播 | 需嗅探 | Android 嗅探页（遮罩+候选治理+超时重试/换线路）；Windows 改 flutter_inappwebview headless（WebView2）→ [SNIFFER-DESIGN.md](t4/SNIFFER-DESIGN.md) | ✅ 已修（Windows 待 WebView2 实机回归） |
| 17 | HTTP/1.1-only 的**媒体直链**（非接口） | 与 #3 同源但发生在播放层 | Exo 天然 http1；MPV 层若复现需查 mpv 网络栈（未复现） | 👀 观察 |
| 18 | DS音乐等音乐源点歌整页红屏/白屏 | 源 play 接口对 song_ 复合标识（`song_xxx\$歌手\$封面`）返回原标识，壳子当网页嗅探，`Uri.parse` 在 initState mount 抛 Missing scheme | SniffRunner 入口拒绝非 http 标识 + loadRequest try-catch；源端解析缺失则提示失败（属源能力） | ✅ 已修（模拟器复现+验证） |
| 19 | T4 请求参数不规范：分类用 ac=category、播放带多余 ac=play、无 action 能力 | 未严格对齐 drpyS `api.js` 分发约定 | 分类 ac=list；播放仅 `play+flag` 不带 ac；补 `T4Client.action()`（ac+action+value） | ✅ 已修（对齐 drpy-node api.js） |
| 20 | `ac=play` 直链返回 `novel://{"title":..,"content":..}`（标杆源：阅读助手[书]） | 小说章节正文一次性内联在 url 字段；DrPlayer 对 decodeURIComponent 两处不一致 | `PlayType.novel` + resolver 出口 `_retagCustomScheme` 识别；载荷「先直接 jsonDecode、失败 Uri.decodeFull 再 decode」宽松序（`play_resolver.dart` parseNovelPayload）；翻章=取下一集再 play | ✅ 已修（单测 play_resolver_test，[READER-DESIGN.md](reader/READER-DESIGN.md)） |
| 21 | `ac=play` 直链返回 `pics://url1&&url2&&...`（标杆源：漫画大全[画]） | 整话图片 && 拼接一次性下发，无分页接口 | `PlayType.pics` 同上识别；split('&&') 逐张过 `parseT4PicUrl` 并合并 play headers（单图优先）（`play_resolver.dart` parsePicsPayload）；风险：图片 URL 自身含 && 会解析错位——极低概率，撞到先补本表再处理 | ✅ 已修（单测 play_resolver_test，[READER-DESIGN.md](reader/READER-DESIGN.md)） |
| 22 | `vod_tag` 含 `folder` 的条目（文件管理器式源，列表即目录树） | folder 的 vod_id 直接当分类 id 发标准 `ac=list & t=<vod_id>`，「下一层」由源端 category 实现负责；vd_tag 判定宽松 includes（兼容 'folder xxx' 附加词）；DrPlayer 搜索页 `type_name==='folder'` 双轨判定是已知坑，本仓统一 vod_tag | `T4Vod.isFolder`（t4.dart，isAction 全等在前）+ `openVod` 三态分发（`lib/pages/common/vod_entry.dart`，5 处列表入口收敛）+ `/folder` 目录页（嵌套 push 逐层独立 controller tag 隔离，depth 30 层软上限，push 必须 `preventDuplicates: false`）+ vod_card 无图占位文件图标映射（`lib/utils/file_icon.dart`） | ✅ 已修（单测 folder_test/file_icon_test，[FOLDER-DESIGN.md](t4/FOLDER-DESIGN.md)） |
| 23 | 源配置 `mergeList: 1`（标杆源：贝乐虎[儿]，顶层与 more.mergeList 双写法），列表条目 = 单视频，detail 仅回一集 | 儿歌/短视频类源按「一条目一视频」组织，无传统多集详情 | 详情页整分类并表单线路「合并播放」选集：点播页透传 tid → `buildMergedLine` + playEpisode 前置 `detail(vodId)` 取真实播放地址（mergedPlayTarget 只挑行选集，直链/嗅探/解析/push 链路原样复用 PlayResolver）；历史 mergeVodId/mergeTid 恢复；护栏 20 页/500 条（[MERGE-LIST-DESIGN.md](t4/MERGE-LIST-DESIGN.md)） | ✅ 已实施（单测 t4_model_test merge 组 7 例；真机验收待做） |
| 24 | 音乐源（标杆源：DS音乐[听]，`类型`=听）`ac=play` 产物为 php 中转直链（`kg.php?type=mp3&id=..`/多画质 url 数组）且挂第三方歌词 lrc；中转端点可用性随第三方服务波动（验收期间 haitangw.cc/175.27.166.236 双双 404/JSON error） | 直链 URL 无音频后缀 → 后缀白名单（[MUSIC-PLAYER-DESIGN.md](music/MUSIC-PLAYER-DESIGN.md) §六）整类漏判；Exo 渐进流推断解析 JSON/404 页面必 Source error | 音乐分流判定补 `_isMusicSite`（`类型`∈{音乐,听,听书} / 源名 [听] 标签）免后缀门禁直接进音乐队列（非音乐源仍严格白名单防影视误分流）；php 中转轨道 `audioExt=''` 不可收藏（判定链契约不动）；播放失败置灰跳过 + 连续失败整轮护栏停止（`MusicController._onLoadError`） | ✅ 已实施（模拟器验收通过；第三方接口恢复后整季播放自然可用） |
| 25 | 音乐源 `ac=play` 直链 url/urls 带 **`music://` 前缀**（音乐直链显式声明，类比 `novel://`/`pics://`；单直链与多画质数组项均可出现，常用于无后缀 php 中转/签名直链） | 后缀白名单判不出无后缀音频；不剥离则 Exo 把 `music://` 当普通 url 装载必炸 | resolver 直链分支自动剥离（`_stripMusicScheme`：单链与数组项逐个剥，`music://` 后为普通直链）+ `T4PlayResult.musicHint` 显式音频标记随产物（含 applyProxy/多画质）——`DetailController._tryMusicTakeover` 与 `MusicController._resolvePending` 两处判定 musicHint 免后缀门禁（无后缀也走音乐播放器）；直链旁挂件（lrc/pic）同轮已接 | ✅ 已实施（单测 play_resolver_test music_scheme 组 4 例 + lazy lrc/pic 组 3 例；待真源真机回归） |
| 26 | 详情 actor/director/content 字段带 **cr 跳转链接**（FongMi CLICKER 约定）：`[a=cr:值/]显示正文[/a]`，值三形态——① JSON 对象/数组，**键名 `type_id`/`type_name` 为主、`id`/`name` 为别名**（对齐 FongMi Class bean 的 @SerializedName(value, alternate)，优酷等 TVBox 标准源用 type_id；数组时正文按 `/` 分词条与元素一一对应）；② 纯分类入口 id（相对源 host 路径/绝对 URL/分类号），整值当跳转目标；③ `{`/`[` 开头但解析失败 = 坏 JSON 残片 | 不解析则整串标记原文直接显示；标准 `ac=list&t=` 通道吃不了路径型 id。**坑：首版只认自造 `{"id","name"}` 键名，优酷 type_id 形态整块退原始文本（真源实锤 2026-09-29 已修）** | 解析纯逻辑 `lib/utils/clicker_text.dart`（坏数据退纯文本）+ 词条富文本渲染（`detail_page.dart` `_VodMeta`/`_ExpandableText`，信息弹窗剥标记）+ `T4Client.customList`（绝对 URL 直用/相对拼 `_apiOrigin()`，query 保留追加 pg）+ cr 分类页 `pages/category/`（全量数组作 tab、点击词条选中对应项；详情→off→分类页，返回链不回穿旧详情） | ✅ 已实施（单测 clicker_text_test 12 例；优酷真源数据离线验证过，真机复验待做） |
| 27 | 列表条目 **`vod_id` 带 `msearch:` 前缀**（TVBox 源生态约定，常见于网盘/关键词推荐源）：条目本质是搜索关键词入口，不是影片 | 当普通条目进详情必 404/空详情（源端无此 id 的 detail 数据） | 点击分发第四态：`T4Vod.isMsearch`/`msearchKeyword`（词 = vod_name 优先、前缀后携带词兜底，皆空退详情路径，`t4.dart`）+ `openVod` 拦截跳全局搜索（`vod_entry.dart`，`Routes.search` arguments 预填 → `search_page` `_submit`，与手动输入点搜索同一条路——只搜默认源/聚合等设置由搜索页既有逻辑消化；`preventDuplicates: false` 兼容搜索结果页内再点 msearch 条目） | ✅ 已实施（单测 t4_model_test msearch 组 3 例；真机验收待做） |
| 28 | 源封面 **`data:image/*;base64` 内嵌**（密文图床源内解密后内嵌，九档 88KB~3.5MB 实测；标杆源：野果短剧4）全部破图标，同源羊壳/PeekPro 正常 | 图片链路只走「URL→下载→磁盘缓存」，data: URI 被当普通 url 发下载必失败；壳能力差异非源 bug（2026-10-07 实测结论） | `T4ImageCache` 共享层双入口支持：`fetchFile`（卡片/封面/音乐封面）解码→原子落盘复用 FileImage 稳定路径链路；`fetch`（漫画/看图器）解码进内存 LRU；解不开/非 base64 形态毒化不再重试（`image_cache.dart` decodeDataUri） | ✅ 已修（单测 image_cache_policy_test data 组） |
| 29 | **Web 源（type=3 html 分支）加载/运行环境差异**（docs/web/WEB-SOURCE-DESIGN.md，2026-10-11 实施）：①模拟器 FUSE（雷电 Android 9/tv34 AVD）对 adb/root 通道预建的 `/storage/emulated/0/dsplayer/…` 目录给 app 报 listSync/mkdir **errno 13**（run-as 同 uid 却可读——FUSE 按 app 授权与挂载命名空间判，真机小米无感）；②标杆源把自拼 DASH MPD 以 `data:application/dash+xml;base64,…` 直接当播放 URL，Exo/MPV 对无后缀 data: URI 内容推断不可靠 | ①app 身份建目录 + data: 缓存回落私有外部目录；②播放链统一改写 | ①`WebSourceStore.ensureLocalDir`（app 身份 mkdir，sync 前调）+ `WebDataCache.dirPath` 失败回落 `/storage/emulated/0/Android/data/<pkg>/files/.cache/web`（仍在 fileProxyRoot 放行根内，决策缓存）；②`resolveWebSentinel` 出口 data: → 解码落盘 .mpd 网关分发（web_resolvers.dart，§14.4） | ✅ 已修（tv34 播放链全绿实证；tv34/雷电为模拟器——真机 FUSE 口径以小米复验为准） |
| 30 | **fm 全量兼容批次四坑**（docs/web/WEB-FM-FULL-COMPAT-DESIGN.md，2026-10-14 实施）：①`fm.play(uri,title)` 直链与 `pan.play({type:'http',url})` 必抛「无播放数据」——`_normalizePlaySpec` 产出 `url` 键但 `_openVodSpec` 从不消费（只认 lines/episodes/vod_play_url），P0 验收 #5「http 直链起播」被卡；②日夜切换后 `--ds-dark`/`--ds-theme-primary` 恒旧值——`dstheme` 事件只合并 ENV.theme 未重跑 `applyCss`，且事件 payload 未带 primary（夜场提亮值）；③`file://` 源入口用 `/sdcard/...` 形态被网关 403 → chrome-error（`fileProxyRoot=/storage/emulated/0/`，必须真实路径）；④自动化取证：`webeval` 打 `WebHostController.lastController`（多 pane 并存时可能指向非目标 pane）、UiActions `'web'` scope 同名 id 先注册者优先——自验/取证应以**页面 console → logcat [WEB/page]** 为主通道 | ①②共享层漏消费/漏重算；③网关放行根语义；④多 pane 同名注册 | ①`buildSpecPlayUrl` 四形态纯函数（url 单集 `name$url` 补齐，web_bridge.dart）；②`__dsDispatch` dstheme 分支补 `applyCss()`（web_ds_js.dart）+ `_syncThemeEvent` payload 补 primary（web_pane.dart，注意 fork Theme.of）；③自验页/本地源入口一律 `/storage/emulated/0/...`；④自动化改 console 取证 + 页面自治 `#t5` 驱动 | ✅ 已修（真机自验页 28PASS/0FAIL/1SKIP + GM 探针 8/8 + stat·ctrl 往返 + 节流实证；新增单测 61 例） |
| 31 | **cat 源（`lang: 'cat'`/drpy-node catvod 生态）执行差异**（docs/plugin/QJS-PLUGIN-DESIGN.md §5.4，2026-10-15 真机取证）：①源 `class Spider extends BaseSpider` 求值抛 ReferenceError（宿主没注入 drpy-node 的 `BaseSpider` 全局）→ 主模块导出落空 → 检测页报「爬虫未在全局对象上导出 J…」；②`assets://` 未命中 catLib 时被拼成 `http://host/cat/assets://js/lib/mod.js`（无效 URL → 404 → 空模块 → 「Could not find export …」误导报错）；③`init(cfg)` 收不到 cfg（`cfg.ext` 恒 undefined，ext 是 alias 形态的 gzip+base64 串+`../json/<file>` 服务端相对路径，drpy-node 会解压并拼 jsonUrl）→ alist 类源静默空数据 | ①drpy-node `libs_drpy/drpyInject.js` 的全局类/工具是 cat 源公共底座，宿主缺等价注入；②协议说明符是绝对引用，解析失败不该回落 base 拼接；③ext 预处理在 drpy-node 服务端完成，客户端执行时须复刻 | ①cat 判定扩三信号（`__jsEvalReturn`/`BaseSpider`/`lang: 'cat'`）+ 新增 `cat_runtime_globals.dart`（BaseSpider/fetch/log/print/md5X）经 `_ensureCatGlobals` 注入；②`isProtocolModuleSpec` 三模块解析入口统一短路 + `hintMissingAssetModule` 可操作提示；③`JsSpider.decodeCatExt`（`H4sI` gzip 解压 + `../json` 拼 `<api origin>/json/…`） | ✅ 已修（单测 cat_source_test 14 例 + K60U 复现链路改前/改后对照：甜圈短剧「未导出」根因实锤、Alist 模块解析在装有 catLib 的机上正常；**真机复验待做**） |
| 32 | 部分 jar 源播放 403（源站需 Referer/UA 才放行） | #6 只覆盖 Map 与 JSON 字符串两种 header 形态；个别 jar 蜘蛛把 header 经辅助方法拼成非 JSON 的「Key: Value」逐行字符串，`_parseStringMap` 整段静默丢弃且无日志（2026-12-02 播放诊断 G2；凡人线帝皇影视同病型，其 JSON 串形态在本壳已被 #6 兜住） | `_parseStringMap` 增行式兜底解析（逐行拆 K:V）＋JSON 串先 trim 再判 `{`＋拆不出记 LogBus W 级日志（`play_resolver.dart`） | ✅ 已修（契约测试 test/arch3/play_bridge_contract_test G2 组 3 例；本机无工具链未真跑，待 CI/真机验） |
| 33 | 详情「该影片没有可播放的线路」 | 蜘蛛只回 `vod_play_url`、不回 `vod_play_from`，`_parseLines` 要求两者同时非空，线路恒空（2026-12-02 播放诊断 G3） | play_from 缺失时按 play_url 组数合成线路名（单组「默认线路」、多组「线路N」）（`t4.dart`） | ✅ 已修（契约测试 G3 例；待 CI/真机验） |
| 34 | 播放器空转到超时（假直链） | playerContent 未给 url 且无 parse/jx/js 时，状态机尾部兜底把请求 playUrl（集 id/页址）当媒体直链交给播放器（2026-12-02 播放诊断 G6） | url 空且 playUrl 非媒体后缀时明确抛 FormatException 失败（resolve 出口记日志）；playUrl 本身是媒体直链的合法形态保留兜底（`play_resolver.dart`） | ✅ 已修（契约测试 G6 组 2 例；待 CI/真机验） |
| 35 | 线路名/选集串成 `[a, b]` 垃圾串；出现点开必空的假线路 | `vod_play_from`/`vod_play_url` 为 List 形态时 fromJson 直接 toString；线路组缺失/全空仍生成零集线路（2026-12-02 播放诊断 G7） | fromJson 对两字段 List 按 `$$$` 拼回标准串；`_parseLines` 零集线路不展示（`t4.dart`） | ✅ 已修（契约测试 G7 组 2 例；待 CI/真机验） |
| 36 | 直链探针无 UA 被部分 CDN 403 误杀；GET 复核整包拉取浪费流量 | `probeStream` 发包不带 User-Agent、GET 不带 Range（2026-12-02 火蚁口径对齐 A3） | HEAD/GET 均带 `BrowserUa.platform`，GET 另带 `Range: bytes=0-2047`；判定语义（HEAD 404 必须 GET 复核等）不变（`play_resolver.dart`） | ✅ 已修（待 CI/真机验） |
| 37 | 番茄听书原生专辑（真人演播）点集弹「暂不支持该链接」 | 章节音源是 CENC 加密流（`AudioSource.keyHex` 非空），`FanqieSpiderClient.playRaw` 无密钥通道只能回 null；resolver 对 null 的兜底把章节令牌 `bookId:itemId` 当 direct 直链，宿主嗅探分支嗅探失败后经 `push://` 兜底、无 push_agent 抛出默认文案被映射成「暂不支持该链接」（2026-12-02 真机实锤《官场之权力争锋》1138 章全灭） | 全链开 keyHex 通道：play 产物带 `key_hex` → `T4PlayResult.keyHex` → `MusicTrack.keyHex` → 音乐核按轨选引擎（加密轨走 MPV 核 `Media(extras:{demuxer-lavf-o: decryption_key=…})`，与短剧会话同法）；playRaw 音频 url 为空改抛中文 ApiException，不再回 null 让令牌冒充直链（`fanqie_engine_client.dart`、`play_resolver.dart`、`t4.dart`、`music_track.dart`、`music_core.dart`） | ✅ 已修（契约测试 fanqie_audio_contract；真机听书起播待验） |
| 38 | XBPQ 声明式规则无原生引擎（只能译入 py/drpy3/海阔，译失真且无执行面） | 壳内只有 XBPQ 识别（源种检测）与翻译入口，没有按 XBPQ 字段表/锚语义原生解释执行的引擎（内核对齐清单 J6） | 自写原生引擎 `services/xbpq/`：锚提取原语（`前锚&&后锚`、`*` 通配、`[替换:旧>>新]`、块切分三形态）＋规则模型（分类两写法/筛选/搜索三路/详情/播放字段全表）＋执行客户端（分类占位符 `{cateId}/{catePg}`+筛选同名占位符、MacCMS 固定搜索式、详情取页、线路/集表双模式、播放直链与 parse=1 嗅探分流）；`XbpqStore` 落账登记为一类站点（视频区、xbpqSiteKeys 独立键集），`T4Client` 六方法分发，intake 嗅探「分类url」锚键直导。边界如实：规则带「页面解密」扩展（壳子私有加密页构造）不在标准覆盖内——导入回执带警告、执行按锚诚实取数；MacCMS 纯 API 站详情走协议定式 ac=detail&ids=（分类url 为 provide/vod 模板且链接为裸数字 id 时） | ✅ 已修（本机 Dart 验证台对光速 API 真站全链实拉：分类/搜索/详情 25 集/播放 m3u8 地址全通；契约测试 xbpq_engine_contract + 引擎单测 xbpq_engine_test；真机待验） |

## 三、已知不可用/不实现

- 源自带 JS 二次加密 payload（`js` 字段自执行类）——不实现任意 JS 执行，明确报「该源需解析器，暂不支持」。
- ~~小说（`novel://`）、漫画（`pics://`）阅读模式~~——已实装（[READER-DESIGN.md](reader/READER-DESIGN.md)，见上表 #20/#21）。

## 四、维护规则

1. 新源实测出问题：本表加行（编号顺延）→ 定根因 → 若是共性差异，修在**共享层**
   （t4_client/t4 模型/play_resolver），禁止只在调用点打补丁。
2. 修复必须带回归证据：`flutter test`（协议层单测进 `test/t4_model_test.dart`）+
   该源手测结论一句话记入「处置」列。
3. 每次发版前过一遍本表「待办」列，确认无 P0 级未修项（见 [RELEASE.md](RELEASE.md)）。
