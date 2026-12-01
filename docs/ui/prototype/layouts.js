/* ============================================================
   DsPlayer 原型 · 卡片布局共享系统（layouts.js）
   —— 1:1 对齐 lib/pages/common/vod_card.dart 的 VodCardLayout 七档
   + vod_layout_sheet.dart 的底部面板（七档 + 调用方追加项，如热搜的「标签云」）

   用法：
     1) 列表容器：<div data-vod-list data-layout="grid" data-keyword="庆余年"></div>
     2) 布局入口：<div class="ic-btn" data-ic="grid" data-sheet="sheet-layout"></div>
        <div class="sheet-mask hidden" id="sheet-layout">
          <div class="sheet" data-layout-picker
               data-target="[data-vod-list]" data-current="grid"
               data-extra="tag:标签云:label"></div>
        </div>
   说明：data-extra 形如 "值:名称:图标"，可多项用 ; 分隔（热搜页追加「标签云」）。
   ============================================================ */
(function () {
  // 七档：值 / 名称 / 图标（图标名取自 proto.js 的图标集）
  const LAYOUTS = [
    ['grid', '海报网格', 'grid', '>600 取 4 列 · >900 按宽算'],
    ['posterLarge', '大海报', 'image', '2 列（宽屏 3 列）'],
    ['still', '横向剧照', 'movie', '16:9 横图 + 底部标题'],
    ['list', '图文列表', 'rows', '行高 108 · 左海报右信息'],
    ['compact', '紧凑列表', 'menu', '44×58 小图 · 右侧备注'],
    ['text', '无图文字', 'text', '主题色圆点 + 片名'],
    ['wide', '宽幅卡片', 'crop', '全宽 16:9'],
  ];

  // 样例数据（片名 / 副标题 / 封面角标 / 封面色）
  const VODS = [
    ['庆余年 第二季', '古装 · 2024', '更新 12', 'linear-gradient(150deg,#c85a3c,#47160e)', 'T4 影视'],
    ['长风渡', '古装 · 2023', '全 40 集', 'linear-gradient(150deg,#3f6ea6,#111f2e)', 'PY 聚合'],
    ['与凤行', '仙侠 · 2024', '4K', 'linear-gradient(150deg,#8a68b0,#281a3a)', 'QJS 源'],
    ['去有风的地方', '都市 · 2023', '完结', 'linear-gradient(150deg,#4f9d7c,#102c20)', 'QJS 源'],
    ['繁城之下', '悬疑 · 2023', 'HDR', 'linear-gradient(150deg,#b58f3f,#382708)', 'DR3 规则源'],
    ['周处除三害', '犯罪 · 2023', '国语', 'linear-gradient(150deg,#9c4f63,#2c1018)', '老潘影视'],
    ['我的阿勒泰', '剧情 · 2024', '更新 06', 'linear-gradient(150deg,#5c8fb8,#132435)', '七味影视'],
    ['沙丘：第二部', '科幻 · 2024', '预告', 'linear-gradient(150deg,#a14f3f,#33120c)', 'T4 影视'],
    ['漫长的季节', '悬疑 · 2023', '9.3', 'linear-gradient(150deg,#6a7a52,#1c2312)', '黑米影视'],
    ['狐妖小红娘', '奇幻 · 2024', '27 集', 'linear-gradient(150deg,#7a5aa0,#241634)', 'PY 聚合'],
    ['三体', '科幻 · 2023', '8.7', 'linear-gradient(150deg,#4a7d9c,#0f2029)', 'T4 影视'],
    ['狂飙', '犯罪 · 2023', '完结', 'linear-gradient(150deg,#b06a3f,#331a0c)', 'Libvio'],
  ];
  // 按容器宽度算列数（vodGridColumns 的等价实现）
  function cols(w) {
    return w > 900 ? Math.max(4, Math.min(10, Math.floor(w / 170))) : w > 600 ? 4 : 3;
  }
  // 关键词高亮：仅 list / text 两档内建 spans（对齐 vod_card.dart 的实现范围）
  let HL_ON = true;
  function hl(name, kw) {
    if (!kw || !HL_ON) return name;
    const i = name.toLowerCase().indexOf(kw.toLowerCase());
    if (i < 0) return name;
    return name.slice(0, i) + '<mark>' + name.slice(i, i + kw.length) + '</mark>' + name.slice(i + kw.length);
  }

  // 书架样例数据。字段与 shelf_page.dart 一一对应：
  //   n     vodName
  //   a     author（搜索维）
  //   badge _remarksOf(item) → 封面角标（remarks 位）：
  //         在线 / 下载中 X/Y / 失败 N 章 / 本地 · N 章 / 已下 X/Y（**优先级即此序**）
  //   sub   _subtitleOf(item) → 读到 X/Y 章 · Z%（chapterTotal==0 时回落「在线书 · 点击阅读」）
  //   kind  ShelfKind：shelf 下载书 / local 本地导入 / online 在线收藏
  //   sk    形态维 sourceKind：novel / comic（下载与本地导入恒 novel，见 service 注释）
  const BOOKS = [
    { n: '庆余年（原著）', a: '猫腻', badge: '在线', sub: '在线书 · 点击阅读', kind: 'online', sk: 'novel',
      g: 'linear-gradient(150deg,#c85a3c,#47160e)' },
    { n: '剑来', a: '烽火戏诸侯', badge: '下载中 88/1400', sub: '读到 88/1400 章 · 6%', kind: 'shelf', sk: 'novel',
      g: 'linear-gradient(150deg,#3f6ea6,#111f2e)' },
    { n: '一人之下', a: '米二', badge: '在线', sub: '在线书 · 点击阅读', kind: 'online', sk: 'comic',
      g: 'linear-gradient(150deg,#8a68b0,#281a3a)' },
    { n: '晚明', a: '柯山梦', badge: '本地 · 42 章', sub: '读到 13/42 章 · 29%', kind: 'local', sk: 'novel',
      g: 'linear-gradient(150deg,#b58f3f,#382708)' },
    { n: '赘婿', a: '愤怒的香蕉', badge: '失败 3 章', sub: '读到 403/1200 章 · 34%', kind: 'shelf', sk: 'novel',
      g: 'linear-gradient(150deg,#4f9d7c,#102c20)' },
    { n: '大奉打更人', a: '卖报小郎君', badge: '已下 210/210', sub: '读到 210/210 章 · 100%', kind: 'shelf', sk: 'novel',
      g: 'linear-gradient(150deg,#9c4f63,#2c1018)' },
  ];
  // 书架过滤（shelf_page.dart 的双维正交筛选 + 书名/作者搜索，调用方注入谓词）
  let BOOK_FILTER = null;

  // 收藏：网格族副标题=源名；列表族=「源名 · remarks · M/D」
  const FAVS = [
    ['庆余年 第二季', '更新 12', 'T4 影视', '9/21', 'linear-gradient(150deg,#c85a3c,#47160e)'],
    ['长风渡', '全 40 集', 'PY 聚合', '9/20', 'linear-gradient(150deg,#3f6ea6,#111f2e)'],
    ['与凤行', '4K', 'T4 影视', '9/19', 'linear-gradient(150deg,#8a68b0,#281a3a)'],
    ['去有风的地方', '完结', 'QJS 源', '9/18', 'linear-gradient(150deg,#4f9d7c,#102c20)'],
    ['繁城之下', 'HDR', 'T4 影视', '9/17', 'linear-gradient(150deg,#b58f3f,#382708)'],
    ['周处除三害', '国语', 'DR3 规则源', '9/16', 'linear-gradient(150deg,#9c4f63,#2c1018)'],
  ];
  // 历史：网格族=封面左上「EP{N} · {pct}%」角标；列表族=卡下 3px 进度条 + 「源名 · 第N集 · m:ss · M/D」
  const HISTS = [
    ['庆余年 第二季', 12, '32:10', '71', 'T4 影视', '9/21', 'linear-gradient(150deg,#c85a3c,#47160e)'],
    ['长风渡', 40, '42:55', '100', 'PY 聚合', '9/21', 'linear-gradient(150deg,#3f6ea6,#111f2e)'],
    ['与凤行', 6, '08:15', '18', 'T4 影视', '9/20', 'linear-gradient(150deg,#8a68b0,#281a3a)'],
    ['去有风的地方', 30, '45:02', '100', 'QJS 源', '9/20', 'linear-gradient(150deg,#4f9d7c,#102c20)'],
    ['繁城之下', 3, '12:40', '27', 'T4 影视', '9/19', 'linear-gradient(150deg,#b58f3f,#382708)'],
    ['庆余年（原著）', 12, '', '45', 'T4 影视', '9/19', 'linear-gradient(150deg,#6a7a52,#1c2312)'],
  ];

  function render(box) {
    const layout = box.dataset.layout || 'grid';
    // —— 收藏 / 历史：与点播共用七档，但尾注与进度口径按各自页面实现 ——
    if (box.dataset.set === 'fav' || box.dataset.set === 'history') {
      const isHist = box.dataset.set === 'history';
      const data = isHist ? HISTS : FAVS;
      const listMode = (layout === 'list' || layout === 'compact' || layout === 'text' || layout === 'wide');
      box.className = 'vodlist mod-' + (listMode ? layout : layout + ' cols-' + (layout === 'grid' ? cols(box.clientWidth || 358) : (box.clientWidth > 900 ? 3 : 2)));
      box.innerHTML = data.map(it => {
        const [n, ep, pos, pct, src, md, g] = isHist ? it : [it[0], null, null, null, it[2], it[3], it[4]];
        const rmk = isHist ? null : it[1];
        if (listMode) {
          const sub = isHist ? `${src} · 第 ${ep} 集${pos ? ' · ' + pos : ''} · ${md}` : `${src} · ${rmk} · ${md}`;
          return `<div class="vrow vrow-list" style="height:96px;align-items:flex-start;padding-top:10px">
                    <span class="vthumb-l" style="background:${g};height:80px;width:60px;flex-basis:60px"></span>
                    <span class="vcol" style="flex:1"><span class="vt">${n}</span><span class="vs">${sub}</span>
                    ${isHist ? `<span class="vprog3"><i style="width:${pct}%"></i></span>` : ''}</span></div>`;
        }
        return `<div class="vcard"><span class="vcover" style="background:${g}">
                  ${isHist ? `<span class="ep-badge">EP${ep} · ${pct}%</span>` : `<span class="vbadge">${rmk}</span>`}
                </span><span class="vname">${n}</span><span class="vsub">${src}</span></div>`;
      }).join('');
      return;
    }
    if (box.dataset.set === 'book') {
      box.dataset.layout = layout;
      const items = BOOK_FILTER ? BOOKS.filter(BOOK_FILTER) : BOOKS;
      // 行尾 ⋮：与长按同源，走 _bookMenu（代码当前只有长按入口，见 09 页说明卡「待同步改代码」）
      const more = '<span class="vmore" title="更多操作">' +
        (window.DS ? DS.icon('more', 18) : '') + '</span>';
      if (layout === 'list' || layout === 'compact' || layout === 'text' || layout === 'wide') {
        box.className = 'vodlist mod-' + layout;
        // 列表族：sub 优先取副标题 → 角标文案被顶掉，只有「读到 X/Y 章 · Z%」
        box.innerHTML = items.map(b =>
          `<div class="vrow vrow-list" style="height:88px"><span class="vthumb-l" style="background:${b.g};height:72px;width:54px;flex-basis:54px"></span>
             <span class="vcol"><span class="vt">${b.n}</span><span class="vs">${b.sub}</span></span>${more}</div>`).join('');
        return;
      }
      const c = layout === 'grid' ? cols(box.clientWidth || 358) : (box.clientWidth > 900 ? 3 : 2);
      box.className = 'vodlist mod-' + layout + ' cols-' + c;
      // 网格族：封面角标 = remarks 位（CoverBadge），副标题在片名下
      box.innerHTML = items.map(b =>
        `<div class="vcard"><span class="vcover" style="background:${b.g}"><span class="vbadge">${b.badge}</span></span>
           <span class="vname">${b.n}</span><span class="vsub">${b.sub}</span></div>`).join('');
      return;
    }
    const kw = box.dataset.keyword || '';
    const set = box.dataset.set || '';
    const useSrc = (set === 'search' || set === 'hot');   // 搜索聚合 / 热搜：副标题=所属源名（subtitleOf: site.name）
    const w = box.clientWidth || 358;
    const icon = '<span class="play"><svg viewBox="0 0 24 24" width="26" height="26" fill="currentColor"><path d="M8.4 5.6v12.8L19 12z"/></svg></span>';

    if (layout === 'list' || layout === 'compact' || layout === 'text') {
      HL_ON = (layout === 'list' || layout === 'text');
      const rows = VODS.map(([n, s, r, g, src]) => {
        if (layout === 'text') {
          return `<div class="vrow vrow-text"><span class="vdot"></span><span class="vt">${hl(n, kw)}</span><span class="vs">${r}</span></div>`;
        }
        if (layout === 'compact') {
          return `<div class="vrow vrow-compact"><span class="vthumb-s" style="background:${g}"></span><span class="vt">${hl(n, kw)}</span><span class="vs">${r}</span></div>`;
        }
        return `<div class="vrow vrow-list"><span class="vthumb-l" style="background:${g}"><span class="vbadge">${r}</span></span>
                  <span class="vcol"><span class="vt">${hl(n, kw)}</span><span class="vs">${useSrc ? src : s}</span></span></div>`;
      }).join('');
      box.className = 'vodlist mod-' + layout;
      box.innerHTML = rows;
      return;
    }

    HL_ON = false;   // 网格族与宽幅档不高亮
    if (layout === 'wide') {
      box.className = 'vodlist mod-wide';
      box.innerHTML = VODS.map(([n, s, r, g, src]) =>
        `<div class="vwide"><span class="vcover-wide" style="background:${g}">${icon}<span class="vbadge">${r}</span></span>
           <span class="vwr"><span class="vt">${hl(n, kw)}</span><span class="vs">${r}</span></span></div>`).join('');
      return;
    }

    // 网格类：grid / posterLarge / still
    const c = layout === 'grid' ? cols(w) : (w > 900 ? 3 : 2);
    box.className = 'vodlist mod-' + layout + ' cols-' + c;
    box.innerHTML = VODS.map(([n, s, r, g, src]) => {
      const cover = layout === 'still'
        ? `<span class="vcover-still" style="background:${g}">${icon}<span class="vbadge">${r}</span></span>`
        : `<span class="vcover" style="background:${g}">${icon}<span class="vbadge">${r}</span></span>`;
      const tail = layout === 'still'
        ? `<span class="vwr"><span class="vt">${hl(n, kw)}</span><span class="vs">${r}</span></span>`
        : `<span class="vname">${hl(n, kw)}</span><span class="vsub">${useSrc ? src : s}</span>`;
      return `<div class="vcard">${cover}${tail}</div>`;
    }).join('');
  }

  // —— 布局面板（对应 showVodLayoutPicker：七档 + 调用方追加项）——
  function buildPicker(root) {
    const current0 = root.dataset.current || 'grid';
    const extras = (root.dataset.extra || '').split(';').filter(Boolean)
      .map(s => { const [v, n, i] = s.split(':'); return [v, n, i || 'sparkle']; });
    const targetSel = root.dataset.target || '[data-vod-list]';
    let current = current0;

    function paint() {
      const entries = [...LAYOUTS, ...extras.map(([v, n, i]) => [v, n, i, '调用方追加项'])];
      root.innerHTML = `<div class="handle"></div><h3>卡片布局<span class="t3 fs-12" style="font-weight:400"> · 共 ${entries.length} 档，选中即生效</span></h3>
        <div style="padding:0 var(--space-3) 0">` + entries.map(([v, n, i, d]) =>
        `<div class="row" data-layout="${v}">
           <div class="ric"><span data-ic="${i}" data-sz="17"></span></div>
           <div class="rtx"><div class="rt">${n}</div><div class="rs">${d}</div></div>
           ${v === current ? '<span class="vcheck" data-ic="check" data-sz="16"></span>' : ''}
         </div>`).join('') + '</div>';
      if (window.DS) DS.renderIcons(root);
    }

    root.addEventListener('click', e => {
      const row = e.target.closest('[data-layout]');
      if (!row) return;
      current = row.dataset.layout;
      document.querySelectorAll(targetSel).forEach(box => {
        box.dataset.layout = current;
        if (current === 'tag') {
          box.className = 'vodlist mod-tag';
          box.innerHTML = TAGS.map(t => `<span class="hot">${t}</span>`).join('');
        } else {
          render(box);
        }
      });
      // 触发按钮跟随当前档位（对应 app：标签云档图标变 label_outline）。
      // 只更新「归属本 picker」的触发器：data-layout-trigger 的值 = 该 picker 的 target 选择器。
      const picked = [...LAYOUTS, ...extras].find(x => x[0] === current);
      if (picked) {
        document.querySelectorAll('[data-layout-trigger]').forEach(el => {
          if (el.dataset.layoutTrigger !== targetSel) return;
          if (el.dataset.showLabel === '1' && el.querySelector('.lb')) el.querySelector('.lb').textContent = picked[1];
          const slot = el.querySelector('.ic-slot');
          const svgHtml = window.DS ? DS.icon(picked[2], el.dataset.iconSize ? +el.dataset.iconSize : 18) : '';
          if (slot && svgHtml) slot.innerHTML = svgHtml;   // 图标缺失（如未定义）时保留原图标，不置空
          el.title = '布局：' + picked[1];
        });
      }
      paint();
      root.closest('.sheet-mask')?.classList.add('hidden');
    });
    paint();
  }

  const TAGS = ['庆余年', '沙丘', '繁花', '葬送的芙莉莲', '我的阿勒泰', '周处除三害', '长风渡', '三体', '狂飙', '漫长的季节', '4K HDR', '高分悬疑', '国配动画'];

  // 书架过滤：注入谓词后重渲染全部 [data-set="book"] 容器，返回过滤后条数
  // （调用方据此切换「空书架 / 该筛选下没有书」两则空态，对齐 shelf_page.dart）
  function setBookFilter(fn) {
    BOOK_FILTER = fn || null;
    const boxes = [...document.querySelectorAll('[data-set="book"]')];
    boxes.forEach(render);
    const items = BOOK_FILTER ? BOOKS.filter(BOOK_FILTER) : BOOKS;
    return items.length;
  }

  document.addEventListener('DOMContentLoaded', () => {
    document.querySelectorAll('[data-vod-list]').forEach(render);
    document.querySelectorAll('[data-layout-picker]').forEach(buildPicker);
  });
  // 宽度变化重算列数（断点行为可验证）
  let t = null;
  window.addEventListener('resize', () => {
    clearTimeout(t);
    t = setTimeout(() => document.querySelectorAll('[data-vod-list]').forEach(render), 150);
  });
  window.DSLayouts = { LAYOUTS, VODS, BOOKS, render, setBookFilter };
})();
