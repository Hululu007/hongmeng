/* ============================================================
   DsPlayer 原型 · 换源弹层共享组件（site picker）
   —— 1:1 对齐 lib/pages/common/site_picker_sheet.dart（已实施版）
   特性一个不少：搜索 + 家族 tag 筛选 + 全标签面板 + 刷新（带数量反馈）
   + 源数量统计（共 N · 匹配 M）+ 四种布局 + 当前源高亮 + 空态二分。

   用法：<div class="sheet-mask hidden" id="xxx">
           <div class="sheet sp-sheet" data-site-picker
                data-title="选择片源" data-apply="switch"></div>
         </div>
   可选：data-layout="list|grid|compact|icons" 指定初始布局
   ============================================================ */
(function () {
  // —— 内置样例源表（键/名/家族/角标/图标底色），与真实源的命名形态一致 ——
  const SITES = [
    { key: 'ds',   name: 'DS音乐',          fam: 'ds',   badge: '本地',  c: '#E23E2B' },
    { key: 't4',   name: 'T4 影视 (DS)',    fam: 'ds',   badge: '接口',  c: '#C0563F' },
    { key: 'juk',  name: '剧透社[盘](hipy)', fam: 'hipy', badge: '',     c: '#4A7DB8' },
    { key: '4kvm', name: '4KVM(hipy)',      fam: 'hipy', badge: '',      c: '#6E5BA8' },
    { key: 'moon', name: '月亮影视(hipy)',   fam: 'hipy', badge: '',      c: '#3E8E7E' },
    { key: 'cz',   name: '厂长资源[厂](cat)', fam: 'cat',  badge: '',     c: '#B07A34' },
    { key: 'lz',   name: '量子资源(cat)',    fam: 'cat',  badge: '',      c: '#8A6B3F' },
    { key: 'ff',   name: '非凡资源[非](cat)', fam: 'cat',  badge: '',     c: '#9C5A6A' },
    { key: 'd2',   name: 'drpy2 测试(dr2)',  fam: 'dr2',  badge: '',      c: '#5A6BD8' },
    { key: 'd3',   name: 'DR3 规则源(DR3)',  fam: 'dr3',  badge: '',      c: '#D08A2E' },
    { key: 'py1',  name: 'PY 聚合(PY)',      fam: 'py',   badge: '本地',  c: '#4AA96C' },
    { key: 'qjs',  name: 'QJS 源',           fam: 'dr2',  badge: '',      c: '#7A5AA0' },
    { key: 'afx',  name: 'AFX 源',           fam: 'cat',  badge: '',      c: '#3F7B8E' },
    { key: 'agp',  name: 'AG+ 源',           fam: 'cat',  badge: '',      c: '#8E6A3F' },
    { key: 'laop', name: '老潘影视',          fam: 'cat',  badge: '',      c: '#6B7A52' },
    { key: 'qiwe', name: '七味影视',          fam: 'hipy', badge: '',      c: '#A0522D' },
    { key: 'heim', name: '黑米影视(hipy)',    fam: 'hipy', badge: '',      c: '#4F6D9E' },
    { key: 'libv', name: 'Libvio[盘]',        fam: 'hipy', badge: '',      c: '#7E4E8A' },
  ];
  // 家族 tag（对应 app 的 kSitePickerFixedTags）
  const FAM_TAGS = ['ds', 'dr2', 'hipy', 'cat', 'py', 'dr3'];
  const LAYOUTS = [
    ['list', '列表', 'rows'],
    ['grid', '网格', 'grid'],
    ['compact', '紧凑', 'rows'],
    ['icons', '纯图标', 'play'],
  ];
  // 动态 tag = 源名里首个 [xx] 的**原文（含方括号）**，去重后排序（对齐 _tags getter）
  const DYNAMIC_TAGS = [...new Set(SITES.map(s => (s.name.match(/\[[^\]]+\]/) || [])[0]).filter(Boolean))].sort();

  function esc(s) { return String(s).replace(/[&<>]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;' }[c])); }

  function build(root) {
    const title = root.dataset.title || '选择片源';
    const apply = root.dataset.apply || 'switch';   // switch=切当前源 / home=设首页源 / detail=详情换源
    let layout = root.dataset.layout || 'list';
    let keyword = root.dataset.keyword || '';
    let tag = root.dataset.tag || '';
    let refreshing = false;
    const currentKey = apply === 'home' ? 'ds' : 't4';

    root.innerHTML = `
      <div class="handle"></div>
      <div class="sp-head">
        <b>${esc(title)}</b>
        <span class="sp-count t3 fs-11"></span>
      </div>
      <div class="sp-toolbar">
        <div class="sbox sp-search">
          <span class="sp-ic" data-ic="search" data-sz="17"></span>
          <input type="text" placeholder="搜索源...">
          <span class="sp-clear hidden" title="清空">✕</span>
        </div>
        <div class="ic-btn sp-refresh" title="刷新源列表" data-ic="refresh"></div>
        <div class="ic-btn sp-layout" title="布局" data-ic="grid"></div>
      </div>
      <div class="sp-tagrow">
        <div class="chips sp-tags"></div>
        <div class="ic-btn sp-tagexpand" title="全部标签" data-ic="chev_down"></div>
      </div>
      <div class="sp-body"></div>
      <div class="sp-toast hidden"></div>
      <div class="sp-layoutpanel hidden"></div>
    `;

    // 图标先渲染：renderIcons 会「替换」带 data-ic 的元素，若在绑定后再渲染，
    // 绑定在旧元素上的监听会随替换一起丢失（实测踩过）——先渲染，后取引用，再绑定。
    if (window.DS) DS.renderIcons(root);

    const $ = s => root.querySelector(s);
    const countEl = $('.sp-count'), tagsEl = $('.sp-tags'), bodyEl = $('.sp-body');
    const input = $('.sp-search input'), clearBtn = $('.sp-clear');
    const toastEl = $('.sp-toast'), panelEl = $('.sp-layoutpanel');

    // —— 过滤 + 统计（对应 app 的 _filtered / _countText）——
    function filtered() {
      let out = SITES;
      if (tag) out = out.filter(s => FAM_TAGS.includes(tag) ? s.fam === tag : s.name.includes(tag));
      if (keyword) out = out.filter(s => s.name.toLowerCase().includes(keyword.toLowerCase()));
      return out;
    }
    function refreshCounts() {
      const list = filtered();
      const filteredOn = !!(keyword || tag);
      countEl.textContent = filteredOn
        ? `共 ${SITES.length} 个源 · 匹配 ${list.length}`
        : `共 ${SITES.length} 个源`;
    }

    // —— 列表（四种布局）——
    function renderBody() {
      const list = filtered();
      if (!list.length) {
        bodyEl.innerHTML = keyword || tag
          ? `<div class="sp-empty">没有匹配的源</div>`
          : `<div class="sp-empty">暂无片源<div class="t3 fs-11" style="margin-top:6px">点右上角刷新试试</div></div>`;
        return;
      }
      if (layout === 'grid' || layout === 'compact' || layout === 'icons') {
        const cols = layout === 'grid' ? 3 : layout === 'compact' ? 4 : 5;
        bodyEl.className = 'sp-body sp-grid c' + cols + (layout === 'icons' ? ' sp-icons' : '');
        bodyEl.innerHTML = list.map(s => {
          const cur = s.key === currentKey;
          if (layout === 'icons') {
            return `<div class="sp-cell sp-iconcell ${cur ? 'on' : ''}" data-key="${s.key}" title="${esc(s.name)}">
                      <span class="sp-logo" style="background:${s.c}">${esc(s.name.slice(0, 1))}</span>
                      ${cur ? '<span class="sp-check" data-ic="check"></span>' : ''}
                    </div>`;
          }
          return `<div class="sp-cell ${cur ? 'on' : ''}" data-key="${s.key}" title="${esc(s.name)}">
                    <span class="sp-logo" style="background:${s.c};width:${layout === 'compact' ? 34 : 44}px;height:${layout === 'compact' ? 34 : 44}px;border-radius:${layout === 'compact' ? 9 : 11}px;font-size:${layout === 'compact' ? 13 : 16}px">${esc(s.name.slice(0, 1))}</span>
                    <span class="sp-name">${esc(s.name.replace(/\[.*?\]|\(.*?\)/g, ''))}</span>
                    ${cur ? '<span class="sp-check" data-ic="check"></span>' : ''}
                  </div>`;
        }).join('');
      } else {
        bodyEl.className = 'sp-body sp-list';
        bodyEl.innerHTML = list.map(s => {
          const cur = s.key === currentKey;
          return `<div class="sp-row ${cur ? 'on' : ''}" data-key="${s.key}">
                    <span class="sp-logo" style="background:${s.c}">${esc(s.name.slice(0, 1))}</span>
                    <span class="sp-rowname">${esc(s.name)}</span>
                    ${s.badge ? `<span class="sp-badge">${esc(s.badge)}</span>` : ''}
                    ${cur ? '<span class="sp-cur">当前使用</span>' : ''}
                  </div>`;
        }).join('');
      }
      if (window.DS) DS.renderIcons(bodyEl);
    }

    const ALL_TAGS = ['全部', ...DYNAMIC_TAGS, ...FAM_TAGS];
    function renderTags() {
      tagsEl.innerHTML = ALL_TAGS.map(t => {
        const on = t === '全部' ? !tag : tag === t;
        return `<span class="chip ${on ? 'on' : ''}" data-tag="${t === '全部' ? '' : t}">${t}</span>`;
      }).join('');
    }
    /// 选中项滚动定位（代码：Scrollable.ensureVisible(alignment .3)，200ms）
    function scrollTagIntoView(t) {
      const el = tagsEl.querySelector(`[data-tag="${t}"]`);
      if (el) el.scrollIntoView({ behavior: 'smooth', block: 'nearest', inline: 'center' });
    }
    /// 「全部标签」面板（代码 _showTagSheet）：独立底部面板，50% 屏高，
    /// 标题「全部标签」+ Wrap(spacing 8 / runSpacing 8) 的胶囊；点选 → 应用 + 关面板 + 滚动定位
    function openTagPanel() {
      const ov = document.createElement('div');
      ov.className = 'sp-tagov';
      ov.innerHTML = `
        <div class="sp-tagsheet">
          <div class="handle"></div>
          <div class="sp-head"><b>全部标签</b><span class="sp-count t3 fs-11">共 ${ALL_TAGS.length} 个</span></div>
          <div class="sp-tagwrap">
            ${ALL_TAGS.map(t => {
              const on = t === '全部' ? !tag : tag === t;
              return `<span class="chip ${on ? 'on' : ''}" data-t="${t === '全部' ? '' : t}">${t}</span>`;
            }).join('')}
          </div>
        </div>`;
      ov.addEventListener('click', e => {
        if (e.target === ov) { ov.remove(); return; }
        const chip = e.target.closest('[data-t]');
        if (!chip) return;
        tag = chip.dataset.t || '';
        renderTags(); refreshCounts(); renderBody();
        scrollTagIntoView(tag || '全部');
        ov.remove();
      });
      // 挂到遮罩层而不是弹层本身：面板高度按**屏高**的 50% 算（代码 MediaQuery.height*0.5），
      // 挂在 .sp-sheet 上会变成「弹层高度的 50%」（实测 320px vs 应为 422px）
      (root.closest('.sheet-mask') || root).appendChild(ov);
    }

    // —— 交互 ——
    input.addEventListener('input', () => {
      keyword = input.value.trim();
      clearBtn.classList.toggle('hidden', !keyword);
      refreshCounts(); renderBody();
    });
    clearBtn.onclick = () => {
      input.value = ''; keyword = '';
      clearBtn.classList.add('hidden');
      refreshCounts(); renderBody();
    };
    tagsEl.addEventListener('click', e => {
      const chip = e.target.closest('.chip');
      if (!chip) return;
      tag = chip.dataset.tag || '';
      renderTags(); refreshCounts(); renderBody();
      scrollTagIntoView(tag || '全部');
    });
    $('.sp-refresh').addEventListener('click', () => {
      if (refreshing) return;
      refreshing = true;
      const ic = $('.sp-refresh');
      ic.classList.add('spinning');
      setTimeout(() => {
        ic.classList.remove('spinning');
        refreshing = false;
        toast('已刷新，新增 2 个源');
      }, 900);
    });
    // 布局面板（对应 app 的 showSiteLayoutPicker 底部四档面板）
    $('.sp-layout').addEventListener('click', () => {
      panelEl.innerHTML = LAYOUTS.map(([k, nm, ic]) =>
        `<div class="sp-lrow ${k === layout ? 'on' : ''}" data-k="${k}">
           <span class="sp-lic" data-ic="${ic}" data-sz="18"></span>
           <span>${nm}</span>
           ${k === layout ? '<span class="sp-ltick" data-ic="check" data-sz="16"></span>' : ''}
         </div>`).join('');
      panelEl.classList.remove('hidden');
      if (window.DS) DS.renderIcons(panelEl);
    });
    panelEl.addEventListener('click', e => {
      const row = e.target.closest('.sp-lrow');
      if (!row) return;
      layout = row.dataset.k;
      panelEl.classList.add('hidden');
      renderBody();
    });

    // 选中源
    bodyEl.addEventListener('click', e => {
      const item = e.target.closest('[data-key]');
      if (!item) return;
      toast(`已切换到 ${SITES.find(s => s.key === item.dataset.key).name}`);
      renderBody();
    });

    // 行尾 ⌄ → 独立「全部标签」面板
    $('.sp-tagexpand').addEventListener('click', openTagPanel);

    function toast(msg) {
      toastEl.textContent = msg;
      toastEl.classList.remove('hidden');
      clearTimeout(toastEl._t);
      toastEl._t = setTimeout(() => toastEl.classList.add('hidden'), 1800);
    }

    // 预设搜索词 / tag（供原型演示空态与筛选态，真实代码由 Pref 记忆恢复）
    if (keyword) { input.value = keyword; clearBtn.classList.remove('hidden'); }
    renderTags(); refreshCounts(); renderBody();
    // 每次打开重置面板状态
    root.closest('.sheet-mask')?.addEventListener('click', () => panelEl.classList.add('hidden'));
  }

  document.addEventListener('DOMContentLoaded', () => {
    document.querySelectorAll('[data-site-picker]').forEach(build);
  });
  window.DSSitePicker = { SITES };
})();
