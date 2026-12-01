/// 「提取本页播放」通用 CMS 提取器（Web 源头部菜单入口，2026-10-11）：
/// 在当前 WebView 上下文执行——提取线路/选集 + CMS 元信息（简介/演员/
/// 地区/年份/类型/评分）→ fm.vodInline 推壳子 → 注册 __dsResolver
/// （点集时页内 fetch 提流，带站点会话 cookie；不中落 webview:// 嗅探）。
///
/// 与 booster（ext 注入脚本）的关系：菜单项是**免注入的通用兜底通道**
/// （手动添加的任意 web://CMS 站可用）；若页面已注入 booster 的
/// `window.__dsBoosterPush`，Dart 侧优先调它（站点定制规则优先）。
///
/// 线路名配对（2026-10-11 用户实锤「排序被当线路名」：全局 tab 序与
/// list 序错位——页面存在筛选/排序等多组 tab）：**data-id 同块配对 >
/// 播放块内 tab 序 > 线路N 兜底**，绝不取播放块外的 tab。
const String kCmsExtractPlayJs = r'''
(function () {
  function toast(m) { try { ds.toast(m); } catch (e) {} }
  function log(m) { try { console.log('[web-extract] ' + m); } catch (e) {} }
  function abs(u) {
    if (!u) return '';
    if (u.indexOf('//') === 0) return 'https:' + u;
    if (u.charAt(0) === '/') return location.origin + u;
    return u;
  }
  function txt(el) { return el ? (el.textContent || '').trim().replace(/\s+/g, ' ') : ''; }

  // ---------- 线路名（同块配对，不跨播放区） ----------
  function lineNameOf(listEl, idx) {
    // 1) data-id 同块配对：list 容器自身或近祖（3 层）带 data-id →
    //    全页 tab[data-id=同值]（MacCMS V10 线路 tab data-id=黑白色标）
    var p = listEl;
    for (var i = 0; i < 4 && p; i++) {
      var id = p.getAttribute && p.getAttribute('data-id');
      if (id) {
        var t = document.querySelector(
          '.module-tab-item[data-id="' + id + '"],' +
          '.module-tab-small[data-id="' + id + '"],' +
          'a[data-id="' + id + '"],' +
          'li[data-id="' + id + '"]');
        var n = txt(t);
        if (n) return n;
      }
      p = p.parentElement;
    }
    // 2) 播放块内 tab 序：先剔除非线路 tab（MacCMS V10 的「排序」下拉与
    //    线路 tab 同组——wbbb1 实锤 lines=(排序|蓝光|高清|…) 错位一格），
    //    再按位取
    var blk = listEl.closest('.module-box, .module, .playlist, .stui-pannel, .tab-content');
    if (blk) {
      var NON_LINE = ['排序', '正序', '倒序', '最新', '最热', '筛选', '展开', '收起', '更多', '推荐', '全部'];
      var tabs = blk.querySelectorAll('.module-tab-item, .module-tab-small, .playlist-tab a, .nav-tabs a');
      var names = [];
      for (var i = 0; i < tabs.length; i++) {
        var t2 = txt(tabs[i]);
        if (!t2) continue;
        var bad = false;
        for (var j = 0; j < NON_LINE.length; j++) {
          if (t2.indexOf(NON_LINE[j]) >= 0) { bad = true; break; }
        }
        if (!bad) names.push(t2);
      }
      if (names[idx]) return names[idx];
    }
    return '线路' + (idx + 1);
  }

  // ---------- 线路提取（返回 [{name, episodes:[…]}]，空=未识别） ----------
  var SELS = [
    // MacCMS V10：每线路一个 .module-play-list 容器（歪比巴卜实测）
    { list: '.module-play-list', ep: '.module-play-list-link, a[href]' },
    // 海螺 stui / MacCMS 旧版
    { list: '.stui-content__playlist, #playlist1, .playlist', ep: 'a[href]' },
  ];
  function pickEp(a) {
    var href = abs(a.getAttribute('href'));
    var name = txt(a);
    if (!href || !name || href.indexOf('javascript:') === 0) return null;
    var direct = /\.(m3u8|mp4)(\?|$)/i.test(href);
    var lookPlay = direct || href.indexOf('/vplay/') >= 0 || href.indexOf('/play/') >= 0 ||
        href.indexOf('-_-') >= 0;
    if (!lookPlay) return null;
    return { name: name, url: href, resolve: !direct };
  }
  function extractLines() {
    for (var s = 0; s < SELS.length; s++) {
      var lists = document.querySelectorAll(SELS[s].list);
      if (!lists.length) continue;
      var lines = [];
      for (var i = 0; i < lists.length; i++) {
        var eps = [];
        var as = lists[i].querySelectorAll(SELS[s].ep);
        for (var j = 0; j < as.length; j++) {
          var e = pickEp(as[j]);
          if (e) eps.push(e);
        }
        if (eps.length >= 1) {
          lines.push({ name: lineNameOf(lists[i], i), episodes: eps });
        }
      }
      if (lines.length) return lines;
    }
    return [];
  }

  // ---------- CMS 元信息（label 行式扫描 + 模板类名族） ----------
  // 优先级：模板专用行（module-info-item/stui detail）> 泛 label 行
  // （label+value 兄弟/父子结构）> meta description 兜底
  function metaRows() {
    var rows = document.querySelectorAll(
      '.module-info-item, .stui-content__detail p, ' +
      '.detail-info li, .module-info-tag, dl:has(dt), .video-info li');
    return rows;
  }
  function metaByLabel(keys) {
    var rows = metaRows();
    for (var i = 0; i < rows.length; i++) {
      var row = rows[i];
      var label = txt(row.querySelector(
          '.module-info-item-title, dt, .label, span:first-child, strong:first-child, b:first-child')) || txt(row);
      for (var k = 0; k < keys.length; k++) {
        if (label.indexOf(keys[k]) >= 0) {
          var val = txt(row.querySelector(
              '.module-info-item-content, dd, a, .value, span:last-child'));
          if (val && val !== label) return val.slice(0, 300);
        }
      }
    }
    return '';
  }
  function metaOf() {
    var h1 = document.querySelector(
        'h1, .page-title, .module-info-content h1, .stui-content__detail h1');
    var picEl = document.querySelector(
        '.module-info-poster img, .module-item-pic img, .stui-content__thumb img');
    var pic = picEl
        ? abs(picEl.getAttribute('data-original') || picEl.getAttribute('data-src') || picEl.src)
        : '';
    var intro = txt(document.querySelector(
        '.module-info-introduction p, .stui-content__desc, ' +
        '.detail-content, .module-info-item-content p, [class*=introduction] p, [class*=desc] p'));
    if (!intro) {
      var m = document.querySelector('meta[name="description"]');
      intro = m ? (m.getAttribute('content') || '').trim() : '';
    }
    return {
      title: txt(h1) || document.title,
      pic: pic,
      actor: metaByLabel(['主演', '演员', '主演：', 'actor']),
      director: metaByLabel(['导演', 'director']),
      area: metaByLabel(['地区', '国家', '地域', 'area']),
      year: (metaByLabel(['年份', '年代', '上映', 'year']) ||
          (txt(document.querySelector('.module-info-tag, .stui-content__detail p'))).match(/(19|20)\d{2}/) || [''])[0] || '',
      vodClass: metaByLabel(['类型', '题材', '分类', 'genre']),
      score: txt(document.querySelector(
          '.module-info-douban-score, [class*="score"]:not([class*="scores"])')) ||
          metaByLabel(['评分', '豆瓣']),
      content: intro.slice(0, 500),
    };
  }

  // ---------- resolver：直链 / 页内 fetch / webview:// 嗅探兜底 ----------
  function extractPlayUrl(html) {
    // 直链判定 = 媒体后缀；无后缀的 player_aaaa.url 是加密参数（歪比
    // 实锤），绝不当直链——返回空落 webview:// 嗅探/lazy
    function isMedia(u) { return /\.(m3u8|mp4|flv)(\?|$)/i.test(u); }
    var m = html.match(/"url"\s*:\s*"([^"]+)"/);
    if (m && isMedia(m[1])) return abs(m[1]);
    m = html.match(/(?:url1|url2)\s*[:=]\s*['"]([^'"]+)['"]/);
    if (m && isMedia(m[1])) return abs(m[1]);
    m = html.match(/https?:\/\/[^"'\s]+\.m3u8[^"'\s]*/);
    if (m) return m[0];
    return '';
  }
  function headersOf() {
    return { 'User-Agent': navigator.userAgent, Referer: location.origin + '/' };
  }
  window.__dsResolver = async function (ep) {
    if (!ep || !ep.url) return null;
    if (/\.(m3u8|mp4)(\?|$)/i.test(ep.url)) {
      return { url: ep.url, headers: headersOf() };
    }
    // 快路径：页内 fetch 直提（无挑战站一发即中）；不中不重试——
    // 兜底交给壳子嗅探链（webview://，SniffRunner 劫持 fetch/XHR 抓流，
    // 挑战 JS/ArtPlayer 运行时取流的站全覆盖，parse:1 同款基建）
    try {
      var r = await fetch(ep.url, { credentials: 'include' });
      if (r.ok) {
        var html = await r.text();
        var u0 = extractPlayUrl(html);
        if (u0) { log('resolved(fetch) ' + u0.slice(0, 80)); return { url: u0, headers: headersOf() }; }
      }
    } catch (e) {}
    log('fallback to sniff: ' + ep.url);
    return { url: 'webview://' + ep.url, headers: headersOf() };
  };

  // ---------- 主流程 ----------
  try {
    var lines = extractLines();
    log('lines=' + lines.length + ' (' + (lines.map(function (l) { return l.name; }).join('|')) + ') @ ' + location.pathname);
    if (!lines.length) { toast('本页未识别到选集列表（CMS 模板不匹配）'); return 'noeps'; }
    var meta = metaOf();
    var vid = (location.pathname.match(/\/(?:detail|vplay|play)\/?(\d+)/) || [])[1] || String(Date.now());
    fm.vodInline({
      vod_id: 'cms_' + location.hostname.replace(/\W/g, '') + '_' + vid,
      vod_name: meta.title,
      vod_pic: meta.pic,
      vod_remarks: location.hostname + ' · ' + lines.map(function (l) { return l.episodes.length; }).join('+') + ' 集',
      vod_actor: meta.actor,
      vod_director: meta.director,
      vod_area: meta.area,
      vod_year: meta.year,
      vod_class: meta.vodClass,
      vod_score: meta.score,
      vod_content: meta.content,
      mark: lines[0].episodes[0] ? lines[0].episodes[0].name : '',
      lines: lines
    }).then(function () { toast('已推送 DsPlayer（' + lines.length + ' 线路）'); },
        function (e) { toast('推送失败：' + (e && e.message)); });
    return 'ok:' + lines.length;
  } catch (e) { toast('提取异常：' + (e && e.message)); return 'err'; }
})();
''';
