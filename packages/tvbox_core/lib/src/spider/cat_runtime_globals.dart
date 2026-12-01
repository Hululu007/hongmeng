/// cat 源运行时全局注入（`lang: 'cat'` 生态，drpy-node cat 引擎等价物）。
///
/// 与 [kCatSelectorGlobalsScript]（pdfh/pdfa/pd/pdfl 四件套，drpy2 资产改写
/// 产物）分工：本段是**手写**的运行时面——cat 生态源的公共底座。
///
/// 来源与语义（2026-10-15 真机取证）：
/// - `BaseSpider`：逐字对齐 drpy-node `libs_drpy/drpyInject.js`（cat 引擎给
///   源注入的全局基类）。drpy-node 生态 cat 源普遍写
///   `class Spider extends BaseSpider { ... homeContent/categoryContent/
///   detailContent/searchContent/playerContent ... }` + `export default new
///   Spider()`——**缺这个全局类即模块求值抛 ReferenceError，主模块导出落空，
///   表现为「爬虫未在全局对象上导出 J…」**（甜圈短剧[短] 真机实锤）。
///   构造器把 `home/category/search/play/homeVod/proxy` 别名到 *Content 方法上，
///   宿主包装器（_spiderStringCode/_wrapperScript 的方法名清单）才找得到方法。
/// - `fetch(url, options, headers)`：BaseSpider 自带 HTTP 门面，**头不是走
///   options 而是第三参**（生态调用形态：`this.fetch(url, {}, this.headers)`），
///   返回对象的 `data` = JSON 解析成功即对象、失败回落原文（HTML 场景
///   `response.data` 当文本用，酷酷[官] 实锤）。
/// - `log/print` → console.log：drpyInject 同款（alist.js 的 catch 分支里有
///   活跃 `log(...)` 调用，缺则吞异常变 ReferenceError）。
/// - `md5X`：drpyInject 同款实现，走 so 的 crypto（C 实现，与 drpy2.min.js
///   的 `crypto.createHash('md5').update(text).digest('hex')` 同调用形）。
///
/// 已知降级面（用户源集无消费方，按需再补）：`aesX/rsaX/desX` 走 Node
/// `crypto.createCipheriv/publicEncrypt`，so 无此原语；`jsonToCookie/
/// cookieToJson/keysToLowerCase` 依赖 qs（用到再补）。
///
/// 幂等：由 JsSpider._ensureCatGlobals 的哨兵守卫统一管理（本段自身不设哨兵）。
const String kCatRuntimeGlobalsScript = r'''
class BaseSpider {
    constructor() {
        this.home = this.homeContent;
        this.category = this.categoryContent;
        // this.detail = this.detailContent;
        this.search = this.searchContent;
        this.play = this.playerContent;
        this.homeVod = this.homeVideoContent;
        this.proxy = this.localProxy;
    }

    async fetch(url, options, headers) {
        const opts = Object.assign({}, options || {});
        opts.headers = Object.assign({}, headers || {}, opts.headers || {});
        const resp = (await req(url, opts)) || {};
        let data = null;
        const content = resp.content;
        if (typeof content === 'string') {
            try {
                data = JSON.parse(content);
            } catch (e) {
                data = content;
            }
        }
        return Object.assign({}, resp, {
            status: resp.code,
            ok: resp.code === 200,
            data: data == null ? {} : data
        });
    }

    async homeContent() {}
    async categoryContent() {}
    async detailContent() {}
    async searchContent() {}
    async playerContent() {}
    async homeVideoContent() {}
    async localProxy() {}
    async action() {}
}
globalThis.BaseSpider = BaseSpider;

globalThis.log = console.log;
globalThis.print = console.log;

globalThis.md5X = function (text) {
    return crypto.createHash('md5').update(text == null ? '' : String(text)).digest('hex');
};
''';
