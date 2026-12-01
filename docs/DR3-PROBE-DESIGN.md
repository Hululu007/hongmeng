# DR3-PROBE-DESIGN：drpy3 能力探针源

> 状态：设计稿 ｜ 最后更新：2026-09-28 ｜ 关联版本：v0.7.x ｜ 关联代码：assets/drpy3/samples/、lib/pages/settings/tabs/site_manage_tab.dart

## 一、目标

给 drpy3 源作者一个「引擎能力实测」工具源：**分类 = 手册章节，列表条目 = 函数/对象名，点击即实测**（typeof 存在性 + 最小冒烟调用），结果通过 **toast + logcat 双通道**反馈。写源时怀疑「这个函数壳子里到底有没有、返回长什么样」，装上探针源点一下就知道，不用翻文档猜。

与《drpy3 源写作指南》（docs/drpy3-源写作指南.md，drpy3 仓库）配套：手册讲「应该有什么」，探针源实测「真的有什么」。

## 二、交互设计

利用壳子现成的 **action 条目通道**（`vod_tag: 'action'` 的列表条目，点击不进详情、直接调源 `action` 钩子，返回纯文本即 toast——`models/t4/t4.dart isAction` + `pages/action/action_entry.dart`）：

| 环节 | 行为 |
|---|---|
| home | 纯静态分类（8 组），零网络 |
| category(tid, pg) | 返回该组探针条目：`vod_name` = 函数名+一句话用途，`vod_id` = 探测键，**`vod_tag: 'action'`** |
| action(ctx, action, value) | 查探测表执行 → `console.log` 全量（logcat `[drpy3-console]`）→ **返回一行摘要字符串 = toast** |
| detail（仅「使用说明」条目触发） | 返回本源用法长文（vod_content） |

**输出协议**：

- toast（一行摘要，~90 字截断）：`✅ md5 (0ms) md5('dr3') = 098f6bcd…` / `❌ xxx: 错误消息`
- logcat（全量）：`[probe] md5 ✓ (0ms)` + typeof + 调用细节 + 结果

探测函数统一模式（也是给源作者的抄写范本）：

```js
'md5': (ctx) => {
    const t = typeof md5;                       // ① 存在性
    if (t !== 'function') return `typeof md5 = ${t}（缺失！）`;
    const r = md5('dr3');                        // ② 最小冒烟调用
    return `typeof=function\nmd5('dr3') = ${r}`; // ③ 结果样例
},
```

## 三、分类与探针清单（8 组 70 项）

| 组 | 条目 |
|---|---|
| 0·说明 | 📖使用说明（唯一普通条目，detail 长文） |
| 1·裸名加密 | md5 / base64Encode / base64Decode / gzip / ungzip / aesX（CBC 加解密往返）/ desX / rc4 / rsaX（typeof 级，密钥探测不入源） |
| 2·裸名文本与URL | cut / encodeStr / decodeStr / joinUrl / urljoin / getHome / urlencode / encodeUrl / buildUrl / buildQueryString |
| 3·裸名解析与杂项 | pdfh / pdfa / pd / pdfl / jp / forceOrder / 是否正版 / urlDeal / MOBILE_UA / print·log |
| 4·库全局 CryptoJS | CryptoJS / CryptoJS.AES（ECB+Pkcs7 往返）/ CryptoJS.MD5 / CryptoJS.enc.Utf8 / CryptoJS.enc.Base64 / CryptoJS.mode.ECB / CryptoJS.pad.Pkcs7 |
| 5·库全局其他 | JSEncrypt / pako / gbkTool / 模板 / cheerio / jinja / JSONPath |
| 6·引擎全局 so | Buffer / TextEncoder(GBK) / TextDecoder / zlib / crypto.subtle / crypto.createHash / WebAssembly / URL / URLSearchParams / atob / btoa / performance / fs / path / DataBase |
| 7·ctx 能力 | ctx.req / ctx.post / ctx.batchFetch / ctx.download / ctx.pdfh / ctx.jp / ctx.md5 / ctx.aesX / ctx.store（写读回环）/ ctx.cache / ctx.headers / ctx.fetchParams / ctx.capabilities（打印能力表）/ ctx.lib.wasm |

原则：**不依赖外网**（req 类只测存在性不发请求）；「可能缺失的对象」（fs/path/DataBase 等）只做 typeof 存在性探测，缺失时报告缺失而非炸错——探针本身就是兼容性诊断工具。

## 四、种子释放改造

`site_manage_tab._seedDr3Sample()` 由单文件硬编码改为**清单遍历**：

```dart
static const _dr3Samples = <String>['百忙无果d3.js', 'dr3能力探针.js'];
```

逐个「已存在跳过、缺失释放」，全部处理完统一 toast（释放了几个/已存在几个）；旧种子名（百忙无果1.js）迁移逻辑保留。资产放 `assets/drpy3/samples/`（目录声明自动进包，无独立资产名）。

## 五、验证

1. **单测**（drpy3_acceptance_test.dll 真引擎）：loadSource 探针源 → `callSource('action', ['探针键', ''])` 断言返回含 `✅` 与预期样例值（md5 已知向量）；`category` 断言 8 组齐全。
2. **真机**：源管理 DR3 按钮释放 2 个种子 → 切探针源 → 逐组点击 → logcat `[probe]` 全量 + toast 摘要。

## 六、边界

- 探测结果反映**当前宿主引擎**的实际能力（dll 与 Android so 全局面一致，老壳子版本会探出缺失——这正是探针的诊断价值）。
- 源文件本体 ~300 行，全部内置零网络零依赖；文件名 `dr3能力探针.js`（=落盘名=源显示名 `dr3能力探针(DR3)`）。
