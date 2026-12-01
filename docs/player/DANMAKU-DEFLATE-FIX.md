# 弹幕 deflate 压缩修复任务书（DANMAKU-DEFLATE-FIX）

> 状态：已实施 ｜ 最后更新：2026-09-15 ｜ 关联代码：lib/services/t4/danmaku_service.dart
> 2026-09-06 实锤：Dart `HttpClient` 只自动解 `gzip`，对 `Content-Encoding: deflate` **原样透出压缩字节**，
> 而弹幕下载层（`danmaku_service.dart`）对一切失败静默吞掉——B 站系弹幕在 DsPlayer 全部静默为空，无任何报错。
> 本文档记录证据链、源侧（drpy-node）已完成修复、以及 DsPlayer 侧待实施的最小修复方案。

## 一、证据链（全部实测，2026-09-06）

1. **代码层**：`lib/services/t4/danmaku_service.dart` 的 `_download` 用裸 `dart:io HttpClient`，
   不读 `Content-Encoding`、无解压；`load()` catch 吞掉一切返回空列表（`:33-35`）→ 静默失败。
2. **SDK 层**：Dart SDK `_http/http_impl.dart:615` 只有 `content-encoding == "gzip"` 才走解压分支，
   `deflate` 不匹配 → 压缩字节直接进应用层。
3. **B 站接口**：`api.bilibili.com/x/v1/dm/list.so?oid=<cid>` 带 `Accept-Encoding: gzip` 请求，
   仍返回 `Content-Encoding: deflate`，且是 **raw deflate**（无 zlib 包装头 `78 9c`）；
   解压后为标准 XML（本项目 `_parseXml` 本可解析）。
4. **失败路径**：压缩字节 → `utf8.decode(allowMalformed)` 出乱码 → 不以 `<`/`[`/`{` 开头 →
   误入 base64 分支 → `base64Decode` 抛 FormatException → 被吞 → 空弹幕、零日志。
5. **命中源**：drpy-node 的「哔哩影视[官]」「我的哔哩[官]」「哔哩收藏[官]」「荐片[优]」等
   把 `list.so` 直链写进 play 响应 `danmaku` 字段，由客户端直接拉取——这些源的弹幕必中 deflate。

## 二、源侧修复记录（drpy-node 仓库，已完成）

「瓜子[优]」源（加密源）play 响应写死 `danmaku: 'http://127.0.0.1:9978/proxy?do=diydanmu'`：

- `9978` 是 hipy/TVBox 旧壳默认端口，对任何 DsPlayer 客户端均不可达（远程网关下是服务端自己的 127.0.0.1；
  本地 drpy-node 主端口是 5757）；
- 旧版 proxy 协议 `/proxy?do=` 在当前 drpy-node 已改为 `/proxy/:module/*`（`controllers/api.js`），
  旧路径 404；按新路径请求返回 `proxy_rule not found`——该源未实现新协议；
- `diydanmu` 处理器在 drpy-node 当前版本、全 git 历史、本地各副本、hipy 版瓜子 py 源中**均不存在**，
  弹幕数据源已失传，无法恢复。

**处置**（已在 drpy-node `spider/js/瓜子[优].js` 实施，AES 解密→删除该行→重新加密回写，
drpy-node-coder CLI syntax/home 验证通过，play 响应已无 `danmaku` 键）：
删除死链 `danmaku` 字段。行为与修复前实际效果一致（本就是空弹幕），但不再发起必失败请求。

**恢复瓜子弹幕的正确路径**（需数据源，暂缺）：瓜子 app 私有弹幕接口未知；若日后拿到，
在源内实现 `proxy_rule`（新版协议参考 `spider/js/_qq.js`），danmaku URL 用沙箱 env 的
`proxyUrl`（自动跟随请求 host，勿再写死端口）拼 `do=diydanmu` 分发参数。

**已排查不动的源**：`动作测试新定标准版.js` 写死 `127.0.0.1:9978/` 是 WEBVIEW 动作演示（特定壳自调用），
非弹幕问题；B 站系源的 `list.so` 直链是合法弹幕 URL，问题在客户端（见下节），源侧不改。

## 三、DsPlayer 侧修复（待实施）

### 3.1 主修：`DanmakuService._download` 增加 deflate 解压（约 15 行）

`_download` 收完字节后按响应头分流（gzip 分支 SDK 已自动解，勿重复处理）：

```dart
static Future<String> _download(String url) async {
  final client = HttpClient();
  try {
    final req = await client.getUrl(Uri.parse(url));
    req.headers.set('user-agent', 'DsPlayer/0.1');
    final resp = await req.close();
    final encoding = resp.headers.value(HttpHeaders.contentEncodingHeader);
    final builder = BytesBuilder();
    await for (final chunk in resp) {
      builder.add(chunk);
      if (builder.length > maxBytes) {
        await resp.drain<void>().timeout(const Duration(seconds: 2));
        throw const _TooLarge();
      }
    }
    var bytes = builder.takeBytes();
    if (encoding == 'deflate') {
      bytes = _inflate(bytes); // 见下，失败抛异常走 load() 的静默路径
    }
    return utf8.decode(bytes, allowMalformed: true);
  } finally {
    client.close();
  }
}

/// deflate 双形态兜底：B 站实测是 raw deflate（windowBits 负值）；
/// 常规服务器可能是 zlib 包装。dart:io 自带，零新依赖。
static List<int> _inflate(List<int> bytes) {
  try {
    return ZLibCodec(windowBits: -15).decoder.convert(bytes); // raw
  } catch (_) {
    return ZLibCodec().decoder.convert(bytes); // zlib 包装
  }
}
```

坑位提醒：

- **raw deflate 必须用 `windowBits: -15`**——直接 `ZLibCodec().decoder` 对 B 站数据报
  `incorrect header check`，这是本修复最容易踩的二次坑。
- gzip 分支不要自己解：SDK 在 `autoUncompress=true`（默认）下已解压，重复解会炸。
- 解压失败让它抛异常走 `load()` 既有静默路径即可；但建议在 `load()` 的 catch 里加一行
  `debugPrint('[Danmaku] load failed: $e')`——「零日志静默」是本次排障最大的阻力，
  保留空表语义但留诊断线索（全部反馈走 logcat，参考 debug_automation 约定）。

### 3.2 防御性补齐（可选，同类洞）

`lib/http/init.dart:136` 的 `responseBytesDecoder` 只有 `'gzip'`/`'br'` 分支，deflate 落 `_` 原样返回——
T4 协议层当前无实际命中，但同一类洞。补一个 `'deflate'` 分支（同样 raw/zlib 双试）可一并堵上；
优先级低于 3.1。

### 3.3 明确不做

- `Accept-Encoding: identity` 方案无效：B 站无视该头照回 deflate（实测）。
- 不要在弹幕层引入 http2/dio 改造：dio 的 IOHttpClientAdapter 底层同是 `HttpClient`，行为一致，白折腾。

## 四、验收方法

1. 单测：构造 raw deflate 字节（`ZLibCodec(windowBits: -15).encoder.convert(utf8.encode(xml))`）
   喂 `DanmakuService.parse` 前的 `_inflate`，断言还原出 XML 并解析出条目（加入既有 danmaku 测试文件即可）。
2. 桌面全链路：本地 drpy-node（5757）跑「哔哩影视[官]」任一影片播放，确认弹幕非空
   （修复前必空）；日志无 `[Danmaku] load failed`。
3. 真机抽查：同上源播放 + `danmu` 开关，画面出现弹幕即闭环。
