'use strict';

// S2 数据桥验收样包：source.* 全链真调 + player.open + request。
// 每一步的结果与错误都进日志区，真机验收时对照 S2 报告的
// 「样包全链」一节逐项核。

var state = {
  siteKey: '',
  tid: '',
  page: 1,
  mode: 'home', // home | category | search
  wd: '',
  detail: null,
  lineIndex: 0,
  lastPlay: null,
};

function el(id) { return document.getElementById(id); }

function logLine(text) {
  el('log').textContent += text + '\n';
  if (window.ant && ant.log) ant.log(text);
}

function showError(tag, error) {
  logLine(tag + ' 失败：code=' + (error && error.code) +
    ' message=' + (error && error.message));
}

function siteKey() { return state.siteKey; }

function renderCards(list, append) {
  var grid = el('grid');
  if (!append) grid.innerHTML = '';
  (list || []).forEach(function (vod) {
    var card = document.createElement('div');
    card.className = 'card';
    var img = document.createElement('img');
    img.src = vod.vod_pic || '';
    img.alt = '';
    var t = document.createElement('div');
    t.className = 't';
    t.textContent = vod.vod_name || vod.vod_id;
    var r = document.createElement('div');
    r.className = 'r';
    r.textContent = vod.vod_remarks || '';
    card.appendChild(img);
    card.appendChild(t);
    card.appendChild(r);
    card.addEventListener('click', function () { openDetail(vod); });
    grid.appendChild(card);
  });
  el('btnMore').classList.toggle('hidden', !state.hasMore);
}

async function loadHome() {
  state.mode = 'home';
  state.page = 1;
  el('listTitle').textContent = '首页推荐';
  var home = await ant.source.home(siteKey());
  logLine('source.home ok：分类 ' + (home.class || []).length +
    ' 个，推荐 ' + (home.list || []).length + ' 条');
  var box = el('classes');
  box.innerHTML = '';
  (home.class || []).forEach(function (c) {
    var b = document.createElement('button');
    b.textContent = c.type_name;
    b.addEventListener('click', function () { loadCategory(c.type_id, c.type_name); });
    box.appendChild(b);
  });
  state.hasMore = false;
  renderCards(home.list, false);
}

async function loadCategory(tid, name) {
  state.mode = 'category';
  state.tid = tid;
  state.page = 1;
  el('listTitle').textContent = '分类：' + name;
  var res = await ant.source.category({ siteKey: siteKey(), tid: tid, page: 1 });
  logLine('source.category ok：' + (res.list || []).length +
    ' 条，hasMore=' + res.hasMore);
  state.hasMore = !!res.hasMore;
  renderCards(res.list, false);
}

async function loadMore() {
  state.page += 1;
  var res;
  if (state.mode === 'category') {
    res = await ant.source.category({ siteKey: siteKey(), tid: state.tid, page: state.page });
  } else if (state.mode === 'search') {
    res = await ant.source.search({ siteKey: siteKey(), wd: state.wd, page: state.page });
  } else {
    return;
  }
  logLine('翻页 ok：page=' + res.page + ' 新增 ' + (res.list || []).length + ' 条');
  state.hasMore = !!res.hasMore;
  renderCards(res.list, true);
}

async function doSearch() {
  var wd = el('wd').value.trim();
  if (!wd) return;
  state.mode = 'search';
  state.wd = wd;
  state.page = 1;
  el('listTitle').textContent = '搜索：' + wd;
  var res = await ant.source.search({ siteKey: siteKey(), wd: wd, page: 1 });
  logLine('source.search ok：' + (res.list || []).length + ' 条');
  state.hasMore = !!res.hasMore;
  renderCards(res.list, false);
}

function renderEpisodes() {
  var d = state.detail;
  var from = d.vod_play_from || [];
  var urls = d.vod_play_url || [];
  var lineBox = el('lines');
  lineBox.innerHTML = '';
  from.forEach(function (name, i) {
    var b = document.createElement('button');
    b.textContent = name || ('线路' + (i + 1));
    if (i === state.lineIndex) b.className = 'on';
    b.addEventListener('click', function () {
      state.lineIndex = i;
      renderEpisodes();
    });
    lineBox.appendChild(b);
  });
  var epBox = el('episodes');
  epBox.innerHTML = '';
  var line = urls[state.lineIndex] || '';
  line.split('#').filter(Boolean).forEach(function (ep) {
    var idx = ep.lastIndexOf('$');
    var name = idx >= 0 ? ep.slice(0, idx) : ep;
    var id = idx >= 0 ? ep.slice(idx + 1) : ep;
    var b = document.createElement('button');
    b.textContent = name;
    b.addEventListener('click', function () {
      playEpisode(from[state.lineIndex] || '', id, name);
    });
    epBox.appendChild(b);
  });
}

async function openDetail(vod) {
  try {
    var d = await ant.source.detail({ siteKey: siteKey(), id: vod.vod_id });
    if (!d || !d.vod_id) {
      logLine('source.detail 返回空（源未给详情），回落列表摘要');
      d = vod;
    } else {
      logLine('source.detail ok：线路 ' + (d.vod_play_from || []).length + ' 条');
    }
    state.detail = d;
    state.lineIndex = 0;
    el('detailBox').classList.remove('hidden');
    el('detailTitle').textContent = d.vod_name || vod.vod_name || '';
    el('detailMeta').textContent =
      [d.vod_year, d.vod_area, d.vod_class, d.vod_score].filter(Boolean).join(' · ');
    el('playBox').classList.add('hidden');
    el('btnOpen').classList.add('hidden');
    renderEpisodes();
  } catch (e) { showError('source.detail', e); }
}

async function playEpisode(flag, id, name) {
  try {
    var res = await ant.source.play({ siteKey: siteKey(), flag: flag, id: id });
    state.lastPlay = res;
    logLine('source.play ok（' + name + '）：url=' + res.url +
      ' parse=' + (res.parse || '-') + ' header 键 ' +
      Object.keys(res.header || {}).length + ' 个');
    var box = el('playBox');
    box.classList.remove('hidden');
    box.textContent = JSON.stringify(res, null, 2);
    el('btnOpen').classList.remove('hidden');
  } catch (e) { showError('source.play', e); }
}

async function openPlayer() {
  if (!state.lastPlay) return;
  try {
    var res = await ant.player.open({
      url: state.lastPlay.url,
      title: (state.detail && state.detail.vod_name) || '',
    });
    logLine('player.open 返回：' + JSON.stringify(res));
    var st = await ant.player.getState();
    logLine('player.getState：' + JSON.stringify(st));
  } catch (e) { showError('player.open', e); }
}

async function boot() {
  try {
    var sites = await ant.source.list();
    logLine('source.list ok：' + sites.length + ' 个站点');
    var sel = el('sites');
    sel.innerHTML = '';
    sites.forEach(function (s) {
      var o = document.createElement('option');
      o.value = s.key;
      o.textContent = s.name + '（' + s.type + (s.available ? '' : '，不可用') + '）';
      sel.appendChild(o);
    });
    var first = sites.filter(function (s) { return s.available; })[0] || sites[0];
    if (first) {
      state.siteKey = first.key;
      sel.value = first.key;
      await loadHome();
    }
  } catch (e) { showError('source.list/home', e); }
}

window.addEventListener('DOMContentLoaded', function () {
  el('sites').addEventListener('change', function () {
    // 换站后只重拉首页，不重拉站点表
    state.siteKey = this.value;
    loadHome().catch(function (e) { showError('source.home', e); });
  });
  el('btnReload').addEventListener('click', function () {
    loadHome().catch(function (e) { showError('source.home', e); });
  });
  el('btnSearch').addEventListener('click', function () {
    doSearch().catch(function (e) { showError('source.search', e); });
  });
  el('btnMore').addEventListener('click', function () {
    loadMore().catch(function (e) { showError('翻页', e); });
  });
  el('btnOpen').addEventListener('click', openPlayer);
  el('btnRequest').addEventListener('click', async function () {
    try {
      var res = await ant.request({ url: 'https://example.com/', responseType: 'text' });
      logLine('request ok：status=' + res.statusCode +
        ' byteLength=' + res.byteLength + ' final=' + res.url);
    } catch (e) { showError('request', e); }
  });
  if (window.ant && ant.player && ant.player.onStateChange) {
    ant.player.onStateChange(function (s) {
      logLine('事件 player.stateChange：' + JSON.stringify(s));
    });
    ant.player.onClose(function () { logLine('事件 player.close'); });
  }
  boot();
});
