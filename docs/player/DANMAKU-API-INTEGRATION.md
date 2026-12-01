# 弹幕服务（danmu_api）接入开发文档

> 状态：背景资料 ｜ 最后更新：2026-09-20 ｜ 关联代码：lib/services/t4/danmaku_match_service.dart

> **本仓定位**：这是**外部参考实现**的接入文档（作者为 fongmi 系壳子开发者，
> 服务端为 LogVar `danmu_api`，2026-09-20 在 `:9321` 实测）。它与
> [DANMAKU-DESIGN.md](DANMAKU-DESIGN.md)（我们自己的实现）是**两条互补通路**：
> 前者教「如何对接一个外部弹幕聚合服务」——按剧名跨平台搜源取弹幕；后者是
> 「源自带 danmaku 字段」的解析渲染链路。**对照结论见文末附录**（本仓现有
> 实现与该文档的差距清单，2026-09-21 核对）。
>
> 服务端已作为插件上架市场（条目 `danmu-api`，见 PLUGIN-MARKET-DESIGN §十四），
> 默认接口地址已指向 `http://127.0.0.1:9321/87654321`。
>
> **接口多配置（2026-09-21）**：设置 → 播放器 → 弹幕接口支持添加多个
> dandanplay 兼容端点并随用户切换（radio 即点即切，对齐点播接口配置交互）。
> 存储 `danmakuApiList`（`[{name,url}]`）+ `danmakuApiActive`；`danmakuApiBase`
> getter 语义 = 返回当前启用项，匹配服务与自动化消费点零改动。

---

> 目标：给自己的影视壳子（Android，fongmi 系同门）接入本地弹幕服务，实现「播什么就有什么弹幕」。
> 服务端：**LogVar danmu_api**（单文件 Node 服务，跑在手机内）
> 本文所写契约与坑，均在 `http://192.0.2.30:9321` 上**实测验证过**（2026-09-20）。

---

## 一、角色分工（先搞清楚谁干什么）

| 角色 | 干什么 | 不干什么 |
|:--|:--|:--|
| **弹幕服务**（192.0.2.30:9321） | 影片名匹配、跨平台搜源（腾讯/爱奇艺/优酷/B站/芒果…）、聚合取弹幕、统一成 B站 XML、缓存 | 不认识你的播放器 |
| **壳子**（你自己写的） | 提供剧名+集名 → 拿候选 → 拉 XML → 解析 → 喂给播放器渲染 + 同步进度 | 不做匹配、不抓多平台 |

壳子侧代码量很小：**搜索 1 个请求 + 下载 1 个请求 + 解析 + 上屏**。核心复杂度全在「跟播放器同步」和「别让弹幕拖垮播放」。

```
┌─────────┐   ①POST name/episode    ┌──────────────┐
│  壳子   │ ──────────────────────► │  danmu_api   │  匹配+聚合+缓存
│         │ ◄────────────────────── │  :9321       │
│         │   ②[{name,url},...]     └──────────────┘
│         │   ③GET url → XML
│         │ ◄───────────────────────────────┘
│         │   ④解析 → 弹幕对象 → DanmakuView
└─────────┘
```

---

## 二、服务契约（3 个端点，全部实测）

### 2.1 搜索（主入口）

```
POST http://192.0.2.30:9321/938944/danmaku
Content-Type: application/x-www-form-urlencoded

name=<剧名>&episode=<集名>
```

响应（JSON 数组，已按集过滤）：

```json
[
  {"name":"凡人修仙传(2025)【电视剧】from 360 - 【youku】 第1集",
   "url":"http://192.0.2.30:9321/938944/api/v2/comment/23953?format=xml"},
  {"name":"凡人修仙传(2020)【动漫】from 360 - 【bilibili1】 第191集",
   "url":"http://192.0.2.30:9321/938944/api/v2/comment/23952?format=xml"}
]
```

要点：
- `name` 是给人看的（含来源、平台、集名），`url` 才是要拉的地址
- **`episode` 必须传**：只传 name → 返回 `[]`（实测）
- 首次搜索要跨源聚合，**冷启动可到 20 秒**；缓存热后 **0.02 秒**

### 2.2 拉弹幕

```
GET  <候选里的 url>
```

响应：**B站标准 XML**（实测 1.7 MB / 17944 条 / `Content-Type: application/xml`）

```xml
<?xml version="1.0" ?>
<i>
  <d p="0.0,1,25,16777215,1751533608,0,0,09436035491">这时候玄骨上人已经出来了</d>
</i>
```

### 2.3 其他可用端点

| 用途 | 地址 |
|:--|:--|
| 搜索影片（弹弹play 兼容） | `GET /938944/api/v2/search/anime?keyword=xxx` |
| 按播放页 URL 取弹幕 | `GET /938944/api/v2/comment?url=<平台播放页>&format=xml` |
| FongMi 完整路由（等价简写） | `GET /938944/api/v2/fongmi/danmaku?name=&episode=` |
| 管理页（配置/缓存/日志/B站Cookie） | `GET /938944`（后台口令 `/yyff`） |
| 占位符写法 | `GET .../danmaku?name={name}&episode={episode}` |

---

## 三、壳子侧架构

建议拆 4 个类，职责单一：

| 类 | 职责 |
|:--|:--|
| `DanmakuSetting` | 配置读写（apiUrl / auto / show / 外观） |
| `DanmakuApi` | 发搜索请求、归一化候选 URL、顺序回退 |
| `DanmakuXmlParser` | XML → `List<DanmakuData>` |
| `DanmakuWidget` | 持有 DanmakuView，负责 prepare/start/pause/seek/release + 外观设置 |

数据流：
```
播放开始 → 取(剧名, 集名) → 缓存命中? ─是→ 上屏
                              │否
                              ▼
                       POST 搜索 → 候选取[0] → GET XML → parse → prepare → start
```

---

## 四、实现细节

### 4.1 配置项（SharedPreferences 或 TV 配置 JSON 的 `danmaku` 字段）

```java
public final class DanmakuSetting {
    private static final String K_URL  = "danmaku_api_url";   // http://192.0.2.30:9321/938944
    private static final String K_AUTO = "danmaku_auto";      // 自动匹配
    private static final String K_SHOW = "danmaku_show";      // 总开关
    private static final String K_LOAD = "danmaku_load";      // 允许加载

    public static String apiUrl() { return Prefers.getString(K_URL, ""); }
    public static boolean auto()  { return Prefers.getBoolean(K_AUTO, true); }
    public static boolean show()  { return Prefers.getBoolean(K_SHOW, true); }
    public static boolean load()  { return Prefers.getBoolean(K_LOAD, true); }

    /** 必须校验：http(s) + host 非空，非法直接当没配 */
    public static String validApiUrl() {
        String url = apiUrl().trim();
        Uri uri = Uri.parse(url);
        String scheme = uri.getScheme();
        boolean ok = ("http".equalsIgnoreCase(scheme) || "https".equalsIgnoreCase(scheme))
                   && !TextUtils.isEmpty(uri.getHost());
        return ok ? url : "";
    }

    public static boolean canSearch() {
        return load() && auto() && !TextUtils.isEmpty(validApiUrl());
    }
}
```

### 4.2 标题与集名（决定命中率的关键）

服务端是**拿 name 去各平台搜**，所以喂什么标题直接决定命中率：

- **剧名**：原始 `vod_name` 太脏（含 `【】`、`HD`、`更新至xx集`、年份）会搜不到 → 先清洗
- **集名**：优先 `vod_remarks` / 集数标题；没有就自己拼 `第N集`（**不能空**）
- **转简体**：服务端匹配吃简体，`Trans.t2s(false, s)`
- **回退链**：原始标题 → 清洗标题 → 再试；每个标题顺序请求，谁先有结果用谁

```java
// 清洗示例：去掉【】内容、年份、平台后缀、常见噪声词
static String cleanTitle(String raw) {
    if (raw == null) return "";
    String s = raw.replaceAll("[\\[【(（].*?[\\]】)）]", " ")   // 括号内容
                  .replaceAll("(20|19)\\d{2}", " ")          // 年份
                  .replaceAll("(?i)\\b(HD|BD|4K|更新至?\\d+集?|全集|国语|粤语)\\b", " ")
                  .replaceAll("[_\\-|/·]+", " ")
                  .replaceAll("\\s+", " ").trim();
    return s;
}
```

### 4.3 搜索请求（4 条规则必须齐全）

```java
public final class DanmakuApi {
    private static final String TAG = "danmaku";

    public static Call newCall(String name, String episode) {
        String url = DanmakuSetting.validApiUrl();
        if (TextUtils.isEmpty(url)) return null;

        name    = Trans.t2s(false, name);       // 繁 → 简
        episode = Trans.t2s(false, episode);
        try {
            // 规则1：URL 带占位符 → GET 直接替换（不再 POST）
            if (url.contains("{name}") || url.contains("{episode}")) {
                String u = url.replace("{name}", Uri.encode(name))
                              .replace("{episode}", Uri.encode(episode));
                return OkHttp.newCall(u, TAG);
            }

            // 规则2：路径只有一段且末段不是 danmaku → 自动补 /danmaku
            Uri uri = Uri.parse(url);
            List<String> seg = uri.getPathSegments();
            if (seg.isEmpty()) return null;
            if (seg.size() == 1 && !"danmaku".equalsIgnoreCase(seg.get(seg.size() - 1)))
                url = uri.buildUpon().appendPath("danmaku").build().toString();

            // 规则3：其余一律 POST 表单（服务端就认 name / episode）
            ArrayMap<String, String> p = new ArrayMap<>();
            p.put("name", name);
            p.put("episode", episode);
            return OkHttp.newCall(url, OkHttp.toBody(p));
        } catch (IllegalArgumentException e) {
            return null;
        }
    }

    /** 规则4：响应形状兼容 + 相对路径归一化 */
    public static List<Danmaku> arrayFrom(String body) {
        List<Danmaku> items = Danmaku.parse(body);       // 见 4.4
        String api = normalizeApi(DanmakuSetting.validApiUrl());
        for (Danmaku d : items) d.setUrl(fix(api, d.getUrl()));
        return items;
    }

    /** 顺序回退：标题列表逐个试，任一个有结果就用 */
    public static void searchFirst(List<String> titles, String episode, int i,
                                   Consumer<Danmaku> found, Runnable exhausted) {
        if (titles == null || i >= titles.size()) { if (exhausted != null) exhausted.run(); return; }
        Call call = newCall(titles.get(i), episode);
        if (call == null) { searchFirst(titles, episode, i + 1, found, exhausted); return; }
        call.enqueue(new Callback() {
            @Override public void onResponse(Call c, Response r) {
                try {
                    List<Danmaku> items = arrayFrom(r.body().string());
                    if (!items.isEmpty()) post(() -> found.accept(items.get(0)));
                    else searchFirst(titles, episode, i + 1, found, exhausted);
                } catch (Exception e) { searchFirst(titles, episode, i + 1, found, exhausted); }
            }
            @Override public void onFailure(Call c, IOException e) {
                searchFirst(titles, episode, i + 1, found, exhausted);
            }
        });
    }

    public static void cancel() { OkHttp.cancel(TAG); }
}
```

**URL 归一化注意**：不要用 `urljoin`/`URI.resolve` —— 自定义反代前缀（如 `https://gh-proxy.org/https://xxx`）里的 `//` 会被塌缩成 `/`。手动拼：

```java
static String fix(String api, String url) {
    if (TextUtils.isEmpty(url)) return "";
    if (url.startsWith("http://") || url.startsWith("https://")) return url;
    int i = api.lastIndexOf('/');
    String base = i > 0 ? api.substring(0, i) : api;
    return base + "/" + (url.startsWith("/") ? url.substring(1) : url);
}
```

### 4.4 候选响应解析（别写死数组）

服务端目前返回数组，但换版本/换实现可能变：

```java
public final class Danmaku {
    String name, url;

    public static List<Danmaku> parse(String body) {
        List<Danmaku> out = new ArrayList<>();
        if (TextUtils.isEmpty(body)) return out;
        try {
            JsonElement el = JsonParser.parseString(body.trim());
            collect(el, out);
        } catch (Exception e) { /* 整块不是 JSON */ }
        // 纯字符串（一行一个 URL）
        if (out.isEmpty() && body.trim().startsWith("http")) out.add(of(body.trim()));
        return out;
    }

    private static void collect(JsonElement el, List<Danmaku> out) {
        if (el == null || el.isJsonNull()) return;
        if (el.isJsonArray()) { for (JsonElement e : el.getAsJsonArray()) collect(e, out); return; }
        if (el.isJsonPrimitive()) {
            String s = el.getAsString();
            if (s.startsWith("{") || s.startsWith("[")) { try { collect(JsonParser.parseString(s), out); } catch (Exception ignored) {} }
            else if (s.startsWith("http")) out.add(of(s));
            return;
        }
        JsonObject o = el.getAsJsonObject();
        // 包一层的情况：data / list / result / results / items / danmakus
        for (String k : new String[]{"data", "list", "result", "results", "items", "danmakus", "danmaku"}) {
            if (o.has(k)) { int before = out.size(); collect(o.get(k), out); if (out.size() > before) return; }
        }
        String u = str(o, "url", "danmaku", "path", "link");
        if (!TextUtils.isEmpty(u)) { Danmaku d = of(u); d.name = str(o, "name", "title", "text"); out.add(d); }
    }
}
```

### 4.5 下载 + 解析 XML（核心）

B站 XML `<d p="...">text</d>` 的 `p` 字段（**逗号分隔 8 段**）：

| 序号 | 含义 | 处理 |
|:--:|:--|:--|
| 0 | 出现时间（**秒**，可带小数） | `×1000` → 毫秒 |
| 1 | 模式 | 1 滚动 / 4 底部 / 5 顶部 / 6 逆向 / 7 精准 |
| 2 | 字号（25 = 标准） | `× (density - 0.6f)` |
| 3 | 颜色（十进制 RGB） | `Long.parseLong` 后掩码 `0xFFFFFFFFL` |
| 4 | 发送时间戳 | 一般不用 |
| 5 | 弹幕池 | 0 普通 / 1 字幕 / 2 特殊 |
| 6 | 发送者 uid | 不用 |
| 7 | 行号（dmid） | 可作唯一键去重 |

```java
public final class DanmakuXmlParser {
    private static final Pattern D_TAG =
        Pattern.compile("<d\\s+p=\"([^\"]*)\"[^>]*>(.*?)</d>", Pattern.DOTALL);

    public static List<DanmakuData> parse(String xml, float density) {
        List<DanmakuData> list = new ArrayList<>();
        if (TextUtils.isEmpty(xml)) return list;
        Matcher m = D_TAG.matcher(xml);
        while (m.find()) {
            try {
                String[] p = m.group(1).split(",");
                if (p.length < 4) continue;                 // 字段不全 → 丢
                DanmakuData d = new DanmakuData();
                d.time  = (long) (Float.parseFloat(p[0].trim()) * 1000);   // ★ 秒 → 毫秒
                d.mode  = Integer.parseInt(p[1].trim());
                d.size  = Float.parseFloat(p[2].trim()) * (density - 0.6f);
                d.color = (int) ((0x00000000FF000000L | Long.parseLong(p[3].trim())) & 0xFFFFFFFFL);
                d.text  = unescape(m.group(2));
                if (!TextUtils.isEmpty(d.text)) list.add(d);
            } catch (Exception ignored) { /* 单条坏不影响整体 */ }
        }
        Collections.sort(list, (a, b) -> Long.compare(a.time, b.time));  // DFM 要求按时间升序
        return list;
    }

    static String unescape(String s) {
        return s.replace("&amp;", "&").replace("&quot;", "\"")
                .replace("&gt;", ">").replace("&lt;", "<")
                .replace("&#39;", "'").replace("&apos;", "'");
    }
}

class DanmakuData { public long time; public int mode, color; public float size; public String text; }
```

### 4.6 上屏（两条路，任选一条）

#### 方案 A：DanmakuFlameMaster（DFM，通用可控，推荐）

依赖：`com.github.ctiao:DanmakuFlameMaster:0.9.25`

```java
public final class DanmakuWidget {
    private DanmakuView view;
    private final Context ctx;

    public DanmakuWidget(Context ctx) {
        this.ctx = ctx;
        view = new DanmakuView(ctx);
        view.enableDanmakuDrawingCache(true);
        view.getConfig().setMaxVisibleSizeInScreen(0.5f);   // 显示区域占比
    }
    public View view() { return view; }

    public void load(List<DanmakuData> list) {
        BaseDanmakuParser parser = new BaseDanmakuParser() {
            @Override protected IDanmakus parse() {
                Danmakus ds = new Danmakus();
                for (DanmakuData d : list) {
                    BaseDanmaku b = DanmakuFactory.createDanmaku(mapType(d.mode), ctx);
                    if (b == null) continue;
                    b.setTime(d.time);
                    b.text        = d.text;
                    b.textSize    = d.size;
                    b.textColor   = d.color;
                    b.textShadowColor = (d.color <= Color.BLACK) ? Color.WHITE : Color.BLACK;
                    b.priority    = 0;
                    ds.addItem(b);
                }
                return ds;
            }
        };
        view.prepare(parser);
        view.show();
    }

    /** 壳子模式 → DFM 类型 */
    private static int mapType(int mode) {
        switch (mode) {
            case 4: return BaseDanmaku.TYPE_FIX_BOTTOM;
            case 5: return BaseDanmaku.TYPE_FIX_TOP;
            case 6: return BaseDanmaku.TYPE_SCROLL_LR;   // 逆向
            default: return BaseDanmaku.TYPE_SCROLL_RL;  // 1 / 7
        }
    }

    public void start(long posMs)     { view.start(posMs); }
    public void pause()               { view.pause(); }
    public void resume()              { view.resume(); }
    public void seekTo(long posMs)    { view.seekTo(posMs); }
    public void show(boolean show)    { view.setVisibility(show ? View.VISIBLE : View.INVISIBLE); }
    public void textScale(float s)    { view.getConfig().setTextScale(s); }
    public void alpha(float a)        { view.setAlpha(a); }
    public void speed(float f)        { view.getConfig().setScrollSpeedFactor(f); }
    public void clear()               { view.clear(); }
    public void release()             { view.release(); view = null; }
}
```

#### 方案 B：media3 的 danmaku 扩展（省事）

fongmi 系用的是 `androidx.media3.ui.danmaku.*`，它把「下载 + 解析 + 上屏」打包好了：

```java
DanmakuView view = ...;                                   // 来自该扩展
view.setOkHttpClient(OkHttp.player());
view.setConfig(new DanmakuConfig.Builder()...build());
view.setEnabled(true);
view.setDataSource(Uri.parse("http://192.0.2.30:9321/938944/api/v2/comment/23953?format=xml"));
// 内部自动下载 + 解析 + 跟播放器同步；监听器：
view.setListener(new DanmakuController.Listener() {
    public void onLoadCompleted(Uri uri, int count) { /* count 条已加载 */ }
    public void onLoadError(Uri uri, IOException e) { /* 静默 */ }
});
```

优点：代码极少；缺点：定制项少、依赖该扩展库。

### 4.7 跟播放器同步（不做这步弹幕必漂移）

```java
player.addListener(new Player.Listener() {
    @Override public void onPlaybackStateChanged(int state) {
        if (state == Player.STATE_READY) widget.start(player.getCurrentPosition());
    }
    @Override public void onIsPlayingChanged(boolean playing) {
        if (playing) widget.resume(); else widget.pause();
    }
});

// seek 之后必须补一句（漏了弹幕就还停在老位置）
player.seekTo(pos);
widget.seekTo(pos);
```

退出播放页 / 切集解绑时：

```java
widget.release();          // DFM 必须 release，否则内存泄漏
DanmakuApi.cancel();       // 取消还在飞的搜索请求
```

### 4.8 弹幕可调项（建议做到设置页）

| 项 | 说明 | DFM 对应 |
|:--|:--|:--|
| 总开关 | 显示/隐藏 | `setVisibility` |
| 透明度 | 0~1 | `setAlpha` |
| 字号缩放 | 0.5~2.0 | `getConfig().setTextScale` |
| 显示区域 | 屏高占比 | `setMaxVisibleSizeInScreen` / `setDanmakuMargin` |
| 滚动速度 | 慢/中/快 | `setScrollSpeedFactor` |
| 时间偏移 | ±几秒（弹幕对不上时校准） | 解析时统一 `time += offset` |
| 按类型开关 | 滚动/顶部/底部/逆向 | 解析后按 `mode` 过滤 |
| 最大同屏数 | 防卡 | `setMaximumVisibleSizeInScreen` / 自行限流 |

### 4.9 手动搜索（可选但建议做）

服务端有多候选（不同平台/不同版本），给用户一个列表对话框：

```
⋮ 弹幕 → 「搜索弹幕」→ 输入剧名+集名 → 列表显示 item.name → 点选 → 拉该 url
```

顺带好处：自动匹配失败、或匹配到错版本时，用户能手动纠正。

---

## 五、集成清单（Checklist）

- [ ] `AndroidManifest.xml`：`android:usesCleartextTraffic="true"`（或 networkSecurityConfig）——**http 明文必配**
- [ ] 叠加层用 `FrameLayout`，把 DanmakuView 放播放器 View 之上
- [ ] 播放器若用 `SurfaceView`：改用 `TextureView`，或 `setZOrderMediaOverlay(false)`
- [ ] 播放开始 → 取剧名+集名 → `canSearch()` → 缓存查 → 搜索 → 拉 XML → parse → load → start
- [ ] 缓存 key = `siteKey + vodId + 集名`（切集要重新搜）
- [ ] 切集 / 换源 / 换线路 → 重新走一遍流程
- [ ] 退出播放 → `release()` + `cancel()`
- [ ] 全流程异常吞掉，**绝不弹错、绝不阻塞播放**
- [ ] 设置页：接口地址 + 总开关 + 自动匹配 + 外观项

---

## 六、坑清单（实测踩过）

| # | 坑 | 现象 | 处理 |
|:--:|:--|:--|:--|
| 1 | `episode` 为空 | 返回 `[]`，永远无弹幕 | 必传集名，没有就拼「第N集」 |
| 2 | 明文 HTTP | Android 9+ 直接连不上 | `usesCleartextTraffic` / networkSecurityConfig |
| 3 | SurfaceView 遮挡 | 弹幕加载成功但看不见 | 换 TextureView 或调 Z 序 |
| 4 | 时间是秒 | 弹幕 1000 倍速飞过/全挤在 0 秒 | `p[0] × 1000` |
| 5 | 颜色未掩码 | 弹幕全黑/透明 | `& 0xFFFFFFFFL` |
| 6 | 字号未缩放 | 字太小/太大 | `× (density - 0.6f)` |
| 7 | 标题脏 | 搜不到任何候选 | 清洗 + 简体 + 回退链 |
| 8 | `urljoin` 塌缩 `//` | 自定义反代下 url 404 | 手动拼路径 |
| 9 | 超时设太短 | 冷启动 20s，5s 就判死 | 超时 ≥ 20s |
| 10 | 加载阻塞播放 | 打开片头卡住 | 全异步 + 失败静默 |
| 11 | seek 未同步 | 拖动后弹幕错位 | seek 后跟 `view.seekTo` |
| 12 | 未 release | 反复进出播放页内存泄漏 | 退出必 release |
| 13 | 未按时间排序 | DFM 渲染异常/丢弹幕 | 解析后 `sort by time` |
| 14 | 未去重 | 同一弹幕重复飞 | 用 `p[7]` 行号去重 |

---

## 七、自测方案

### 7.1 服务端连通性（壳子写之前先自测）

```bash
# 冷启动预热（第一次可能 20s）
curl -s -m 30 -X POST \
  -H "Content-Type: application/x-www-form-urlencoded" \
  --data-urlencode "name=凡人修仙传" --data-urlencode "episode=第1集" \
  http://192.0.2.30:9321/938944/danmaku | head -c 300

# 拉 XML（拿上面返回的 url）
curl -s -m 60 -o dm.xml -w "HTTP %{http_code} bytes=%{size_download}\n" \
  "http://192.0.2.30:9321/938944/api/v2/comment/23953?format=xml"
grep -c "<d " dm.xml        # 弹幕条数
```

实测基线：**HTTP 200 / 1.7 MB / 17944 条**。

### 7.2 壳子侧验收标准

1. 进播放 → 3~5 秒内弹幕出现（缓存热则 <1 秒）
2. 拖动进度条 → 弹幕跟随，不漂移
3. 暂停 → 弹幕停；继续 → 弹幕走
4. 关闭弹幕开关 → 立即隐藏，不占资源
5. 服务未启动（9321 不通）→ 播放**不受影响**，无报错弹窗
6. 反复进出播放页 10 次 → 无内存增长

### 7.3 常见故障速查

| 现象 | 排查 |
|:--|:--|
| 一直无弹幕 | ① 接口地址是否配了/带 `http://` ② cleartext 是否放开 ③ `episode` 是否空 ④ curl 手测服务通不通 |
| 有候选但无弹幕上屏 | ① 解析正则是否匹配（打印前 200 字符看 XML）② 时间是否 ×1000 ③ 是否已 start |
| 弹幕飞太快/太慢 | 时间单位、`setScrollSpeedFactor` |
| 弹幕位置整体偏 | 时间偏移设置（服务端 offset / 壳子端 ±秒） |
| 请求超时 | 冷启动慢，超时调大；检查手机与服务的网络（局域网/回环） |

---

## 八、附录

### 8.1 服务端地址怎么填

| 场景 | 填什么 |
|:--|:--|
| 服务在手机内（同机） | `http://127.0.0.1:9321/938944` |
| 服务在 NAS / 另一台机 | `http://<那台机IP>:9321/938944`（如 `192.0.2.31`） |

壳子会自动补 `/danmaku`，所以填到 token 为止即可；**两份服务选一个，别混用**（填哪个地址，XML 就来自哪个）。

### 8.2 mode 值参考

| mode | 类型 |
|:--:|:--|
| 1 | 滚动（右→左） |
| 4 | 底部固定 |
| 5 | 顶部固定 |
| 6 | 逆向滚动（左→右） |
| 7 | 精准定位（高级弹幕） |

### 8.3 弹幕池（p 第 6 段）

| 值 | 含义 |
|:--:|:--|
| 0 | 普通弹幕 |
| 1 | 字幕弹幕 |
| 2 | 特殊弹幕（一般建议过滤） |

---

*文档生成：2026-09-20 · 契约与实测数据来自 `http://192.0.2.30:9321/938944`*


---

## 附录：本仓现有实现的差距核对（2026-09-21）

> 本仓的「外部接口自动匹配」实现在 `lib/services/t4/danmaku_match_service.dart`
> （2026-09-19 落地）。下表逐条对照本文档的契约与坑清单。

### 走的是弹弹play 协议，不是本文档的 `/danmaku` 端点（最实质的差异）

| | 本仓现有实现 | 本文档（danmu_api 推荐用法） |
|---|---|---|
| 搜索 | `GET {base}/api/v2/search/episodes?anime=<标题>` | `POST {base}/danmaku`（表单 `name` + `episode`） |
| 拿弹幕 | 需两跳：先搜 episodeId，再 `GET /api/v2/comment/{id}?format=xml` | 一步：候选里直接带 XML URL |
| 匹配责任 | **壳子侧**：自己从 candidates 里挑（`pickBest`/`pickEpisode`） | **服务端侧**：danmu_api 已按 name+episode 匹配并跨平台聚合 |
| 集名 | 不传（只在本地候选里用集名挑） | **必传**（不传返回 `[]`） |

结论：**当前实现"能用"**——danmu_api 自称弹弹play 兼容（本文档 §2.3 也列出了
`/api/v2/search/anime`、`/api/v2/comment` 端点），所以两跳协议走得通；但**没用上
它的核心价值**（服务端匹配 + 跨平台聚合 + 缓存），壳子侧承担了本可下沉的匹配逻辑。

### 差距清单（按文档章节）

| # | 文档要求 | 本仓现状 | 影响 |
|:--:|:--|:--|:--|
| 1 | §4.2 **标题清洗**（去【】/年份/HD/更新至xx集）、繁简转换、多标题回退链 | ❌ 仅 `stripNameHtml` 剥 HTML 标签，**不清洗噪声、不做繁简、无回退链** | 命中率明显偏低（源侧标题普遍带 【】与季度信息） |
| 2 | §6-2 请求超时 ≥20s（冷启动 20s） | ⚠️ `timeout = 6s` | **冷启动必超时**（首次跨源聚合被误判失败，静默无弹幕） |
| 3 | §4.3 URL 归一化（候选返回相对路径时手动拼，**勿用 urljoin**——反代 `//` 会被塌缩） | ❌ 无（直接假定 URL 绝对） | 自定义反代前缀下 404（本仓默认本地直连，暂未暴露） |
| 4 | §4.4 响应形状容错（`data/list/result/items/danmakus` 包裹、纯字符串数组） | ⚠️ 仅认 `{animes:[...]}` 标准形 | 换实现/换版本即零候选 |
| 5 | §6-14 按 `p[7]`（dmid）**去重** | ❌ 无 | 同一弹幕重复飞（实测 danmu_api 聚合多源时更易出现） |
| 6 | §4.8 时间偏移校准（±秒） | ❌ 无此设置项 | 弹幕整体偏移时无法校准 |
| 7 | §4.9 手动搜索（候选列表点选） | ✅ **已实现**（弹幕列表面板 `switchDanmakuCandidate`） | — |
| 8 | §4.5 XML 解析（`p` 字段 8 段、秒→毫秒、颜色掩码、字号缩放） | ✅ 已实现（且更稳：`fontSizeScale` 按 size/25 归一后按屏缩放） | — |
| 9 | §4.5 解析后**按时间排序** | ✅ 已实现 | — |
| 10 | §6-10 全异步 + 失败静默、不阻塞播放 | ✅ 已实现（`_matchDanmakuAsync` 挂载后异步、异常吞掉） | — |
| 11 | §4.7 seek 后同步弹幕 | ✅ 已实现（`DanmakuViewController.seek`） | — |
| 12 | §6-12 退出 release、取消在飞请求 | ✅ `dispose` 释放；⚠️ 搜索请求无取消（`_get` 无 cancel 通道） | 切集后旧请求仍占资源（影响小） |
| 13 | §6-14 多候选**同类型不同版本**的区分 | ✅ `pickEpisode` 按集名挑 + UI 可切换 | — |

### 建议的补齐优先级

1. **超时提到 20s**（一行改动，直接决定冷启动能否成功）——**收益最高**
2. **标题清洗 + 繁简转换 + 回退链**（命中率的决定性因素，可复用文档 §4.2 的正则）
3. **`/danmaku` 端点支持**（若用户填的是 danmu_api：一步拿候选，省一跳且用上服务端匹配）
4. **dmid 去重**（聚合多源后重复更明显）
5. URL 归一化 / 响应形状容错 / 时间偏移（边缘场景，按需）

> 注：文档 §4.2 的清洗正则与 §4.3 的 `fix()` 拼接可直接移植（Java → Dart 几无差异）。
