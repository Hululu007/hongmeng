# push:// 协议与网盘聚合源设计（PUSH-PROTOCOL）

> 状态：已实施 ｜ 最后更新：2026-09-15 ｜ 关联代码：lib/services/play_resolver.dart
> 背景：T4 播放选集 URL 存在两类非直链形式（见 [SOURCE-COMPAT.md](../SOURCE-COMPAT.md) #10/#11）：
> - `push://<内容>`：推送协议——需经配置中 `key === 'push_agent'` 的源中转；
> - `co_xxx` / `co@xxx` 聚合标识：网盘聚合源的非 http 标识，同样经 push_agent 或作为页面参数交给嗅探。

## 一、协议语义（对齐 drpyS/DrPlayer 行为）

```
resolve 阶段拦截（play_resolver.resolve 之前）：
url 以 push:// 开头
  └─ content = url.substring('push://'.length)   // 可能是 url/链接文本/分享码
  └─ 在当前配置 sites 中找 key == 'push_agent' 的源
       ├─ 无 → 明确报错：「该源使用了推送协议，请在接口中提供 push_agent 源」
       └─ 有 → GET <push_agent.api>/...?ac=detail&ids=<encodeURIComponent(content)>&extend=<ext>
            └─ 取返回 list[0] 的 vod_play_url 第一线路第一集 url 作为真实播放地址，
               再走常规状态机（direct/sniff）
非 http 标识（co@ 等）且嗅探失败的（现链路是交给 webSniff）
  └─ 同样尝试 push_agent（部分聚合源把 co@ 内容当 ids 查询）
```

要点：
- push_agent 请求也必须**保留其 api 自带 query**（pwd 等，`T4Client._uri` 已通用）。
- push_agent 返回的 `vod_play_url` 可能仍是 push:// 嵌套——**只递归一层**，二层直接报错
  （防环）；ponytail：不做通用递归解析。
- headers 透传：push_agent 返回项的 headers 继续注入播放器。

## 二、实施位置

- `lib/services/play_resolver.dart`：`resolve()` 入口加前置拦截
  `_resolvePush(url, flag)`，返回 `T4PlayResult` 或 null（非 push 时）。
- 站点查找：`SiteController.to.sites` 内 `key == 'push_agent' || key.endsWith('push_agent')`
  （部分源命名为 `drpyS_push_agent`，宽松匹配 endsWith）。
- 失败路径：toast 文案固定（一、），并在 [SOURCE-COMPAT.md](../SOURCE-COMPAT.md) 表格更新处置状态。

## 三、推送入口（P3 可选，本期只做被动解析）

不做「手动推送 UI」（输入内容推给 push_agent 播放）——等真实需求；被动解析已覆盖聚合源场景。

## 四、验收

1. 构造/找到含 push 选集的源：无 push_agent → 明确报错不崩溃。
2. 配置含 push_agent（drpyS 默认模板源）：push 选集可解析出直链并播放。
3. `co@` 标识：嗅探失败后自动走 push_agent 一次（仅一次），再失败报「暂不支持该链接」。
4. 回归：普通直链源零影响（拦截分支前置且短路）。
