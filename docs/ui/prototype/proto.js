/* ============================================================
   DsPlayer 原型公共脚本
   1) 图标集：<i class="ic" data-ic="home"></i> → 内联 SVG（24 栅格，1.9 描边）
   2) 主题：自动注入右上角日/夜切换，localStorage 跨页持久
   3) 交互：data-tab / data-toggle / data-sheet 三种声明式行为
   ============================================================ */
(function () {
  const P = {
    home: 'M4 10.6 12 4.2l8 6.4V19a1.4 1.4 0 0 1-1.4 1.4h-3.4v-5.6H8.8v5.6H5.4A1.4 1.4 0 0 1 4 19z',
    movie: 'M4.6 5.4h14.8v13.2H4.6zM8.6 5.4v13.2M15.4 5.4v13.2M4.6 9.4h4M4.6 14.6h4M15.4 9.4h4M15.4 14.6h4',
    live: 'M4.4 8.6h15.2v10.8H4.4zM9.4 22h5.2M12 19.4V22M8.4 5.6 12 8.6l3.6-3',
    book: 'M5.4 4.6h7.4a3.4 3.4 0 0 1 3.4 3.4v11.4H8.8a3.4 3.4 0 0 1-3.4-3.4zM16.2 8h2.4v11.4H8.8',
    person: 'M12 4.4a3.6 3.6 0 1 1 0 7.2 3.6 3.6 0 0 1 0-7.2zM4.6 19.8a7.4 7.4 0 0 1 14.8 0',
    search: 'M11 4.6a6.4 6.4 0 1 1 0 12.8 6.4 6.4 0 0 1 0-12.8zM15.8 15.8 20.4 20.4',
    heart: 'M12 20.2 4.7 12.9a4.9 4.9 0 0 1 6.9-6.9l.4.4.4-.4a4.9 4.9 0 0 1 6.9 6.9z',
    heart_fill: 'M12 20.2 4.7 12.9a4.9 4.9 0 0 1 6.9-6.9l.4.4.4-.4a4.9 4.9 0 0 1 6.9 6.9z',
    history: 'M3.8 12a8.2 8.2 0 1 0 2.5-5.9M3.8 4.6v5.2h5.2M12 7.8V12l3.2 1.9',
    cog: 'M12 9.2a2.8 2.8 0 1 1 0 5.6 2.8 2.8 0 0 1 0-5.6zM12 3v2.4M12 18.6V21M3 12h2.4M18.6 12H21M5.6 5.6l1.7 1.7M16.7 16.7l1.7 1.7M18.4 5.6l-1.7 1.7M7.3 16.7l-1.7 1.7',
    chev_down: 'M6.4 9.6 12 15.2l5.6-5.6',
    chev_right: 'M9.6 6 15.2 12l-5.6 6',
    back: 'M15 5.2 8.2 12 15 18.8',
    refresh: 'M20 12a8 8 0 1 1-2.4-5.7M20 4v4.6h-4.6',
    grid: 'M4.6 4.6h6v6h-6zM13.4 4.6h6v6h-6zM4.6 13.4h6v6h-6zM13.4 13.4h6v6h-6z',
    rows: 'M4.6 5.4h6v5.2h-6zM13.4 5.4h6v5.2h-6zM4.6 13.4h6v5.2h-6zM13.4 13.4h6v5.2h-6z',
    funnel: 'M4 5.4h16l-6.2 7.2V19l-3.6 1.8v-8.2z',
    download: 'M12 4.4v10.6m0 0 4-4m-4 4-4-4M5 19.6h14',
    link: 'M10.6 13.4 13.4 10.6M8.6 11.4 6.4 13.6a3.5 3.5 0 0 0 5 5l2.2-2.2M15.4 12.6l2.2-2.2a3.5 3.5 0 0 0-5-5l-2.2 2.2',
    play: 'M8.4 5.6v12.8L19 12z',
    pause: 'M9 5.6v12.8M15 5.6v12.8',
    next: 'M7.4 5.6v12.8L16 12zM17.4 5.6v12.8',
    prev: 'M16.6 5.6v12.8L8 12zM6.6 5.6v12.8',
    fs: 'M4.6 9V4.6H9M15 4.6h4.4V9M19.4 15v4.4H15M9 19.4H4.6V15',
    fs_exit: 'M9 4.6V9H4.6M19.4 9H15V4.6M15 19.4V15h4.4M4.6 15H9v4.4',
    more: 'M12 5.6v.2M12 11.9v.2M12 18.2v.2',
    playlist: 'M4.4 6.6h10M4.4 11.4h10M4.4 16.2h6M16.4 12.6v6.2l5-3.1z',
    speed: 'M12 4.4a8 8 0 1 0 6 2.4M12 12l4.4-3.2M12 19.6a7.6 7.6 0 0 1-5.4-2.2',
    crop: 'M7 3.4v13.2h13.2M3.4 7h13.2v13.2',
    dm: 'M4.4 6h15.2v12H4.4zM8 14.4h3.2M13.2 14.4H16',
    pip: 'M4.4 6h15.2v12H4.4zM12.6 12h5.2v4h-5.2z',
    palette: 'M12 4.4a7.6 7.6 0 0 0 0 15.2c1.4 0 2-1 2-2 0-1.4-1-1.6-1-2.6 0-.9.7-1.6 1.6-1.6h1.6a3.4 3.4 0 0 0 3.4-3.4c0-3.2-3.4-5.6-7.6-5.6zM7.6 11.4v.2M10 8.6v.2M14 8.6v.2',
    brush: 'M15.4 4.6 19.4 8.6 10.8 17.2H6.8v-4z',
    lock: 'M7.4 11V8.2a4.6 4.6 0 0 1 9.2 0V11M5.6 11h12.8v9.4H5.6z',
    info: 'M12 4.6a7.4 7.4 0 1 1 0 14.8 7.4 7.4 0 0 1 0-14.8zM12 11v5.2M12 8v.2',
    storage: 'M4.4 6.4h15.2v4.4H4.4zM4.4 13.2h15.2v4.4H4.4zM7 8.6v.2M7 15.4v.2',
    receipt: 'M6.4 3.6h11.2v16.8l-2.8-1.8-2.8 1.8-2.8-1.8-2.8 1.8zM9.4 8.4h5.2M9.4 12.4h5.2',
    folder: 'M3.6 7.2a1.8 1.8 0 0 1 1.8-1.8h3.8l2 2.4h7.4a1.8 1.8 0 0 1 1.8 1.8v7.2a1.8 1.8 0 0 1-1.8 1.8H5.4a1.8 1.8 0 0 1-1.8-1.8z',
    swap: 'M7 8.6h10l-3.2-3.2M17 15.4H7l3.2 3.2',
    close: 'M6.4 6.4 17.6 17.6M17.6 6.4 6.4 17.6',
    check: 'M5 12.6 9.8 17.4 19 6.6',
    add: 'M12 5v14M5 12h14',
    edit: 'M4 20h4L19.2 8.8 15.2 4.8 4 16z',
    trash: 'M5 7.2h14M9.2 7.2V4.4h5.6v2.8M7.2 7.2l.9 12.4h7.8l.9-12.4',
    power: 'M12 4v7.6M7.4 6.8a6.8 6.8 0 1 0 9.2 0',
    cloud: 'M7.4 18.4h9.2a4 4 0 0 0 .5-7.9A5.8 5.8 0 0 0 6.3 9.9 4.2 4.2 0 0 0 7.4 18.4z',
    sparkle: 'M12 4.2l1.7 4.5 4.5 1.7-4.5 1.7L12 16.6l-1.7-4.5L5.8 10.4l4.5-1.7zM18.4 16.6l.7 1.8 1.8.7-1.8.7-.7 1.8-.7-1.8-1.8-.7 1.8-.7z',
    drag: 'M5.4 9.4h13.2M5.4 14.6h13.2',
    shield: 'M12 3.4 19 6.2v5.9c0 4.4-2.9 7.5-7 8.9-4.1-1.4-7-4.5-7-8.9V6.2z',
    bolt: 'M13.4 3.4 5.6 13.8h5.2l-.9 6.8 7.8-10.4h-5.2z',
    chapters: 'M5 6.6h14M5 12h14M5 17.4h9',
    font: 'M5 18.4 10 6.2l5 12.2M7 14.4h6M17.4 18.4V10M17.4 10h3',
    brightness: 'M12 8.4a3.6 3.6 0 1 1 0 7.2 3.6 3.6 0 0 1 0-7.2zM12 3v1.8M12 19.2V21M3 12h1.8M19.2 12H21M5.6 5.6l1.3 1.3M17.1 17.1l1.3 1.3M18.4 5.6l-1.3 1.3M6.9 17.1l-1.3 1.3',
    text: 'M5.4 6.6h13.2M5.4 11h13.2M5.4 15.4h8',
    image: 'M4.4 5.4h15.2v13.2H4.4zM4.4 15.4l4.2-4.2 3.6 3.6 3-3 4.4 4.4M15.6 9.4v.2',
    send: 'M4.4 12 19.6 5.2l-6.8 15.2-2-6.4z',
    tv: 'M4.4 6.6h15.2v11.2H4.4zM9.6 20.6h4.8',
    menu: 'M4.4 7h15.2M4.4 12h15.2M4.4 17h15.2',
    cast: 'M4.4 7h15.2v10h-5.2M4.4 12.6a5.4 5.4 0 0 1 5.4 5.4M4.4 16.2a1.8 1.8 0 0 1 1.8 1.8M4.4 19.6v.2',
    qr: 'M4.6 4.6h5.2v5.2H4.6zM14.2 4.6h5.2v5.2h-5.2zM4.6 14.2h5.2v5.2H4.6zM14.2 14.2v5.2M16.8 14.2h2.6v2.6M14.2 19.4h5.2',
    key: 'M14.6 4.6a4.8 4.8 0 1 1-3.4 8.2L4.6 19.4H8v-3h2.6v-2.6h1.4',
    desktop: 'M3.4 5.6h17.2v10.4H3.4zM8.4 20h7.2M12 16v4',
    sun: 'M12 7.6a4.4 4.4 0 1 1 0 8.8 4.4 4.4 0 0 1 0-8.8zM12 2.6v2M12 19.4v2M2.6 12h2M19.4 12h2M5.3 5.3l1.4 1.4M17.3 17.3l1.4 1.4M18.7 5.3l-1.4 1.4M6.7 17.3l-1.4 1.4',
    moon: 'M20 14.4A8.4 8.4 0 1 1 9.6 4a6.8 6.8 0 0 0 10.4 10.4z',
    auto: 'M12 4.6a7.4 7.4 0 1 1 0 14.8 7.4 7.4 0 0 1 0-14.8zM12 2.6v2M12 19.4v2M2.6 12h2M19.4 12h2',
    label: 'M4.4 6.2h9.6l5.6 5.8-5.6 5.8H4.4zM8.6 12v.2',
    bookmark: 'M7 4.4h10v15.2l-5-3.6-5 3.6z',
    upload: 'M12 15.6V4.4M8 8.4l4-4 4 4M5 19.6h14',
    check_circle: 'M12 4.4a7.6 7.6 0 1 1 0 15.2 7.6 7.6 0 0 1 0-15.2M8.4 12.2l2.6 2.6 4.6-5.2',
    error: 'M12 4.4a7.6 7.6 0 1 1 0 15.2 7.6 7.6 0 0 1 0-15.2M12 8.4v4.4M12 15.6v.2',
  };
  const FILL = new Set(['play', 'heart_fill', 'bolt', 'sparkle', 'next', 'prev', 'bookmark']);

  function svg(name, size) {
    const d = P[name];
    if (!d) return '';
    const s = size || 20;
    const fill = FILL.has(name) ? 'currentColor' : 'none';
    const stroke = FILL.has(name) ? 'none' : 'currentColor';
    return `<svg viewBox="0 0 24 24" width="${s}" height="${s}" fill="${fill}" stroke="${stroke}"
      stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" style="display:block">` +
      d.split('M').filter(Boolean).map(seg => `<path d="M${seg}"/>`).join('') + '</svg>';
  }

  function renderIcons(scope) {
    (scope || document).querySelectorAll('[data-ic]').forEach(el => {
      if (el.dataset.done) return;
      el.dataset.done = '1';
      const nm = el.dataset.ic;
      const sz = el.dataset.sz ? +el.dataset.sz : null;
      const html = svg(nm, sz);
      const span = document.createElement('span');
      span.className = (el.className || 'ic');
      span.style.display = 'grid';
      span.style.placeItems = 'center';
      if (sz) { span.style.width = sz + 'px'; span.style.height = sz + 'px'; }
      // 其余 data-* 属性必须搬到替换后的元素上——否则同时挂着 data-sheet /
      // data-close 的按钮会「图标正常但点了没反应」（2026-09-21 实测踩过）。
      // done 也要搬：不搬的话二次 renderIcons 会把已渲染的 span 再包一层
      // （节点被换掉 = 挂在其上的监听器静默失效）
      for (const k of Object.keys(el.dataset)) {
        if (k !== 'ic' && k !== 'sz') span.dataset[k] = el.dataset[k];
      }
      if (el.getAttribute('title')) span.setAttribute('title', el.getAttribute('title'));
      span.innerHTML = html;
      el.replaceWith(span);
      if (el.dataset.ic === 'heart_fill') span.style.color = 'var(--primary)';
    });
  }


  /* ============================================================
     全局外观状态（主题色 + 背景图 + 四个旋钮）
     —— 对齐 lib/models/common/theme/theme_color_type.dart（28 色）
       与 lib/utils/app_background.dart / storage_pref.dart 的默认值
     状态存 localStorage（跨页持久）：任何页面改动 → 所有页面跟着变。
     对外 API：DS.palette / DS.appearance.{get,setColor,setBg,reset,apply}
     另挂一个「外观」浮钮（右上角，与日/夜同排）供任意页试色。
     ============================================================ */
  // 28 色：0-15 纯色、16-27 渐变（第 3 位为渐变第二档，null=无渐变）
  const PALETTE = [
    ['#E23E2B', '影院红', null], ['#5CB67B', '绿色', null], ['#FF7299', '粉红色', null],
    ['#F44336', '红色', null], ['#FF9800', '橙色', null], ['#FFC107', '琥珀色', null],
    ['#009688', '青色', null], ['#00BCD4', '蓝绿色', null], ['#03A9F4', '浅蓝色', null],
    ['#2196F3', '蓝色', null], ['#3F51B5', '靛蓝色', null], ['#9C27B0', '紫色', null],
    ['#673AB7', '深紫色', null], ['#607D8B', '蓝灰色', null], ['#795548', '棕色', null],
    ['#9E9E9E', '灰色', null],
    ['#FF512F', '落日焰火', '#F09819'], ['#7F00FF', '紫夜霓虹', '#E100FF'],
    ['#36D1DC', '海洋蓝青', '#5B86E5'], ['#11998E', '森野晨绿', '#38EF7D'],
    ['#FC466B', '樱粉流光', '#3F5EFB'], ['#F2994A', '琥珀黄昏', '#F2C94C'],
    ['#FF9A9E', '蜜桃仙境', '#FECFEF'], ['#2193B0', '蔚蓝海岸', '#6DD5FA'],
    ['#EB3349', '红枫晚霞', '#F45627'], ['#1E3C72', '星空深蓝', '#2A5298'],
    ['#A18CD1', '香芋奶紫', '#FBC2EB'], ['#134E5E', '青柠苏打', '#71B280'],
  ];
  // 6 张内置渐变背景：名单/色值/方向照 lib/utils/app_background.dart 的
  // kBuiltinBackgrounds（topCenter→bottomCenter 竖向渐变）；isDark 项在夜场自动垫暗
  const BG_GRADIENTS = [
    ['晨雾纸白', 'linear-gradient(180deg,#F7F3EC,#E7DFD0)', false],
    ['暗夜蓝黑', 'linear-gradient(180deg,#232B3A,#0D1119)', true],
    ['暮色暖橙', 'linear-gradient(180deg,#FFE9D6,#FFA98A)', false],
    ['海雾青蓝', 'linear-gradient(180deg,#E3F2F9,#89B9D8)', false],
    ['紫霞', 'linear-gradient(180deg,#EDE4FA,#9C84E6)', false],
    ['森野晨绿', 'linear-gradient(180deg,#E6F3E6,#8CC998)', false],
  ];
  // 21 张内置图片：真实资源 assets/bg/NN.webp 不进原型 → 用可区分占位渐变代替
  const BG_IMAGES = Array.from({ length: 21 }, (_, i) => {
    const h = Math.round((i * 360) / 21);
    return ['内置图 ' + String(i + 1).padStart(2, '0') + '（占位）',
      'linear-gradient(' + (140 + (i % 4) * 15) + 'deg, hsl(' + h + ' 38% 88%), hsl(' + ((h + 40) % 360) + ' 34% 62%))'];
  });
  // 默认值 = 代码默认：bgType=image / bgImageIndex=4 / 不透明度 1.0 / 模糊 0 / 蒙层 0.30
  // / 玻璃质感 true / 玻璃浓度 0.60；主题色 index 16「落日焰火」
  const APPEARANCE_DEFAULT = {
    tc: 16,
    bg: { type: 'image', idx: 4, grad: 0, opacity: 1.0, blur: 0, dim: 0.30, glass: true, glassOpacity: 0.60 },
  };
  const K_TC = 'ds-theme-color', K_BG = 'ds-bg';

  function loadAppearance() {
    const a = JSON.parse(JSON.stringify(APPEARANCE_DEFAULT));
    try {
      const tc = localStorage.getItem(K_TC);
      if (tc != null) a.tc = Math.max(0, Math.min(PALETTE.length - 1, parseInt(tc, 10) || 0));
      const bg = localStorage.getItem(K_BG);
      if (bg) Object.assign(a.bg, JSON.parse(bg));
    } catch (e) {}
    try {
      const q = new URLSearchParams(location.search);
      const tc = q.get('tc');
      if (tc != null) a.tc = Math.max(0, Math.min(PALETTE.length - 1, parseInt(tc, 10) || 0));
      const bgt = q.get('bg');
      if (bgt === 'none' || bgt === 'image' || bgt === 'gradient') a.bg.type = bgt;
    } catch (e) {}
    return a;
  }
  // 夜场提亮：色相不动、饱和度 ×0.9、Lightness 拉到 >=0.62（对齐 AppColors.resolvePrimary）
  function resolvePrimary(hex, isNight) {
    if (!isNight) return hex;
    const r = parseInt(hex.slice(1, 3), 16) / 255, g = parseInt(hex.slice(3, 5), 16) / 255, b = parseInt(hex.slice(5, 7), 16) / 255;
    const max = Math.max(r, g, b), min = Math.min(r, g, b);
    let h = 0, sat = 0; const l = (max + min) / 2;
    if (max !== min) {
      const d = max - min;
      sat = l > 0.5 ? d / (2 - max - min) : d / (max + min);
      h = max === r ? ((g - b) / d + (g < b ? 6 : 0)) : max === g ? (b - r) / d + 2 : (r - g) / d + 4;
      h /= 6;
    }
    sat = Math.max(0, sat * 0.9);
    const L = Math.max(0.62, l);
    const q2 = L < 0.5 ? L * (1 + sat) : L + sat - L * sat, p2 = 2 * L - q2;
    const f = t => { t = t < 0 ? t + 1 : t > 1 ? t - 1 : t;
      return t < 1 / 6 ? p2 + (q2 - p2) * 6 * t : t < 1 / 2 ? q2 : t < 2 / 3 ? p2 + (q2 - p2) * (2 / 3 - t) * 6 : p2; };
    const to = x => Math.round(x * 255).toString(16).padStart(2, '0');
    return '#' + to(f(h + 1 / 3)) + to(f(h)) + to(f(h - 1 / 3));
  }
  function bgLayerOf(bg) {
    if (bg.type === 'none') return null;
    if (bg.type === 'gradient') return BG_GRADIENTS[bg.grad % BG_GRADIENTS.length][1];
    return BG_IMAGES[bg.idx % BG_IMAGES.length][1]; // image / custom 均用占位（无真实资源）
  }
  function applyAppearance() {
    const a = loadAppearance();
    const isNight = root.dataset.theme === 'night';
    const [hex, , grad2] = PALETTE[a.tc];
    const p = resolvePrimary(hex, isNight);
    root.style.setProperty('--primary', p);
    root.style.setProperty('--primary-grad',
      grad2 ? 'linear-gradient(135deg, ' + p + ', ' + resolvePrimary(grad2, isNight) + ')' : p);
    const layer = bgLayerOf(a.bg);
    const on = !!layer && a.bg.opacity > 0.02;
    // 蒙层 = 上下渐变（stops 0/.45/1，alpha ×0.5/1/1.35，底沉顶透）；
    // 基色 0.14 + bgDim×0.62，夜场黑幕 ×1.25（对齐 AppBackground._scrim / 渐变蒙层）
    const dim = (0.14 + a.bg.dim * 0.62) * (isNight ? 1.25 : 1);
    const scrim = x => (isNight ? 'rgba(0,0,0,' : 'rgba(255,255,255,') + Math.min(0.95, dim * x) + ')';
    const veilGrad = 'linear-gradient(180deg, ' + scrim(0.5) + ' 0%, ' + scrim(1) + ' 45%, ' + scrim(1.35) + ' 100%)';
    document.querySelectorAll('.phone').forEach(ph => {
      let wall = ph.querySelector(':scope > .bgwall'), veilEl = ph.querySelector(':scope > .bgveil');
      if (!wall) { wall = document.createElement('div'); wall.className = 'bgwall'; ph.insertBefore(wall, ph.firstChild); }
      if (!veilEl) { veilEl = document.createElement('div'); veilEl.className = 'bgveil'; ph.insertBefore(veilEl, wall.nextSibling); }
      ph.dataset.bg = on ? 'on' : 'off';
      ph.dataset.glass = a.bg.glass ? 'on' : 'off';
      if (on) wall.style.backgroundImage = layer;
      wall.style.opacity = String(a.bg.opacity);
      wall.style.filter = a.bg.blur > 0 ? 'blur(' + a.bg.blur + 'px)' : 'none';
      veilEl.style.background = veilGrad;
      ph.style.setProperty('--glass-alpha', String(a.bg.glassOpacity));
    });
    const cur = document.querySelector('.ap-cur');
    if (cur) cur.textContent = PALETTE[a.tc][1];
    document.querySelectorAll('.ap-dot').forEach(d => d.classList.toggle('on', +d.dataset.i === a.tc));
    return a;
  }
  function saveAppearance(a) {
    try { localStorage.setItem(K_TC, String(a.tc)); localStorage.setItem(K_BG, JSON.stringify(a.bg)); } catch (e) {}
  }
  const appearance = {
    get: loadAppearance,
    palette: () => PALETTE,
    gradients: () => BG_GRADIENTS,
    images: () => BG_IMAGES,
    defaults: () => JSON.parse(JSON.stringify(APPEARANCE_DEFAULT)),
    setColor(i) { const a = loadAppearance(); a.tc = Math.max(0, Math.min(PALETTE.length - 1, i)); saveAppearance(a); return applyAppearance(); },
    setBg(patch) { const a = loadAppearance(); Object.assign(a.bg, patch); saveAppearance(a); return applyAppearance(); },
    reset() { const a = JSON.parse(JSON.stringify(APPEARANCE_DEFAULT)); saveAppearance(a); return applyAppearance(); },
    apply: applyAppearance,
  };
  /** 右上角「外观」浮钮 + 面板（与日/夜切换同排；任意页可用） */
  function mountAppearancePanel() {
    const wrap = document.querySelector('.theme-toggle') || (() => {
      const d = document.createElement('div'); d.className = 'theme-toggle'; document.body.appendChild(d); return d;
    })();
    const btn = document.createElement('button');
    btn.textContent = '外观';
    btn.className = 'ap-open';
    wrap.appendChild(btn);
    const panel = document.createElement('div');
    panel.className = 'ap-panel hidden';
    document.body.appendChild(panel);
    function paintPanel() {
      const a = loadAppearance();
      const dots = PALETTE.map((c, i) =>
        '<span class="ap-dot' + (i === a.tc ? ' on' : '') + '" data-i="' + i + '" title="' + c[1] + '" style="background:' +
        (c[2] ? 'linear-gradient(135deg,' + c[0] + ',' + c[2] + ')' : c[0]) + '"></span>').join('');
      const bgs = [['none', '无'], ['gradient', '内置渐变'], ['image', '内置图片'], ['custom', '自定义']]
        .map(([k, n]) => '<span class="ap-chip' + (a.bg.type === k ? ' on' : '') + '" data-bg="' + k + '">' + n + '</span>').join('');
      const thumbs = a.bg.type === 'gradient'
        ? BG_GRADIENTS.map((g, i) => '<span class="ap-thumb' + (i === a.bg.grad ? ' on' : '') + '" data-grad="' + i + '" title="' + g[0] + '" style="background:' + g[1] + '"></span>').join('')
        : a.bg.type === 'image' || a.bg.type === 'custom'
          ? BG_IMAGES.map((g, i) => '<span class="ap-thumb' + (i === a.bg.idx ? ' on' : '') + '" data-img="' + i + '" title="' + g[0] + '" style="background:' + g[1] + '"></span>').join('')
          : '<span class="ap-note">未启用背景图</span>';
      panel.innerHTML =
        '<div class="ap-hd">外观 <span class="ap-cur"></span><span class="ap-x" title="关闭">✕</span></div>' +
        '<div class="ap-lb">主题色（28 色 · 与代码 colorThemeTypes 同序）</div>' +
        '<div class="ap-grid">' + dots + '</div>' +
        '<div class="ap-lb">背景来源</div><div class="ap-chips">' + bgs + '</div>' +
        '<div class="ap-thumbs">' + thumbs + '</div>' +
        '<div class="ap-row"><span>不透明度</span><input type="range" class="ap-r" data-bg-key="opacity" min="0" max="1" step="0.05" value="' + a.bg.opacity + '"><b class="ap-v">' + Math.round(a.bg.opacity * 100) + '%</b></div>' +
        '<div class="ap-row"><span>模糊 σ</span><input type="range" class="ap-r" data-bg-key="blur" min="0" max="30" step="2" value="' + a.bg.blur + '"><b class="ap-v">' + (a.bg.blur || '关') + '</b></div>' +
        '<div class="ap-row"><span>蒙层浓度</span><input type="range" class="ap-r" data-bg-key="dim" min="0" max="0.7" step="0.05" value="' + a.bg.dim + '"><b class="ap-v">' + Math.round(a.bg.dim * 100) + '%</b></div>' +
        '<div class="ap-row"><span>玻璃质感</span><span class="switch' + (a.bg.glass ? ' on' : '') + '" data-glass></span></div>' +
        '<div class="ap-row"><span>玻璃浓度</span><input type="range" class="ap-r" data-bg-key="glassOpacity" min="0.3" max="0.85" step="0.05" value="' + a.bg.glassOpacity + '"><b class="ap-v">' + Math.round(a.bg.glassOpacity * 100) + '%</b></div>' +
        '<div class="ap-foot"><span class="ap-chip" data-reset>恢复默认</span><span class="ap-note">默认 = 落日焰火 + 内置图 05 + 蒙层 30%（与代码一致）</span></div>';
      if (window.DS && DS.renderIcons) DS.renderIcons(panel);
      panel.querySelector('.ap-x').onclick = () => panel.classList.add('hidden');
      panel.querySelectorAll('.ap-dot').forEach(d => d.onclick = () => { appearance.setColor(+d.dataset.i); paintPanel(); });
      panel.querySelectorAll('[data-bg]').forEach(c => c.onclick = () => { appearance.setBg({ type: c.dataset.bg }); paintPanel(); });
      panel.querySelectorAll('[data-grad]').forEach(t => t.onclick = () => { appearance.setBg({ type: 'gradient', grad: +t.dataset.grad }); paintPanel(); });
      panel.querySelectorAll('[data-img]').forEach(t => t.onclick = () => { appearance.setBg({ type: 'image', idx: +t.dataset.img }); paintPanel(); });
      panel.querySelectorAll('.ap-r').forEach(r => r.oninput = () => { appearance.setBg({ [r.dataset.bgKey]: +r.value }); paintPanel(); });
      const gl = panel.querySelector('[data-glass]');
      gl.onclick = () => { appearance.setBg({ glass: !loadAppearance().bg.glass }); paintPanel(); };
      panel.querySelector('[data-reset]').onclick = () => { appearance.reset(); paintPanel(); };
    }
    btn.onclick = () => { paintPanel(); panel.classList.toggle('hidden'); };
    paintPanel();
  }

  // 主题
  const root = document.documentElement;
  function applyTheme(t) {
    root.dataset.theme = t;
    document.querySelectorAll('.theme-toggle button').forEach(b => b.classList.toggle('on', b.dataset.set === t));
    try { localStorage.setItem('ds-theme', t); } catch (e) {}
    // 日/夜切换会改主色提亮与蒙层倍率 → 同步外观
    try { if (typeof applyAppearance === 'function') applyAppearance(); } catch (e) {}
  }
  function mountToggle() {
    const box = document.createElement('div');
    box.className = 'theme-toggle';
    box.innerHTML = `<button data-set="day">日场</button><button data-set="night">夜场</button>`;
    document.body.appendChild(box);
    box.querySelectorAll('button').forEach(b => b.onclick = () => applyTheme(b.dataset.set));
  }

  // 声明式交互
  function wire() {
    // data-tab="group" → 同组互斥高亮；data-panel 联动
    document.querySelectorAll('.tabbar').forEach(bar => {
      bar.querySelectorAll('.tab').forEach(t => {
        t.onclick = () => {
          bar.querySelectorAll('.tab').forEach(x => x.classList.remove('on'));
          t.classList.add('on');
          const target = t.dataset.panel;
          if (target) {
            document.querySelectorAll('[data-panel-id]').forEach(p => {
              p.classList.toggle('hidden', p.dataset.panelId !== target);
            });
          }
        };
      });
    });
    // 底栏 / 分段 chips
    document.querySelectorAll('.navbar, .chips, .segmented').forEach(bar => {
      bar.querySelectorAll('.nav-item, .chip, .seg').forEach(t => {
        t.onclick = () => {
          bar.querySelectorAll('.nav-item, .chip, .seg').forEach(x => x.classList.remove('active', 'on'));
          t.classList.add(t.classList.contains('nav-item') ? 'active' : 'on');
        };
      });
    });
    // 开关
    document.querySelectorAll('.switch').forEach(s => s.onclick = (e) => { e.stopPropagation(); s.classList.toggle('on'); });
    // 弹层：data-sheet="id" 打开；data-close 关闭
    document.querySelectorAll('[data-sheet]').forEach(el => {
      el.onclick = (e) => {
        e.stopPropagation();
        const s = document.getElementById(el.dataset.sheet);
        if (s) s.classList.remove('hidden');
      };
    });
    document.querySelectorAll('[data-close]').forEach(el => {
      el.onclick = (e) => {
        e.stopPropagation();
        // 两种弹层都要认：.sheet-mask（底部升入）与 .dialog-mask（居中二次确认）。
        // 此前只认 sheet-mask，导致各页 .dialog-mask 里的「取消」点了没反应
        const s = el.closest('.sheet-mask, .dialog-mask');
        if (s) s.classList.add('hidden');
      };
    });
    document.querySelectorAll('.sheet-mask, .dialog-mask').forEach(m => {
      m.onclick = (e) => { if (e.target === m) m.classList.add('hidden'); };
    });
    // 播放器：点画面切控制层
    document.querySelectorAll('.player').forEach(p => {
      p.querySelectorAll('.toggle-ctrl').forEach(el => {
        el.onclick = (e) => {
          e.stopPropagation();
          const layer = p.querySelector('.ctrl-layer');
          if (layer) layer.classList.toggle('hidden');
        };
      });
      p.onclick = () => {
        const layer = p.querySelector('.ctrl-layer');
        if (layer) layer.classList.toggle('hidden');
      };
    });
  }

  document.addEventListener('DOMContentLoaded', () => {
    mountToggle();
    // 主题优先级：URL 参数 ?theme=night（便于分享指定主题的链接）> localStorage > 页面默认
    let qs = null;
    try { qs = new URLSearchParams(location.search).get('theme'); } catch (e) {}
    let saved = null;
    try { saved = localStorage.getItem('ds-theme'); } catch (e) {}
    const t = (qs === 'night' || qs === 'day') ? qs : (saved || root.dataset.theme || 'day');
    applyTheme(t);
    applyAppearance();          // 主题色 + 背景（全局状态，跨页持久）
    mountAppearancePanel();     // 右上角「外观」浮钮（与日/夜同排）
    renderIcons();
    wire();
  });
  window.DS = { renderIcons, applyTheme, icon: svg, palette: PALETTE, appearance };
})();
