'use strict';

function logLine(text) {
  var el = document.getElementById('log');
  el.textContent += text + '\n';
  ant.log(text);
}

function showError(tag, error) {
  logLine(tag + ' 失败：code=' + (error && error.code) +
    ' message=' + (error && error.message));
}

window.addEventListener('DOMContentLoaded', async function () {
  try {
    var info = await ant.env.getSystemInfo();
    document.getElementById('info').textContent =
      '宿主：' + info.appName + '，sdk=' + info.sdkVersion +
      '，platform=' + info.platform + '，appId=' + info.appId;
    logLine('getSystemInfo ok: ' + JSON.stringify(info));
  } catch (e) {
    showError('getSystemInfo', e);
  }

  document.getElementById('btnStorage').addEventListener('click', async function () {
    try {
      await ant.storage.set('hello_at', new Date().toISOString());
      var value = await ant.storage.get('hello_at');
      var obj = await ant.storage.getJSON('hello_obj', null);
      await ant.storage.setJSON('hello_obj', { seen: (obj && obj.seen || 0) + 1 });
      logLine('storage ok: hello_at=' + value);
      await ant.ui.toast('已写入存储');
    } catch (e) { showError('storage', e); }
  });

  document.getElementById('btnSheet').addEventListener('click', async function () {
    try {
      var index = await ant.ui.actionSheet(['选项一', '选项二']);
      logLine('actionSheet ok: index=' + index);
    } catch (e) { showError('actionSheet', e); }
  });

  document.getElementById('btnConfirm').addEventListener('click', async function () {
    try {
      var ok = await ant.ui.confirm({ title: '确认', content: '点确定或取消' });
      logLine('confirm ok: ' + ok);
    } catch (e) { showError('confirm', e); }
  });

  document.getElementById('btnSource').addEventListener('click', async function () {
    try {
      var sites = await ant.source.list();
      logLine('source.list 意外成功：' + JSON.stringify(sites));
    } catch (e) { showError('source.list（预期 NOT_IMPLEMENTED）', e); }
  });

  document.getElementById('btnPlayer').addEventListener('click', async function () {
    try {
      await ant.player.open({ url: 'https://example.com/v.mp4' });
      logLine('player.open 意外成功');
    } catch (e) { showError('player.open（预期 PERMISSION_DENIED）', e); }
  });
});
