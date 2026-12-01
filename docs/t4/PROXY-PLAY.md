# 代理播放设计（PROXY-PLAY）

> 状态：已实施 ｜ 最后更新：2026-09-15 ｜ 关联代码：lib/services/play_resolver.dart
> 目标：把直链播放请求经 drpyS 服务端的 `unified-proxy` 模板中转，
> 用于防盗链严格/需要统一 headers 的源。**用户已明确排后（P3）**，机制按本页实施。
> 设置项已备：`Pref.proxyPlayEnabled`（默认 false）、`Pref.proxyPlayTemplate`（默认模板见 storage_pref.dart）。

## 一、代理 URL 拼装

```
模板占位符（Pref.proxyPlayTemplate）：
  {host}        ← 源 api 的 origin（如 http://127.0.0.1:5757）
  {url_b64}     ← base64url(原始直链)
  {headers_b64} ← base64url(JSON.stringify(headers))   // 无 headers 时 base64url("{}")
  {type}        ← 按直链扩展名猜：m3u8/mp4/other（含 .m3u8 → m3u8）
示例产出：
  http://127.0.0.1:5757/unified-proxy/proxy?form=base64&auth=drpys&url=<b64url>&headers=<b64h>&type=m3u8
```

- base64 用 **url-safe**（`base64UrlEncode`，drpyS unified-proxy 要求）。
- 模板里没有的占位符不拼；模板可整体替换为用户自建代理（格式自定，占位符协议同上）。

## 二、实施位置（一处收口）

- `lib/services/play_resolver.dart` 输出 `T4PlayResult` 后、
  `detail_page._startPlay` 前收口——放 `PlayResolver.applyProxy(result, siteApiOrigin)`：
  `Pref.proxyPlayEnabled` 为 false 直接原样返回；否则仅对 `type == direct && http(s) url` 生效。
- **嗅探结果同样过 applyProxy**（detail_page 嗅探成功分支里调用，统一从 resolver 出）。
- 代理后 headers 不再注入播放器（代理服务端承担），`T4PlayResult.headers` 置空。
- 画质列表（qualities）逐项代理。

## 三、边界

| 场景 | 行为 |
|---|---|
| 服务端未装 unified-proxy | 播放 4xx → Exo/MPV 报错；toast 提示「代理不可用，可关闭代理播放」（监听一次错误即提示，不做重试） |
| 源 api 非 http（异常配置） | 不代理（origin 解析失败原样返回） |
| 本地文件/非直链 | 不代理 |

## 四、UI

设置页「网络」分组已有开关与模板输入框（若 UI 未接则补：开关 + 多行文本框 + 「恢复默认模板」）。

## 五、验收

1. 开启代理后：抓包确认播放请求指向 proxy 且带 b64 参数；可正常播放带防盗链源。
2. 关闭代理回归直链原样。
3. 模板编辑生效（换成错误模板 → 明确报错不崩溃）。
