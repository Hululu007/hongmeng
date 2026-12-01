# 实验·嗅探测试模式（前台 / 后台）

> 状态：已实施 ｜ 最后更新：2026-10-17 ｜ 关联代码：lib/pages/lab/lab_page.dart、lib/pages/lab/lab_sniff_page.dart、lib/pages/sniff/sniff_runner.dart

## 一、背景

实验室「嗅探测试」原本只有一种形态：输入网址 → 屏外 WebView 自动加载 →
自动结算直链。这对大多数站够用，但有一类站抓不到：

**站长把播放器做了加密/手势解锁，必须真人点一次播放按钮才会发出流请求。**
屏外跑再久也没人点，页面永远不会去拉流，自然零候选。用户实锤这类站
（点开页面只看到"点击播放"的封面，脚本里流地址是加密的）。

## 二、两种模式

| 模式 | 入口按钮 | 行为 | 适用 |
|---|---|---|---|
| 后台（默认） | 开始嗅探 | 屏外 WebView 加载 + 自动结算，用户无感 | 常规站：进页面就自动加载播放器 |
| 前台 | 打开页面嗅探 | 跳转可交互 WebView 页，用户自己点播放→「取回直链」 | 播放器加密、必须手点才加载流的站 |

模式选择落在 `Pref.labSniffForeground`（默认 `false` = 后台），切换即持久化，
重进实验室页保持上次选择。**默认后台 = 既有行为零变化。**

## 三、前台页（`lab_sniff_page.dart`）

- 复用与后台**同源的嗅探能力**：`CandidateCollector`（候选池/优先级/收集窗）、
  `SniffRunner.settleBest`（m3u8 `#EXTM3U` 校验、假地址 Content-Type 过滤、
  referer 验证式注入）、原生 `shouldInterceptRequest` 全请求拦截。
- 注入钩子用 `SniffRunner.foregroundHooksJs`，与后台版**刻意不同**：
  - **不静音、不自动暂停媒体**——前台是真人看页面，静音会让人误以为没加载出来；
  - **不自动点播放器**——前台的价值就是"手动点一次"，自动点会替用户做决定；
  - 保留 fetch/XHR/setAttribute 上报、DOM 扫描（前台改为 4s 定期重扫：
    用户会逐个点，一次性扫描抓不全）、`player_aaaa` 解密、DSINFO 诊断。
- 底部常驻状态条：实时候选计数 + 「候选」（列表手选/复制/播放）+「取回直链」。
  自动结算全败时手选候选（加密站候选常混分片与多码率变体，人工判断更准）。
- 结果面板：复制直链 / **播放**（`pushContentViaAgent` 推送链，与后台模式同一出口）。
- 导航：AppBar 复制链接/后退/刷新；系统返回先在 web 历史内回退，到顶才退本页。

UiActions（真机自动化，禁坐标）：`lab.sniff`（开始嗅探）、
`lab.sniff.foreground` / `lab.sniff.background`（切模式）、
`labsniff.grab`（取回直链）、`labsniff.candidates`（候选列表）、
`labsniff.close`（关页）。

## 四、验收

1. 后台模式：与改动前一致（实验室 → 开始嗅探 → 出直链 → 播放）。
2. 前台模式：切前台 → 打开页面嗅探 → 页面可见可交互 → 手动点播放 →
   底部候选计数增长 → 取回直链 → 播放正常进入播放器。
3. 模式选择持久化：切前台后退出重进实验室页仍为前台。
4. 单测 `test/lab_sniff_mode_test.dart`：默认后台 / 持久化 / 钩子不含静音
   与自动点击 / 三条上报通道与 `player_aaaa` 仍在。
