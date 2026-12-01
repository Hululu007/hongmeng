<?php
/**
 * PHP 环境探针 demo（SERVICE-DEMO-DESIGN.md §2.2）
 * 由「一键创建演示服务」覆盖写到 sdcard/dsplayer/server/php/demo/index.php，
 * 随 php-demo 服务（php -S 0.0.0.0:<端口> -t 本目录）启动：`/` 即本页。
 * 展示 PHP 版本/SAPI/架构/扩展，并经 NODE_BIN（服务 env 注入的
 * __plugin:nodejs__ 展开路径）执行 node -v 探测 Node 版本（对称降级）。
 */
header('Content-Type: text/html; charset=utf-8');

// NODE_BIN 未注入 = 未装 nodejs 插件 → 探针页该栏显示「未安装（可选）」
function node_version(): ?string {
    $bin = getenv('NODE_BIN');
    if (!$bin) return null;
    $out = @shell_exec(escapeshellarg($bin) . ' -v 2>&1');
    if (!is_string($out) || $out === '') return null;
    return (preg_match('/(v[\d.]+)/', $out, $m) === 1) ? $m[1] : null;
}

$node = node_version();
$exts = get_loaded_extensions();
$ok = '<span class="st ok"></span>';
$no = '<span class="st no"></span>';
function row(string $name, string $desc, string $value, bool $ok): string {
    $st = $ok ? '<span class="st ok"></span>' : '<span class="st no"></span>';
    $cls = $ok ? 'v' : 'v dim';
    return '<div class="row">' . $st .
        '<span class="k"><b>' . htmlspecialchars($name) . '</b><small>' .
        htmlspecialchars($desc) . '</small></span><span class="' . $cls . '">' .
        htmlspecialchars($value) . '</span></div>';
}
?>
<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>环境探针</title>
<style>
body{margin:0;padding:16px;font-family:system-ui,"HarmonyOS Sans SC",sans-serif;
  background:linear-gradient(160deg,#faf6f5,#fff);color:#1C1A1A;}
.probe{max-width:360px;margin:0 auto;}
h2{font-size:17px;margin:0 0 2px;} .sub{font-size:11.5px;color:#8A7B7A;margin-bottom:14px;}
.row{display:flex;align-items:center;gap:10px;background:#fff;border-radius:14px;
  box-shadow:0 1px 3px rgba(0,0,0,.06);padding:12px 14px;margin-bottom:8px;}
.st{width:9px;height:9px;border-radius:50%;flex:none;}
.st.ok{background:#2E7D32;} .st.no{background:#C9BDBB;}
.k{flex:1;} .k small{display:block;font-size:10.5px;color:#8A7B7A;margin-top:1px;}
.k b{font-size:13.5px;} .v{font-size:13px;font-weight:700;font-family:monospace;color:#A63A2F;}
.v.dim{color:#8A7B7A;font-weight:400;font-size:12px;}
.tip{font-size:11px;color:#8A7B7A;margin-top:10px;line-height:1.6;}
</style>
</head>
<body>
<div class="probe">
<h2>🩺 环境探针</h2>
<div class="sub">由 DsPlayer 服务驱动 · 页面即你的服务输出</div>
<?= row('PHP', '探针页由它驱动', PHP_VERSION . '（' . php_sapi_name() . '）', true) ?>
<?= row('设备架构', "php_uname('m')", php_uname('m'), true) ?>
<?= row('已加载扩展', 'get_loaded_extensions', count($exts) . ' 个', true) ?>
<?= row('内存占用', 'memory_get_usage', round(memory_get_usage(true) / 1048576, 1) . ' MB', true) ?>
<?php if ($node !== null): ?>
<?= row('Node.js', 'exec node -v（NODE_BIN 注入生效）', $node, true) ?>
<?php else: ?>
<?= row('Node.js', '未安装 Node.js 插件（可选）', '未安装', false) ?>
<?php endif; ?>
<div class="tip">这个页面就是 index.php 输出的 —— 改脚本、重启服务，页面就变。</div>
</div>
</body>
</html>
