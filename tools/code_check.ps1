#Requires -Version 3.0
<#
.SYNOPSIS
    代码防复发闸门（code_check）：G1-G4，只查本次提交的「新增行」，存量零误报。

.DESCRIPTION
    AGILE-FOUNDATION-PLAN §七：没有闸门的整改必复发（弹层圆角第二轮实证）。
    本脚本是各 R 项验收口径的自动化——grep 规则与验收口径一一对应：

      G1（R1/R2 防复发）：
        ① 播放器内核 support 层 新增与 common/utils 同名文件（重复层回潮）
        ② 新增裸 showModalBottomSheet（lib/pages/common/app_sheet.dart 白名单外）
        ③ 新增弹层圆角字面量 Radius.circular(1x)（应统一 Ds.r4=12）
      G2（R4 防复发）：
        ① 新增 HttpClient( / Dio( 绕过 http 层（isolate 文件与 lib/http/ 白名单外）
        ② 新增 Mozilla/5.0 UA 硬编码（应引 lib/http/browser_ua.dart）
      G3（T1/T3 防复发）：
        ① 测试新增行里出现 GStorage.init（应走 test/helpers 的 initTestEnv）
        ② 测试新增裸 127.0.0.1:5757（live 依赖必须声明 @Tags(['live'])）
      G4（R6 防复发）：
        ① 新增 _setting.get(' / .put(' 裸 key（应补 SettingBoxKey 常量）

    分级（-Mode）：
      · warn（默认）：有违例则打印告警，始终 exit 0。pre-commit 钩子用此级。
      · enforce      ：有违例则 exit 1。稳定后发版门禁用。

    兼容 Windows PowerShell 5.1，零外部依赖（git + 内建）。
#>
[CmdletBinding()]
param(
    [ValidateSet('warn', 'enforce')]
    [string]$Mode = 'warn'
)

$ErrorActionPreference = 'Continue'
Set-StrictMode -Version 3.0

$root = Split-Path -Parent $PSScriptRoot
$violations = New-Object System.Collections.Generic.List[string]

# ---- 取暂存新增行（unified=0 只拿差异块，`+` 开头且非 +++ 文件头）----
$staged = @(git diff --cached --name-only --diff-filter=ACMR -- '*.dart')
if ($staged.Count -eq 0) { exit 0 }

# 每文件的新增行集合（供 G3② 的文件级判断）
$addedByFile = @{}
foreach ($f in $staged) {
    $lines = @(git diff --cached --unified=0 -- $f |
        Where-Object { $_ -match '^\+[^+]' })
    $addedByFile[$f] = $lines
}

# 内核 support 层允许保留的既有文件基线外的同名检查（G1①）：与 common/utils 同名即报
$commonNames = @{}
foreach ($d in @('common', 'common\widgets', 'utils', 'utils\extension')) {
    $p = Join-Path $root $d
    if (Test-Path $p) {
        Get-ChildItem $p -Filter '*.dart' -ErrorAction SilentlyContinue |
            ForEach-Object { $commonNames[$_.Name] = $true }
    }
}
# utils 顶层
foreach ($g in Get-ChildItem (Join-Path $root 'utils') -Filter '*.dart' -ErrorAction SilentlyContinue) {
    $commonNames[$g.Name] = $true
}

foreach ($f in $staged) {
    $lines = $addedByFile[$f]
    if (-not $lines -or $lines.Count -eq 0) { continue }
    $rel = $f -replace '/', '\'
    $isAppSheet = ($f -eq 'lib/pages/common/app_sheet.dart')
    $isHttpLayer = ($f -like 'lib/http/*')
    $isIsolate = ($f -match 'isolate')
    $isTest = ($f -like 'test/*')

    # G1① 内核 support 层同名文件回潮（含早期移植目录路径兜底）
    if ($rel -like 'lib\plugin\mpv_kernel\*' -and $rel -match '\\support\\') {
        # 早期目录已随 2026-10-19 De-GPL B3 移除，此分支为历史遗留死检查（目录不存在即恒 false）
        $name = Split-Path -Leaf $f
        if ($commonNames.ContainsKey($name)) {
            $violations.Add("G1-1 $f 与 common/utils 同名（内核重复层勿回潮，用 common 版）")
        }
    }

    foreach ($ln in $lines) {
        # G1② 裸 showModalBottomSheet（基座白名单外；注释行豁免）
        if (-not $isAppSheet -and $ln -match 'showModalBottomSheet' -and $ln -notmatch '^\+\s*//') {
            $violations.Add("G1-2 $f 新增裸 showModalBottomSheet（应走 showAppSheet/showAppSheetBox）")
        }
        # G1③ 弹层圆角字面量 1x（12 统一 Ds.r4；10/18 同禁——非弹层场景如确需请引 Ds 令牌）
        if ($ln -match 'Radius\.circular\(1[0-9]\)' -and $ln -notmatch '^\+\s*//') {
            $violations.Add("G1-3 $f 新增 Radius.circular(1x) 字面量（弹层圆角统一 Ds.r4）")
        }
        # G2① HttpClient/Dio 绕过 http 层
        if (-not $isHttpLayer -and -not $isIsolate -and $ln -notmatch '^\+\s*//' -and
            ($ln -match 'HttpClient\(' -or $ln -match '\bDio\(')) {
            $violations.Add("G2-1 $f 新增 HttpClient(/Dio( 绕过 http 层（统一 T4Request.dio 或 http 层工厂；isolate 边界豁免）")
        }
        # G2② Mozilla UA 硬编码（browser_ua.dart 自身 = 收敛点定义处，豁免）
        if ($ln -match 'Mozilla/5\.0' -and $ln -notmatch '^\+\s*//' -and
            $f -ne 'lib/http/browser_ua.dart') {
            $violations.Add("G2-2 $f 新增 Mozilla/5.0 硬编码（应引 lib/http/browser_ua.dart）")
        }
        # G3① 测试 per-test GStorage.init
        if ($isTest -and $ln -match 'GStorage\.init\(') {
            $violations.Add("G3-1 $f 新增 GStorage.init（应走 test/helpers/test_env.dart 的 initTestEnv + resetBoxes）")
        }
        # G4 裸 key
        if ($ln -match "_setting\.(get|put)\('" -or $ln -match "\.put\('") {
            $violations.Add("G4 $f 新增裸 storage key（应补 SettingBoxKey 常量）")
        }
    }

    # G3② live 依赖必须带 @Tags(['live'])（文件级：新增行含 5757 且文件头无 tag）
    if ($isTest) {
        $has5757 = @($lines | Where-Object { $_ -match '127\.0\.0\.1:5757' }).Count -gt 0
        if ($has5757) {
            $full = Join-Path $root ($f -replace '/', '\')
            $head = ''
            if (Test-Path $full) {
                $head = (Get-Content $full -TotalCount 15 -ErrorAction SilentlyContinue) -join "`n"
            }
            if ($head -notmatch "@Tags\(\['live'\]\)") {
                $violations.Add("G3-2 $f 新增 127.0.0.1:5757 直连但未声明 @Tags(['live'])（默认套件会被排除，不声明等于死测试+尾延迟）")
            }
        }
    }
}

if ($violations.Count -gt 0) {
    Write-Host ""
    Write-Host "⚠ code_check（$Mode）：检出 $($violations.Count) 处新增行违例" -ForegroundColor Yellow
    foreach ($v in $violations) { Write-Host "  - $v" -ForegroundColor Yellow }
    Write-Host "  详见 docs/infra/AGILE-FOUNDATION-PLAN.md §七（闸门规则与对应 R 项）" -ForegroundColor DarkGray
    if ($Mode -eq 'enforce') { exit 1 }
    exit 0
} elseif ($Mode -eq 'enforce') {
    Write-Host "✓ code_check enforce：无违例" -ForegroundColor Green
}
exit 0
