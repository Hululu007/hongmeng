/*
 * Node 环境探针 demo（SERVICE-DEMO-DESIGN.md §2.1）
 * 由「一键创建演示服务」覆盖写到 sdcard/dsplayer/server/node/demo/index.js，
 * 随 node-demo 服务启动：单页探针 HTML，展示 Node 版本/架构/内存，
 * 并经 PHP_PATH（服务 env 注入的 __plugin:php__ 展开路径）执行 php -v 探测 PHP 版本。
 */
'use strict';
const http = require('http');
const os = require('os');
const { execFile } = require('child_process');

// --port <n>：与服务配置的 portField(--port) 对齐——探活/卡片端口徽标/「打开 Web」
// 地址都从启动参数解析这一个数字（单一事实源）
let port = 1000;
const i = process.argv.indexOf('--port');
if (i > -1 && +process.argv[i + 1] > 0) port = +process.argv[i + 1];

// PHP 探测：PHP_PATH 未注入 = 未装 php 插件 → 探针页该栏显示「未安装（可选）」；
// 结果缓存 30s，避免每次请求都 spawn 子进程
let phpCache = { at: 0, ver: null };
function phpVersion(cb) {
  const bin = process.env.PHP_PATH || process.env.PHP_BIN;
  if (!bin) return cb(null);
  if (Date.now() - phpCache.at < 30000) return cb(phpCache.ver);
  execFile(bin, ['-v'], { timeout: 3000, env: process.env }, (err, out) => {
    const ver = err || !out ? null : (out.match(/PHP ([\d.]+)/) || [])[1] || null;
    phpCache = { at: Date.now(), ver };
    cb(ver);
  });
}

function esc(s) {
  return String(s).replace(/[&<>"]/g, (c) =>
    ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
}

function render(info) {
  const row = (name, desc, value, ok) =>
    '<div class="row"><span class="st ' + (ok ? 'ok' : 'no') + '"></span>' +
    '<span class="k"><b>' + name + '</b><small>' + desc + '</small></span>' +
    '<span class="v' + (ok ? '' : ' dim') + '">' + esc(value) + '</span></div>';
  return '<!DOCTYPE html><html lang="zh-CN"><head><meta charset="utf-8">' +
    '<meta name="viewport" content="width=device-width,initial-scale=1">' +
    '<title>环境探针</title><style>' +
    'body{margin:0;padding:16px;font-family:system-ui,"HarmonyOS Sans SC",sans-serif;' +
    'background:linear-gradient(160deg,#faf6f5,#fff);color:#1C1A1A;}' +
    '.probe{max-width:360px;margin:0 auto;}' +
    'h2{font-size:17px;margin:0 0 2px;} .sub{font-size:11.5px;color:#8A7B7A;margin-bottom:14px;}' +
    '.row{display:flex;align-items:center;gap:10px;background:#fff;border-radius:14px;' +
    'box-shadow:0 1px 3px rgba(0,0,0,.06);padding:12px 14px;margin-bottom:8px;}' +
    '.st{width:9px;height:9px;border-radius:50%;flex:none;}' +
    '.st.ok{background:#2E7D32;} .st.no{background:#C9BDBB;}' +
    '.k{flex:1;} .k small{display:block;font-size:10.5px;color:#8A7B7A;margin-top:1px;}' +
    '.k b{font-size:13.5px;} .v{font-size:13px;font-weight:700;font-family:monospace;color:#A63A2F;}' +
    '.v.dim{color:#8A7B7A;font-weight:400;font-size:12px;}' +
    '.tip{font-size:11px;color:#8A7B7A;margin-top:10px;line-height:1.6;}' +
    '</style></head><body><div class="probe">' +
    '<h2>🩺 环境探针</h2><div class="sub">由 DsPlayer 服务驱动 · 页面即你的服务输出</div>' +
    row('Node.js', '探针页由它驱动', info.node, true) +
    row('设备架构', 'process.arch', info.arch, true) +
    row('CPU / 内存', 'os.cpus / totalmem',
        (info.cpus ? info.cpus + ' 核 · ' : '') + info.mem, true) +
    (info.php
      ? row('PHP', 'exec php -v（PHP_PATH 注入生效）', info.php, true)
      : row('PHP', '未安装 PHP 插件（可选）', '未安装', false)) +
    row('服务运行时长', 'process.uptime', info.uptime, true) +
    '<div class="tip">这个页面就是 index.js 输出的 —— 改脚本、重启服务，页面就变。</div>' +
    '</div></body></html>';
}

http.createServer((req, res) => {
  phpVersion((php) => {
    const info = {
      node: process.version,
      arch: process.arch,
      cpus: os.cpus().length || null,
      mem: Math.round(os.totalmem() / 1048576) + ' MB',
      php,
      uptime: Math.round(process.uptime()) + 's',
    };
    res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
    res.end(render(info));
  });
}).listen(port, '127.0.0.1', () => {
  console.log('probe on 127.0.0.1:' + port);
});
