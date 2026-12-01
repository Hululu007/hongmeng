# DR2 适配包同步脚本（docs/plugin/DR2-OPT-DESIGN.md W1）。
# 开发源 = packages/test/lib/，运行时真身 = assets/qjs/drpy2/（随 APK 打包）。
# 改适配包只改 packages/test/lib，然后跑本脚本同步；test/dr2_assets_sync_test.dart
# 会在 CI/本地测试中拦截两侧漂移。
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$src = Join-Path $repo 'packages/test/lib'
$dst = Join-Path $repo 'assets/qjs/drpy2'

# packages/test/lib 文件名 → asset 文件名（assets 侧避免中文文件名；
# 与 QjsPluginManager.ensureBundledDrpy2 的 files 表同序同集）
$map = [ordered]@{
  'drpy2.min.js'       = 'drpy2.min.js'
  'jinja.js'           = 'jinja.js'
  '模板.js'             = 'template.js'
  'htmlParser.js'      = 'htmlParser.js'
  'crypto-d2.min.js'   = 'crypto-d2.min.js'
  'jsencrypt-d2.min.js' = 'jsencrypt-d2.min.js'
  'jsonpathplus.min.js' = 'jsonpathplus.min.js'
  'url_join.js'        = 'url_join.js'
  'json5.umd.js'       = 'json5.umd.js'
}

foreach ($entry in $map.GetEnumerator()) {
  $from = Join-Path $src $entry.Key
  $to = Join-Path $dst $entry.Value
  if (-not (Test-Path $from)) { throw "缺开发源文件: $from" }
  Copy-Item $from $to -Force
  $a = (Get-FileHash $from -Algorithm MD5).Hash
  $b = (Get-FileHash $to -Algorithm MD5).Hash
  $mark = if ($a -eq $b) { 'OK ' } else { 'FAIL' }
  Write-Host ("[{0}] {1} -> assets/qjs/drpy2/{2}  md5={3}" -f $mark, $entry.Key, $entry.Value, $a.Substring(0, 8))
}
Write-Host "`n同步完成。注意：assets 变更后需全量重装 debug 包（热重载不更新 assets）；"
Write-Host "真机旧解压缓存由 .bundled marker 指纹自动失效（ensureBundledDrpy2）。"
