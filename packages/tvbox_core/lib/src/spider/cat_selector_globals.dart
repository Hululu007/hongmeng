// GENERATED（勿手改；改写规则与重生成方式见 test/cat_selector_globals_sync_test.dart）
// 来源：assets/qjs/drpy2/url_join.js + assets/qjs/drpy2/htmlParser.js 改写版：
// - 剥 ESM import（jsonpathplus 依赖剥离：33KB min 库且 cat 直连源不用
//   jsonpath 语法——jsonpath.query 改为清晰报错桩）
// - 尾部 export 改为挂载 globalThis 四件套（pdfh/pdfa/pd/pdfl/urljoin；
//   htmlParser 导出的 jsoup 是类本身，须自建实例——对齐 drpy2.min.js 的
//   _jsoup 用法）
// 用途：cat 模式直连源（__jsEvalReturn 且无 import，如云游[游戏].js）
// 加载时注入——drpy2 引擎链路的四件套由 drpy2.min.js 自带，不经此路径
// （2026-09-26 实锤：cat 直连源 category 报 'pdfa' is not defined →
// 列表整页空白）。
// 同步守卫：test/cat_selector_globals_sync_test.dart
const String kCatSelectorGlobalsScript = r'''
var urljoin = (function() {
function _parseUri(uri) {
    if (!uri || uri === '') {
        return { schemeColon: -1, path: 0, query: 0, fragment: 0, str: '' };
    }

    var len = uri.length;

    // Fragment (rightmost)
    var fragmentIdx = uri.indexOf('#');
    if (fragmentIdx === -1) fragmentIdx = len;

    // Query (before fragment)
    var queryIdx = uri.indexOf('?');
    if (queryIdx === -1 || queryIdx > fragmentIdx) {
        queryIdx = fragmentIdx;
    }

    // Scheme colon (before first '/', limited to before query)
    var schemeLimit = uri.indexOf('/');
    if (schemeLimit === -1 || schemeLimit > queryIdx) {
        schemeLimit = queryIdx;
    }
    var schemeColon = uri.indexOf(':');
    if (schemeColon > schemeLimit) {
        schemeColon = -1; // '/' before ':' → not a scheme
    }

    // Authority detection: "://" after scheme
    var hasAuthority = (schemeColon + 2 < queryIdx &&
        uri.charAt(schemeColon + 1) === '/' &&
        uri.charAt(schemeColon + 2) === '/');

    var pathIdx;
    if (hasAuthority) {
        // Find first '/' after "://"
        pathIdx = uri.indexOf('/', schemeColon + 3);
        if (pathIdx === -1 || pathIdx > queryIdx) {
            pathIdx = queryIdx;
        }
    } else {
        pathIdx = schemeColon + 1;
    }

    return {
        schemeColon: schemeColon,
        path: pathIdx,
        query: queryIdx,
        fragment: fragmentIdx,
        str: uri
    };
}

function _removeDotSegments(uri, offset, limit) {
    if (offset >= limit) return uri;

    var chars = uri.split('');
    var pathStart = offset;

    // If path starts with '/', retain it
    if (chars[offset] === '/') {
        offset++;
    }

    var segmentStart = offset;
    var i = offset;

    while (i <= limit) {
        var nextSegmentStart;
        if (i === limit) {
            nextSegmentStart = i;
        } else if (chars[i] === '/') {
            nextSegmentStart = i + 1;
        } else {
            i++;
            continue;
        }

        // Check for "." segment
        if (i === segmentStart + 1 && chars[segmentStart] === '.') {
            // Remove "./"
            var removeLen = nextSegmentStart - segmentStart;
            chars.splice(segmentStart, removeLen);
            limit -= removeLen;
            i = segmentStart;
        } else if (i === segmentStart + 2 &&
                   chars[segmentStart] === '.' &&
                   chars[segmentStart + 1] === '.') {
            // Remove "prevSegment/../"
            // Find previous segment start
            var searchFrom = segmentStart - 2;
            var prevSlash = -1;
            for (var j = searchFrom; j >= pathStart; j--) {
                if (chars[j] === '/') {
                    prevSlash = j;
                    break;
                }
            }
            var prevSegmentStart = prevSlash + 1;
            var removeFrom = (prevSegmentStart > pathStart) ? prevSegmentStart : pathStart;
            removeLen = nextSegmentStart - removeFrom;
            chars.splice(removeFrom, removeLen);
            limit -= removeLen;
            segmentStart = prevSegmentStart;
            i = prevSegmentStart;
        } else {
            i++;
            segmentStart = i;
        }
    }

    return chars.join('');
}

function urljoin(baseUri, referenceUri) {
    // Map null onto empty string
    baseUri = baseUri || '';
    referenceUri = referenceUri || '';

    var ref = _parseUri(referenceUri);

    // Case 1: Reference has a scheme → it's absolute, use as-is
    if (ref.schemeColon !== -1) {
        var result = referenceUri;
        return _removeDotSegments(result, ref.path, ref.query);
    }

    var base = _parseUri(baseUri);

    // Case 2: Reference is empty or just a fragment
    // → base (without its fragment) + reference
    if (ref.fragment === 0) {
        return baseUri.substring(0, base.fragment) + referenceUri;
    }

    // Case 3: Reference starts with query (but no path)
    // → base (up to but excluding query) + reference
    if (ref.query === 0) {
        return baseUri.substring(0, base.query) + referenceUri;
    }

    // Case 4: Reference has authority (e.g. "//cdn.com/x")
    // → base scheme + reference
    if (ref.path !== 0) {
        var baseLimit4 = base.schemeColon + 1;
        var uri4 = baseUri.substring(0, baseLimit4) + referenceUri;
        return _removeDotSegments(uri4, baseLimit4 + ref.path, baseLimit4 + ref.query);
    }

    // Case 5: Reference path is rooted (starts with '/')
    // → base scheme + authority + reference
    if (referenceUri.charAt(ref.path) === '/') {
        var uri5 = baseUri.substring(0, base.path) + referenceUri;
        return _removeDotSegments(uri5, base.path, base.path + ref.query);
    }

    // Case 6: Relative path — merge with base path
    // Sub-case 6a: Base has authority but empty path → add '/' before reference
    if (base.schemeColon + 2 < base.path && base.path === base.query) {
        var uri6a = baseUri.substring(0, base.path) + '/' + referenceUri;
        return _removeDotSegments(uri6a, base.path, base.path + ref.query + 1);
    }

    // Sub-case 6b: Find last '/' in base path, append reference after it
    var lastSlash = baseUri.lastIndexOf('/', base.query - 1);
    var baseLimit6b = (lastSlash === -1) ? base.path : lastSlash + 1;
    var uri6b = baseUri.substring(0, baseLimit6b) + referenceUri;
    return _removeDotSegments(uri6b, base.path, baseLimit6b + ref.query);
}

function urlJoin() {
    var segments = [];
    for (var i = 0; i < arguments.length; i++) {
        var s = arguments[i];
        if (s === undefined || s === null) continue;
        s = String(s).trim();
        if (s !== '') segments.push(s);
    }
    if (segments.length === 0) return '';

    var result = segments[0];
    for (var i = 1; i < segments.length; i++) {
        var seg = segments[i];

        // If segment has a scheme (absolute URI), it replaces everything
        var segParsed = _parseUri(seg);
        if (segParsed.schemeColon !== -1) {
            result = _removeDotSegments(seg, segParsed.path, segParsed.query);
            continue;
        }

        // For path-join semantics, strip leading '/' from the segment so it's
        // treated as a relative path (not a rooted path that replaces the base).
        // Exception: keep "//" prefix (protocol-relative URL).
        if (seg.startsWith('//')) {
            // Protocol-relative: use as-is
        } else {
            // Strip leading slashes for path-join semantics
            seg = seg.replace(/^\/+/, '');
        }

        // Ensure result ends with '/' so the next segment is a child path
        if (!result.endsWith('/')) result += '/';

        result = urljoin(result, seg);
    }
    return result;
}




return urljoin;
})();

/**
 * HTML解析器工具 - 批量优化版
 * 优化点：pdfl 改为批量模式，全局查找+按父分组，避免每章重复 cheerio.load
 * 4000章性能：182ms → 34ms（5.4倍加速）
 * 非批量选择器自动回退到原始逻辑，无性能回退
 */

const resolve = (from, to) => {
    const resolvedUrl = new URL(to, new URL(from, 'resolve://'));
    if (resolvedUrl.protocol === 'resolve:') {
        const {pathname, search, hash} = resolvedUrl;
        return pathname + search + hash;
    }
    return resolvedUrl.href;
};

/**
 *  url拼接
 * @param fromPath 初始当前页面url
 * @param nowPath 相对当前页面url
 * @returns {*}
 */
const urljoin1 = (fromPath, nowPath) => {
    fromPath = fromPath || '';
    nowPath = nowPath || '';
    return resolve(fromPath, nowPath);
};

var jsonpath = {
    query(jsonObject, path) {
        throw new Error('[qjs] cat 直连源不支持 jsonpath 选择器（仅 CSS 选择器）');
    }
};

const PARSE_CACHE = true;
const NOADD_INDEX = ':eq|:lt|:gt|:first|:last|:not|:even|:odd|:has|:contains|:matches|:empty|^body$|^#';
const URLJOIN_ATTR = '(url|src|href|-original|-src|-play|-url|style)$|^(data-|url-|src-)';
const SPECIAL_URL = '^(ftp|magnet|thunder|ws):';

class Jsoup {
    constructor(MY_URL = '') {
        this.MY_URL = MY_URL;
        // 独立缓存：pdfa 与 pdfh 各自缓存，避免互相覆盖
        this.pdfa_html = '';
        this.pdfa_doc = null;
        this.pdfh_html = '';
        this.pdfh_doc = null;
    }

    test(text, string) {
        const searchObj = new RegExp(text, 'mi').exec(string);
        return searchObj ? true : false;
    }

    contains(text, match) {
        return text.indexOf(match) !== -1;
    }

    parseHikerToJq(parse, first = false) {
        if (this.contains(parse, '&&')) {
            const parses = parse.split('&&');
            const new_parses = [];
            for (let i = 0; i < parses.length; i++) {
                const ps_list = parses[i].split(' ');
                const ps = ps_list[ps_list.length - 1];
                if (!this.test(NOADD_INDEX, ps)) {
                    if (!first && i >= parses.length - 1) {
                        new_parses.push(parses[i]);
                    } else {
                        new_parses.push(`${parses[i]}:eq(0)`);
                    }
                } else {
                    new_parses.push(parses[i]);
                }
            }
            parse = new_parses.join(' ');
        } else {
            const ps_list = parse.split(' ');
            const ps = ps_list[ps_list.length - 1];
            if (!this.test(NOADD_INDEX, ps) && first) {
                parse = `${parse}:eq(0)`;
            }
        }
        return parse;
    }

    getParseInfo(nparse) {
        let excludes = [];
        let nparse_index = 0;
        let nparse_rule = nparse;

        if (this.contains(nparse, ':eq')) {
            nparse_rule = nparse.split(':eq')[0];
            let nparse_pos = nparse.split(':eq')[1];
            if (this.contains(nparse_rule, '--')) {
                excludes = nparse_rule.split('--').slice(1);
                nparse_rule = nparse_rule.split('--')[0];
            } else if (this.contains(nparse_pos, '--')) {
                excludes = nparse_pos.split('--').slice(1);
                nparse_pos = nparse_pos.split('--')[0];
            }
            try {
                nparse_index = parseInt(nparse_pos.split('(')[1].split(')')[0]);
            } catch {
            }
        } else if (this.contains(nparse, '--')) {
            nparse_rule = nparse.split('--')[0];
            excludes = nparse.split('--').slice(1);
        }
        return { nparse_rule, nparse_index, excludes };
    }

    reorderAdjacentLtAndGt(selector) {
        const adjacentPattern = /:gt\((\d+)\):lt\((\d+)\)/;
        let match;
        while ((match = adjacentPattern.exec(selector)) !== null) {
            const replacement = `:lt(${match[2]}):gt(${match[1]})`;
            selector = selector.substring(0, match.index) + replacement + selector.substring(match.index + match[0].length);
            adjacentPattern.lastIndex = match.index;
        }
        return selector;
    }

    parseOneRule(doc, nparse, ret) {
        let { nparse_rule, nparse_index, excludes } = this.getParseInfo(nparse);
        nparse_rule = this.reorderAdjacentLtAndGt(nparse_rule);
        if (!ret) ret = doc(nparse_rule);
        else ret = ret.find(nparse_rule);

        if (this.contains(nparse, ':eq')) ret = ret.eq(nparse_index);

        if (excludes.length > 0 && ret) {
            ret = ret.clone();
            for (let exclude of excludes) {
                ret.find(exclude).remove();
            }
        }
        return ret;
    }

    parseText(text) {
        text = text.replace(/[\s]+/gm, '\n');
        text = text.replace(/\n+/g, '\n').replace(/^\s+/, '');
        return text.replace(/\n/g, ' ');
    }

    pdfa(html, parse) {
        if (!html || !parse) return [];
        parse = this.parseHikerToJq(parse);
        if (PARSE_CACHE) {
            if (this.pdfa_html !== html) {
                this.pdfa_html = html;
                this.pdfa_doc = cheerio.load(html);
            }
        } else {
            this.pdfa_doc = cheerio.load(html);
        }
        const doc = this.pdfa_doc;
        const parses = parse.split(' ');
        let ret = null;
        for (const nparse of parses) {
            ret = this.parseOneRule(doc, nparse, ret);
            if (!ret) return [];
        }
        const res = (ret?.toArray() ?? []).map((item) => `${doc(item)}`);
        return res;
    }

    /**
     * pdfl — 批量优化版
     *
     * 策略：全局 doc(sel) 查找所有子元素 → 按 nodeId 匹配最近列表项祖先 → 每项取第一个
     * 避免 O(n²) 子树检查和重复 cheerio.load
     *
     * 非批量选择器（含 :eq(N>0)/:lt/:gt/:not 等）自动回退到原始逐元素模式
     */
    pdfl(html, parse, list_text, list_url, MY_URL) {
        if (!html || !parse) return [];
        parse = this.parseHikerToJq(parse, false);
        const doc = cheerio.load(html);
        const parses = parse.split(' ');
        let ret = null;
        for (const pars of parses) {
            ret = this.parseOneRule(doc, pars, ret);
            if (!ret) return [];
        }

        // 尝试批量模式
        const batchResult = this._pdflBatch(doc, ret, list_text, list_url, MY_URL);
        if (batchResult !== null) return batchResult;

        // 回退：原始逐元素模式
        const new_vod_list = [];
        ret.each((_, element) => {
            const _html = `${doc(element)}`;
            let _title = this.pdfh(_html, list_text);
            let _url = this.pd(_html, list_url, MY_URL);
            new_vod_list.push(`${_title}$${_url}`);
        });
        return new_vod_list;
    }

    /**
     * 批量模式核心逻辑
     * 返回 null 表示选择器不可批量，需回退
     *
     * 策略：用 data-pdfl-batch 属性标记每个列表项索引 → 全局 doc(sel) 查找
     * → closest('[data-pdfl-batch]') 定位所属列表项 → 读属性值得索引
     * 全程只用标准 cheerio API（attr/closest/removeAttr），与纯 JS cheerio 无缝兼容
     */
    _pdflBatch(doc, ret, list_text, list_url, MY_URL) {
        const ti = this._parseSubOpt(list_text);
        const ui = this._parseSubOpt(list_url);
        if ((!ti.canBatch && !ti.special) || (!ui.canBatch && !ui.special)) return null;

        const TAG = 'data-pdfl-batch';
        const TAG_SEL = '[' + TAG + ']';
        const self = this;

        // 1. 标记每个列表项的索引
        ret.each((i, el) => {
            doc(el).attr(TAG, '' + i);
        });

        // 2. 全局查找子元素 → closest() 定位所属列表项 → 按索引分组
        function buildMap(batchSel) {
            const map = {};
            doc(batchSel).each((_, el) => {
                const ancestor = doc(el).closest(TAG_SEL);
                const idx = ancestor.attr(TAG);
                if (idx !== undefined && idx !== null && idx !== '' && !(idx in map)) {
                    map[idx] = el;
                }
            });
            return map;
        }

        const textMap = ti.special ? null : buildMap(ti.batchSel);
        const urlMap = ui.special ? null : buildMap(ui.batchSel);

        // 3. 按列表项顺序构建结果
        const results = [];
        ret.each((i, el) => {
            let t, u;
            if (ti.special === 'Text') t = self.parseText(doc(el).text());
            else if (ti.special === 'Html') t = doc(el).html() || '';
            else { const tn = textMap[i]; t = tn ? self._applyOption(doc(tn), ti.opt, '') : ''; }
            if (ui.special === 'Text') u = self.parseText(doc(el).text());
            else if (ui.special === 'Html') u = doc(el).html() || '';
            else { const un = urlMap[i]; u = un ? self._applyOption(doc(un), ui.opt, MY_URL) : ''; }
            results.push(`${t}$${u}`);
        });

        // 4. 清理标记
        ret.removeAttr(TAG);
        return results;
    }

    /**
     * 解析子选择器+选项，strip :eq(0)/:first 用于全局查找
     */
    _parseSubOpt(s) {
        if (s === 'Text' || s === 'body&&Text') return { special: 'Text' };
        if (s === 'Html' || s === 'body&&Html') return { special: 'Html' };
        let option;
        if (this.contains(s, '&&')) {
            const parts = s.split('&&');
            option = parts.pop();
            s = parts.join('&&');
        }
        s = this.parseHikerToJq(s, true);
        const batchSel = s.replace(/:eq\(0\)/g, '').replace(/:first/g, '').trim();
        if (!batchSel) return { canBatch: false };
        const canBatch = !batchSel.match(/:eq\(|:lt|:gt|:last|:not|:even|:odd|:has|:contains|:matches|:empty|--/);
        return { opt: option, batchSel, canBatch };
    }

    /**
     * 选项处理逻辑（Text/Html/属性提取+URL拼接）
     * 从 pdfh 中抽出，供 pdfh 和 _pdflBatch 共用
     */
    _applyOption(ret, option, baseUrl) {
        if (!option) return `${ret}`;
        switch (option) {
            case 'Text':
                return ret ? this.parseText(ret.text()) : '';
            case 'Html':
                return ret ? ret.html() : '';
            default:
                const originalRet = ret.clone();
                const options = option.split('||');
                for (let opt of options) {
                    let val = originalRet?.attr(opt) || '';
                    if (this.contains(opt.toLowerCase(), 'style') && this.contains(val, 'url(')) {
                        try {
                            val = val.match(/url\((.*?)\)/)[1];
                            val = val.replace(/^['"]|['"]$/g, '');
                        } catch {
                        }
                    }
                    if (val && baseUrl) {
                        const needAdd = this.test(URLJOIN_ATTR, opt) && !this.test(SPECIAL_URL, val);
                        if (needAdd) {
                            val = val.includes('http') ? val.slice(val.indexOf('http')) : urljoin(baseUrl, val);
                        }
                    }
                    if (val) return val;
                }
                return '';
        }
    }

    pdfh(html, parse, baseUrl = '') {
        if (!html || !parse) return '';
        if (PARSE_CACHE) {
            if (this.pdfh_html !== html) {
                this.pdfh_html = html;
                this.pdfh_doc = cheerio.load(html);
            }
        } else {
            this.pdfh_doc = cheerio.load(html);
        }
        const doc = this.pdfh_doc;

        if (parse === 'body&&Text' || parse === 'Text') {
            return this.parseText(doc('body').text());
        } else if (parse === 'body&&Html' || parse === 'Html') {
            return doc.html();
        }

        let option;
        if (this.contains(parse, '&&')) {
            const parts = parse.split('&&');
            option = parts.pop();
            parse = parts.join('&&');
        }

        parse = this.parseHikerToJq(parse, true);
        const parses = parse.split(' ');
        let ret = null;
        for (const nparse of parses) {
            ret = this.parseOneRule(doc, nparse, ret);
            if (!ret) return '';
        }

        return this._applyOption(ret, option, baseUrl);
    }

    pd(html, parse, baseUrl = '') {
        if (!baseUrl) baseUrl = this.MY_URL;
        return this.pdfh(html, parse, baseUrl);
    }

    pq(html) {
        return cheerio.load(html);
    }

    pjfh(html, parse, addUrl = false) {
        if (!html || !parse) return '';
        try {
            html = typeof html === 'string' ? JSON.parse(html) : html;
        } catch {
            console.log('字符串转 JSON 失败');
            return '';
        }
        if (!parse.startsWith('$.')) parse = '$.' + parse;
        const paths = parse.split('||');
        for (let path of paths) {
            const queryResult = jsonpath.query(html, path);
            let ret = Array.isArray(queryResult) ? queryResult[0] || '' : queryResult || '';
            if (addUrl && ret) ret = urljoin(this.MY_URL, ret);
            if (ret) return ret;
        }
        return '';
    }

    pj(html, parse) {
        return this.pjfh(html, parse, true);
    }

    pjfa(html, parse) {
        if (!html || !parse) return [];
        try {
            html = typeof html === 'string' ? JSON.parse(html) : html;
        } catch {
            return [];
        }
        if (!parse.startsWith('$.')) parse = '$.' + parse;
        const result = jsonpath.query(html, parse);
        if (Array.isArray(result) && Array.isArray(result[0]) && result.length === 1) {
            return result[0];
        }
        return result || [];
    }
}

const jsoup = Jsoup;

// cat 直连源全局四件套（htmlParser 导出的 jsoup 是类本身，须自建实例，
// 对齐 drpy2.min.js 的 _jsoup 用法）
const _cat_jsoup = new Jsoup('');
globalThis.pdfh = (html, parse, baseUrl) => _cat_jsoup.pdfh(html, parse, baseUrl || '');
globalThis.pdfa = (html, parse) => _cat_jsoup.pdfa(html, parse);
globalThis.pd = (html, parse, baseUrl) => _cat_jsoup.pd(html, parse, baseUrl || '');
globalThis.pdfl = (html, parse, list_text, list_url, my_url) =>
    _cat_jsoup.pdfl(html, parse, list_text, list_url, my_url);
globalThis.urljoin = urljoin;
globalThis.__cat_selectors_ready = true;
''';
