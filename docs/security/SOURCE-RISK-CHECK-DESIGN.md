# 源检测·风险检测设计（批量静态代码审计，JSON 规则包插件化）

> 状态：已实施（引擎单测 14 用例全过；真机 136 源批量扫描 2s 完成：safe 111/warn 5/block 4/skipped 16） ｜ 最后更新：2026-10-15 ｜ 关联代码：lib/services/security/、lib/pages/source_check/risk_check_*.dart、assets/security/risk_rules.json

## 〇、一句话定位

源检测页新增与「有效性检测」并列的**风险检测**模式：批量静态扫描本地脚本源（py / js(dr2/dr3/cat) / php / html web 源）的代码风险——Java 桥弹窗劫持、隐私窃取、数据外传、混淆载荷、挖矿等。纯规则算法（不跑 AI、不跑源引擎），单源毫秒级；**规则集 = JSON 规则包**（内置基线 + 用户导入整体替换），规则可持续更新而壳子零改动。引擎核心设计移植 PythonSourceSecurityAuditor（用户提供的 Java 参考实现）：双视图清洗、v2 评分模型、组合启发式。

## 一、架构

```
源检测页顶层切换「⚡ 有效性检测 | 🛡 风险检测」（sitecheck.tab.*）
  └─ RiskCheckBody（独立 controller：RiskCheckController）
      ├─ 配置卡：规则包版本徽标 + 导入/恢复/清报告菜单 + 开始
      ├─ 进度卡 / 统计五卡（all/safe/warn/block/skipped）/ 搜索
      └─ 结果列表：记号+语言徽标+分数；展开=三色风险明细（行号+snippet）+ 禁用该源
            ↓ Isolate.run × 4 并发（纯 CPU）
      RiskScanService.collectTargets()：本地源 → 源码路径映射
        py-local: PySourceStore.localSourcePath / py-online: py_cache(sha)
        dr2: ext file:// / dr3·cat: api 即路径 / js-online: js_cache
        php: <spider>/php 目录直扫 / html: api 路径或 .web.json 的 ext js
        （.pyc/.so 二进制与无缓存在线源 → skipped 带原因）
            ↓
      RiskDetector.detect(code, lang, pack)：
        四语言清洗器（py/js/php 注释+字符串状态机、html <!-- -->+script 段提取，
        保偏移等长——行号可回溯）
        → 规则匹配（CODE/FULL 双视图）→ 计数器（\xHH/chr 密度）
        → 邻近启发式（parts 各组命中行距 ≤window 配对成铁证）
        → v2 评分 → verdict（≥80 block / ≥30 warn / 其余 pass）
            ↓
      RiskCheckReport 持久化（setting box riskCheckReport，重进回看）
```

## 二、规则包 schema（插件化核心）

```json
{
  "version": "2026-10-15.1",
  "rules": [{"id","lang","category","severity","view","desc","regex"}],
  "heuristics": [{"id","lang","severity","window","desc","parts":[[ruleIds],[ruleIds]]}],
  "counters": [{"id","lang","severity","threshold","pattern","desc"}]
}
```

- **lang** ∈ py/js/php/html；html 专属规则跑去注释全文，js 规则跑提取的 `<script>` 段（行号映射回原文件）
- **severity** ∈ high(40)/medium(12)/low(4)/info(0)；**view**：code=字符串置空（调用类）、full=保留字符串（路径/关键词类）
- **整体替换语义**：用户导入的规则包是完整规则集快照（demo-sources 同分发形态），落 `<appSupport>/security/risk_rules.json` 即生效；恢复内置=删该文件。不做逐条合并（语义清晰、分发简单）
- 内置基线 `assets/security/risk_rules.json`：98 规则 + 11 启发式 + 4 计数器（py 全套移植 Java 参考 + js quickjs 环境专项 + php webshell + html 挖矿/钓鱼/键盘记录）
- **市场预留**：后续可上架 type=riskrules 的 JSON 条目（走市场下载→importFrom 同链），一期先本地导入

## 三、关键决策

1. **不跑源引擎、不跑 AI**：纯静态文本扫描，Isolate.run 并发 4——规则 JSON 以字符串传入 isolate（RegExp 不可跨 isolate 发送；isolate 侧按内容缓存已 parse 的 pack），批量百源秒级，无「源忙」无网络。
2. **v2 评分防误报**：HIGH 与启发式铁证按次累加；MEDIUM/LOW 能力型同规则全文件只计一次——合法协议原语（b64decode/gzip 解压/GET）出现 10 次不比 1 次更可疑（单测锚定）。
3. **只读判定不拦截**：结果仅供自查 + 一键禁用（复用 disabledSiteKeys），与 AI 智能安装「风险识别后执意导入不拦」口径一致。
4. **有效性模式零改动**：风险模式独立 controller/body，页面仅加顶层切换。
5. js 清洗器对正则字面量内的 `//` 按行注释清洗（内容成空格）——只影响清洗完整性不产生误报，接受。

## 四、已知局限

- .pyc/.so 二进制源不支持静态扫描（skipped 标注）；dr3/dr2 在线源无磁盘脚本缓存（每次经网关拉）同样 skipped。
- 静态正则审计的固有边界：语义级伪装（间接调用/运行时拼装）检不出——高风险源建议配合 AI 智能安装单源深扫。

## 五、验收

- [x] 引擎单测 14 用例：py 恶意组合（Java 参考样本）BLOCK、合法爬虫不误报、注释/docstring/字符串双视图清洗、js eval(atob) 与凭据窃取启发式、php webshell BLOCK、html 挖矿与 script 段行号映射、能力型单次计分、规则包导入校验
- [x] analyze 零问题
- [x] 真机批量扫描：136 本地脚本源 2s 完成（safe 111/warn 5/block 4/skipped 16），报告持久化重进回看（automation：sitecheck.tab.risk 切模式 + siterisk.start 开始）
