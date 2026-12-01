#Requires -Version 3.0
<#
.SYNOPSIS
    docs 防腐化闸门（doc_check）：文档地图一致性 + 版本档案对齐。

.DESCRIPTION
    本脚本把「文档治理」从一次性人工核对固化为可重复执行的门禁，防止文档地图与
    版本档案随开发漂移。包含两项检查：

      检查 A —— 地图一致性：
        docs/README.md「地图主表」登记的受控文档集合，必须与 `git ls-files docs`
        的受控文件集合（排除 README.md 自身）**逐一相等**：
          · 受控但未登记  → 提示补进地图；
          · 登记但非受控  → 提示删除或补提交该文件。
        可登记后缀 = md / html / txt 三类文档 + css / js 两类**原型共享静态资源**
        （2026-09-21 起：docs/ui/prototype/ 的 19 个原型共用一个令牌样式表与
        公共脚本，属同一交付物的一部分，需与页面一并登记；其余非文档后缀仍不受控，
        放进 docs/ 会被本闸门报「未登记」）。

      检查 B —— 版本档案对齐：
        pubspec.yaml 的 `version`（去掉 `+build` 后缀后的 x.y.z）必须有对应的
        `docs/changelog/v<版本>.md`（发版三件事之一，见 CLAUDE.md §文档规范）。

      检查 C —— 随包档案只含当前版本：
        pubspec 的版本档案资产条目必须**恰好一条且指向当前版本**。历史档案
        会暴露每版的防护演进与改动依据（2026-10-23 外部评测 P0），不随包。

    分级（-Mode）：
      · warn    （默认）：有违例则打印告警，**始终 exit 0**；干净分支（无违例）静默。
                          pre-commit 钩子用此级，只提示不阻断。
      · enforce          ：有违例则 **exit 1**（阻断）；干净分支打印一行通过。
                          发版回归门禁用此级（RELEASE.md §四 第 6 条）。

    兼容性：Windows PowerShell 5.1（不使用 PS7 专属语法/并行/三元），零外部依赖，
    只用 git + PowerShell 内建。

.PARAMETER Mode
    运行级别：warn | enforce，默认 warn。

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File tools/doc_check.ps1 -Mode enforce
#>
[CmdletBinding()]
param(
    [ValidateSet('warn', 'enforce')]
    [string]$Mode = 'warn'
)

$ErrorActionPreference = 'Stop'

# ---------- 定位仓库根（钩子与手动均可用） ----------
$root = (git rev-parse --show-toplevel 2>$null)
if ([string]::IsNullOrWhiteSpace($root)) {
    Write-Host '[doc_check] 不在 git 仓库内，跳过。' -ForegroundColor Yellow
    exit 0
}
$root = ($root.Trim() -replace '\\', '/')
Set-Location $root

$violations = New-Object System.Collections.Generic.List[string]

# ---------------- 检查 A：文档地图一致性 ----------------
$readmePath = Join-Path $root 'docs/README.md'
if (-not (Test-Path -LiteralPath $readmePath)) {
    $violations.Add('[A] 缺少 docs/README.md（文档地图），无法核对地图一致性。')
} else {
    # 1) 从地图主表抽取受控文档路径（markdown 链接目标，解析为 docs 相对路径）
    $mapSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $linkRegex = [regex]'\]\(([^)]+)\)'
    foreach ($line in [System.IO.File]::ReadAllLines($readmePath, [System.Text.Encoding]::UTF8)) {
        foreach ($m in $linkRegex.Matches($line)) {
            $target = $m.Groups[1].Value.Trim()
            if ($target -match '^(https?:|mailto:|#)') { continue }          # 外链/锚点跳过
            $target = ($target -split '#')[0].Trim()                          # 去锚点
            if (-not ($target -match '\.(md|html|txt|css|js|go)$')) { continue }     # 只认文档后缀 + 原型共享静态资源 + reference 快照源码（.go）
            $target = ($target -replace '\\', '/')
            if ($target.StartsWith('docs/')) {
                $rel = $target                                               # 绝对（自仓库根）写法
            } elseif ($target.StartsWith('../')) {
                continue                                                     # 越出 docs/，非本目录文档
            } else {
                $rel = 'docs/' + $target                                     # 相对 docs/README.md 的写法
            }
            [void]$mapSet.Add($rel)
        }
    }

    # 2) 受控文件集合（git ls-files docs，排除地图自身）
    $trackedSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($f in @(git ls-files docs)) {
        $ff = ($f -replace '\\', '/')
        if ($ff -ne 'docs/README.md') { [void]$trackedSet.Add($ff) }
    }

    # 3) 双向比对
    foreach ($f in ($trackedSet | Sort-Object)) {
        if (-not $mapSet.Contains($f)) {
            $violations.Add("[A] 受控文件未登记进 docs/README.md 地图：$f")
        }
    }
    foreach ($f in ($mapSet | Sort-Object)) {
        if (-not $trackedSet.Contains($f)) {
            $violations.Add("[A] 地图登记了不受控/不存在的文件：$f")
        }
    }
}

# ---------------- 检查 B：版本档案对齐 ----------------
$pubspecPath = Join-Path $root 'pubspec.yaml'
if (-not (Test-Path -LiteralPath $pubspecPath)) {
    $violations.Add('[B] 缺少 pubspec.yaml，无法核对版本档案。')
} else {
    $verLine = $null
    foreach ($line in [System.IO.File]::ReadAllLines($pubspecPath, [System.Text.Encoding]::UTF8)) {
        if ($line -match '^\s*version:\s*(\S+)') { $verLine = $Matches[1]; break }
    }
    if ([string]::IsNullOrWhiteSpace($verLine)) {
        $violations.Add('[B] pubspec.yaml 未声明 version。')
    } else {
        $ver = ($verLine -split '\+')[0].Trim()                              # 去 +build 后缀
        $changelog = "docs/changelog/v$ver.md"
        $clPath = Join-Path $root ($changelog -replace '/', '\')
        if (-not (Test-Path -LiteralPath $clPath)) {
            $violations.Add("[B] pubspec 版本为 $ver，缺少版本档案 $changelog（发版三件事之一）。")
        }
    }
}

# ---------------- 检查 C：随包版本档案只含当前版本 ----------------
# 2026-10-23 外部评测 P0：全量 docs/changelog/ 以 86 篇明文进包 = 交出防护演进史。
# 口径：pubspec 的 changelog 资产条目必须**恰好指向当前版本那一篇**（目录声明
# 或旧版本条目都会被这个检查拦下）；历史档案仍留仓库，只是不随包。
if (Test-Path -LiteralPath $pubspecPath) {
    $pubLines = [System.IO.File]::ReadAllLines($pubspecPath, [System.Text.Encoding]::UTF8)
    $verC = $null
    foreach ($line in $pubLines) {
        if ($line -match '^\s*version:\s*(\S+)') { $verC = ($Matches[1] -split '\+')[0].Trim(); break }
    }
    $changelogAssets = @()
    foreach ($line in $pubLines) {
        if ($line -match '^\s*-\s*path:\s*(docs/changelog\S*)') { $changelogAssets += $Matches[1] }
    }
    $expectC = if ($verC) { "docs/changelog/v$verC.md" } else { $null }
    if ($changelogAssets.Count -eq 0) {
        $violations.Add('[C] pubspec 未声明任何版本档案资产（App 内更新日志页会空白）。')
    } elseif ($changelogAssets.Count -gt 1) {
        $violations.Add("[C] 版本档案资产条目多于 1 条（$($changelogAssets -join ', ')）：历史档案不得随包。")
    } elseif ($expectC -and $changelogAssets[0] -ne $expectC) {
        $violations.Add("[C] 随包版本档案为 $($changelogAssets[0])，应恰为当前版本 $expectC（升版本后漏改）。")
    }
}

# ---------------- 汇总与分级 ----------------
if ($violations.Count -eq 0) {
    # 干净分支：warn 级静默（不打扰日常提交）；enforce 级给一行通过反馈
    if ($Mode -eq 'enforce') {
        Write-Host '[doc_check] OK 文档地图一致 + 版本档案对齐。' -ForegroundColor Green
    }
    exit 0
}

if ($Mode -eq 'enforce') {
    Write-Host ("[doc_check][enforce] 发现 {0} 项违例（阻断）：" -f $violations.Count) -ForegroundColor Red
} else {
    Write-Host ("[doc_check][warn] 发现 {0} 项违例（不阻断，仅提示）：" -f $violations.Count) -ForegroundColor Yellow
}
foreach ($v in $violations) {
    Write-Host ("  - {0}" -f $v) -ForegroundColor Yellow
}

if ($Mode -eq 'enforce') {
    Write-Host '[doc_check] 修复后重跑：powershell -NoProfile -ExecutionPolicy Bypass -File tools/doc_check.ps1 -Mode enforce' -ForegroundColor Red
    exit 1
}
exit 0
