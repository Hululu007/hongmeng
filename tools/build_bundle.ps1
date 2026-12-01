# 插件整合包一键打包（docs/plugin/PLUGIN-BUNDLE-DESIGN.md §四）
# 用法：tools\build_bundle.ps1 [-SkipPlugins]
#   -SkipPlugins  跳过四插件 assembleRelease（仅重打整合包，assets 里沿用现有子 APK）
# 流程：四插件 assembleRelease → 子 APK 复制进 bundle assets → bundle assembleRelease
#       → pack/dist/DsPlayer-Plugin-Bundle-<versionName>-arm64.apk
param([switch]$SkipPlugins)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot

# 固定全家桶清单（与 plugin_bundle MainActivity 的 ITEMS 一一对应，新增插件两处各加一行）
$plugins = @(
    @{ dir = "ext/plugin_mpv";    name = "mpv" },
    @{ dir = "ext/plugin_python"; name = "python" },
    @{ dir = "ext/plugin_qjs";    name = "qjs" },
    @{ dir = "ext/plugin_ijk";    name = "ijk" },
    @{ dir = "ext/plugin_agent";  name = "agent" }
)

# binary 插件包（zip 资源，不经安装器——DsPlayer 插件页从已装 bundle 跨包提取导入，
# docs/plugin/BINARY-PLUGIN-DESIGN.md §二；新增 = 此处 +1 行。
# 来源 zip 用 tools/pack_binary_zip.py 产出（源头只读 + 内存增补 + 仅 arm64），
# 打包前先跑：python tools/pack_binary_zip.py <源目录> pack/plugins/<name>-binary.zip）
$binZips = @(
    @{ src = "$root/pack/plugins/mediaProxy-binary.zip"; name = "mediaProxy-binary.zip" },
    # php 运行时 + t4_demo 种子（tools/pack_runtime_zip.py 产出，pack/dist 直取）
    @{ src = "$root/pack/dist/DsPlayer-PHP-runtime-plugin-1.3.1-arm64.zip"; name = "php-runtime.zip" }
)

function Find-ReleaseApk([string]$projectDir) {
    $apk = Get-ChildItem "$projectDir/app/build/outputs/apk/release/*-release.apk" -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if (-not $apk) { throw "$projectDir 无 release 产物" }
    return $apk.FullName
}

# 版本双处同步校验（批次 #8 加固：曾把 1.0.4 旧产物打进 bundle 而源码已 1.0.7
# ——APK 内 plugin.json 的 pluginVersion 必须等于工程 versionName，不一致即失败）
function Assert-PluginVersion([string]$apkPath, [string]$projectDir) {
    $gradle = (Select-String -Path "$projectDir/app/build.gradle.kts" -Pattern 'versionName\s*=\s*"([^"]+)"').Matches[0].Groups[1].Value
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [System.IO.Compression.ZipFile]::OpenRead($apkPath)
    try {
        $entry = $zip.GetEntry("assets/plugin.json")
        if ($null -eq $entry) { throw "$apkPath 无 assets/plugin.json" }
        $reader = New-Object System.IO.StreamReader($entry.Open())
        $meta = $reader.ReadToEnd() | ConvertFrom-Json
        $reader.Close()
    } finally { $zip.Dispose() }
    if ($meta.pluginVersion -ne $gradle) {
        throw ("{0}: 插件版本双处不同步 plugin.json={1} vs versionName={2}" -f $apkPath, $meta.pluginVersion, $gradle)
    }
    Write-Host ("  版本校验通过：pluginVersion={0}" -f $meta.pluginVersion)
}

if (-not $SkipPlugins) {
    foreach ($p in $plugins) {
        Write-Host "==> $($p.dir) assembleRelease"
        Push-Location "$root/$($p.dir)"
        try { ./gradlew assembleRelease --console=plain -q } finally { Pop-Location }
        $apk = Find-ReleaseApk "$root/$($p.dir)"
        Assert-PluginVersion $apk "$root/$($p.dir)"
        Copy-Item $apk "$root/ext/plugin_bundle/app/src/main/assets/plugins/$($p.name).apk" -Force
        Write-Host ("  → assets/plugins/{0}.apk  ({1:N0} KB)" -f $p.name, ((Get-Item $apk).Length / 1KB))
    }
}

# binary zip 无论是否 -SkipPlugins 都刷新（来源是现成产物，无构建步骤）
foreach ($z in $binZips) {
    if (-not (Test-Path $z.src)) { throw "binary 插件包缺失：$($z.src)（请先产出该 zip）" }
    Copy-Item $z.src "$root/ext/plugin_bundle/app/src/main/assets/plugins/$($z.name)" -Force
    Write-Host ("  → assets/plugins/{0}  ({1:N0} KB)" -f $z.name, ((Get-Item $z.src).Length / 1KB))
}

Write-Host "==> plugin_bundle assembleRelease"
Push-Location "$root/ext/plugin_bundle"
try { ./gradlew assembleRelease --console=plain -q } finally { Pop-Location }
$bundleApk = Find-ReleaseApk "$root/ext/plugin_bundle"

$meta = Get-Content "$root/ext/plugin_bundle/app/build/outputs/apk/release/output-metadata.json" -Raw | ConvertFrom-Json
$ver = $meta.elements[0].versionName

$dest = "$root/pack/dist/DsPlayer-Plugin-Bundle-$ver-arm64.apk"
New-Item -ItemType Directory -Force (Split-Path $dest) | Out-Null
Copy-Item $bundleApk $dest -Force
Write-Host ("==> 出包 {0}  ({1:N0} MB)" -f $dest, ((Get-Item $dest).Length / 1MB))
