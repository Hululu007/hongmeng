<#
.SYNOPSIS
  DsPlayer 代码量统计：正式代码 vs 测试代码分开计量。
.EXAMPLE
  .\tools\stats.ps1                # 汇总表（分类 + 总计）
  .\tools\stats.ps1 -Detail        # 附每文件明细
  .\tools\stats.ps1 -Top 15        # 最大的 15 个 Dart 源文件
#>
param(
    [switch]$Detail,
    [int]$Top = 0
)

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

# 分类 → (基目录, 文件过滤器)；PS 5.1 不支持 ** 通配，用目录递归
$categories = [ordered]@{
    'Dart 正式代码 (lib/)'           = @('lib', '*.dart')
    'Dart 测试代码 (test/)'          = @('test', '*.dart')
    'Android 原生 (kotlin)'          = @('android/app/src/main', '*.kt')
    'MPV 插件 stub (ext/plugin_mpv/)' = @('ext/plugin_mpv/app/src/main', '*.kt')
    'Windows 桌面壳 (windows/)'      = @('windows/runner', '*.cpp;*.h')
}

function Get-Stats([string]$base, [string]$filter) {
    $files = Get-ChildItem -Path $base -File -Recurse -Include $filter.Split(';') -ErrorAction SilentlyContinue |
        Sort-Object FullName -Unique
    $total = 0; $code = 0; $comment = 0; $blank = 0
    foreach ($f in $files) {
        foreach ($line in (Get-Content $f.FullName -Encoding UTF8)) {
            $total++
            $t = $line.Trim()
            if ($t -eq '') { $blank++; continue }
            if ($t.StartsWith('//') -or $t.StartsWith('/*') -or $t.StartsWith('*') -or $t.StartsWith('#')) { $comment++; continue }
            $code++
        }
    }
    [pscustomobject]@{ Files = $files.Count; Total = $total; Code = $code; Comment = $comment; Blank = $blank; Detail = $files }
}

$results = foreach ($k in $categories.Keys) {
    $s = Get-Stats $categories[$k][0] $categories[$k][1]
    [pscustomobject]@{
        Category = $k; Files = $s.Files; Total = $s.Total
        Code = $s.Code; Comment = $s.Comment; Blank = $s.Blank; _detail = $s
    }
}

$results | Format-Table Category, Files, Total, Code, Comment, Blank -AutoSize | Out-String -Width 160

$sumFiles = ($results | Measure-Object Files -Sum).Sum
$sumTotal = ($results | Measure-Object Total -Sum).Sum
$sumCode  = ($results | Measure-Object Code -Sum).Sum
$sumTest  = ($results | Where-Object Category -like '*测试*' | Measure-Object Code -Sum).Sum
"总计：$sumFiles 个文件 · $sumTotal 行（代码 $sumCode，其中测试代码 $sumTest）"

if ($Detail) {
    "`n=== 文件明细 ==="
    foreach ($r in $results) {
        "---- $($r.Category) ----"
        $r._detail.Detail | ForEach-Object {
            $lines = (Get-Content $_.FullName -Encoding UTF8 | Measure-Object -Line).Lines
            "{0,6}  {1}" -f $lines, $_.FullName.Substring($root.Length + 1)
        }
    }
}

if ($Top -gt 0) {
    "`n=== 最大的 $Top 个 Dart 源文件（按行数） ==="
    Get-ChildItem lib, test -Filter *.dart -Recurse | ForEach-Object {
        [pscustomobject]@{ Path = $_.FullName.Substring($root.Length + 1)
            Lines = (Get-Content $_.FullName -Encoding UTF8 | Measure-Object -Line).Lines }
    } | Sort-Object Lines -Descending | Select-Object -First $Top |
        Format-Table Lines, Path -AutoSize | Out-String -Width 200
}
