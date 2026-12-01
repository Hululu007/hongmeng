#Requires -Version 3.0
<#
.SYNOPSIS
    原型防回退闸门（proto_check）：把 UI-POLISH-PROTOTYPE-AUDIT.md 核对表中可机检项固化为断言。

.DESCRIPTION
    背景：用户两次指出「原型相较代码出现功能回退」（换源弹层被简化、搜索页被加 tab、
    布局档位被压成 3 档）。本脚本把核对表（docs/ui/UI-POLISH-PROTOTYPE-AUDIT.md）里
    可以静态检查的项固化为字符串断言，防止无意回退。覆盖四类：

      检查 1 —— 关键控件 UiActions id 存在性
        （CLAUDE.md 铁律：新增自绘控件必须注册 id；删掉 = 自动化验收通道断裂）
      检查 2 —— 关键默认值（IMPLEMENTATION-PROMPT §三.10：功能开关默认值不改）
      检查 3 —— 令牌一致性：代码侧 28 色名单 / 6 张内置渐变 ↔ 原型 proto.js 逐项对齐
      检查 4 —— 易用性红线：换源弹层（搜索/刷新/四布局）、搜索源侧栏、热搜标签云档

    分级（-Mode）：
      · warn    （默认）：有违例则打印告警，**始终 exit 0**；干净分支静默。
                          pre-commit 钩子用此级，只提示不阻断。
      · enforce          ：有违例则 **exit 1**（阻断）。

    兼容性：Windows PowerShell 5.1（不使用 PS7 专属语法），零外部依赖，只用 .NET 内建。
    本文件必须保存为 UTF-8 **带 BOM**（PS 5.1 无 BOM 会按 ANSI 解析中文字面量导致断言失真）。

.PARAMETER Mode
    运行级别：warn | enforce，默认 warn。

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File tools/proto_check.ps1 -Mode enforce
#>
[CmdletBinding()]
param(
    [ValidateSet('warn', 'enforce')]
    [string]$Mode = 'warn'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$violations = New-Object System.Collections.Generic.List[string]

function Read-RepoText([string]$RelPath) {
    $full = Join-Path $root $RelPath
    if (-not (Test-Path $full)) {
        $violations.Add("文件缺失: $RelPath") | Out-Null
        return $null
    }
    return [IO.File]::ReadAllText($full, [Text.Encoding]::UTF8)
}

# 断言：文件包含全部锚点字符串
function Test-Contains([string]$Label, [string]$RelPath, [string[]]$Needles) {
    $text = Read-RepoText $RelPath
    if ($null -eq $text) { return }
    foreach ($n in $Needles) {
        if (-not $text.Contains($n)) {
            $violations.Add("[$Label] $RelPath 缺少锚点: $n") | Out-Null
        }
    }
}

# 断言：文件中锚点出现次数恰为期望值
function Test-Count([string]$Label, [string]$RelPath, [string]$Pattern, [int]$Expect) {
    $text = Read-RepoText $RelPath
    if ($null -eq $text) { return }
    $n = ([regex]::Matches($text, $Pattern)).Count
    if ($n -ne $Expect) {
        $violations.Add("[$Label] $RelPath 模式 $Pattern 出现 $n 次，预期 $Expect") | Out-Null
    }
}

# ── 检查 1：关键控件 UiActions id（audit §五「代码侧 bug」与 CLAUDE.md 自动化铁律）──
Test-Contains 'UiActions' 'lib/pages/detail/episode_panel.dart' @(
    "bindScope('episode_board'", "'episode.layout': () => showEpisodeLayoutPicker(context)")
Test-Contains 'UiActions' 'lib/pages/music/music_player_page.dart' @("bindScope('music_player'")
Test-Contains 'UiActions' 'lib/pages/log/log_overlay_host.dart' @("bindScope('logger'")

# ── 检查 2：关键默认值（红线 §三.10；默认主题色=16「落日焰火」见 changelog/v0.4.7）──
Test-Contains '默认值' 'lib/utils/storage_pref.dart' @(
    'SettingBoxKey.customColor, defaultValue: 16',
    'SettingBoxKey.episodeColumns, defaultValue: 4',
    'SettingBoxKey.episodeTileHeight, defaultValue: 32.0',
    "SettingBoxKey.bgType, defaultValue: 'image'",
    'SettingBoxKey.bgImageIndex, defaultValue: 4')

# ── 检查 3：令牌一致性（代码 ↔ 原型 proto.js/tokens.css）──
# 3a. 6 张内置渐变：名单 + 色值双侧对齐（kBuiltinBackgrounds ↔ BG_GRADIENTS）
$gradNames = @('晨雾纸白', '暗夜蓝黑', '暮色暖橙', '海雾青蓝', '紫霞', '森野晨绿')
$gradHexes = @('0xFFF7F3EC', '0xFFE7DFD0', '0xFF232B3A', '0xFF0D1119',
    '0xFFFFE9D6', '0xFFFFA98A', '0xFFE3F2F9', '0xFF89B9D8',
    '0xFFEDE4FA', '0xFF9C84E6', '0xFFE6F3E6', '0xFF8CC998')
Test-Contains '内置渐变' 'lib/utils/app_background.dart' $gradNames
Test-Contains '内置渐变' 'lib/utils/app_background.dart' $gradHexes
Test-Contains '内置渐变(原型)' 'docs/ui/prototype/proto.js' $gradNames
# 3b. 28 色名单：代码 label 数 = 原型 PALETTE 条目数 = 28
Test-Count '主题色' 'lib/models/common/theme/theme_color_type.dart' "label: '" 28
Test-Count '主题色(原型)' 'docs/ui/prototype/proto.js' "\['#[0-9A-Fa-f]{6}', '" 28
# 3c. 锚点色与顺序：索引 0=影院红 #E23E2B、索引 16=落日焰火 #FF512F（默认主题色）
Test-Contains '主题色锚点' 'lib/models/common/theme/theme_color_type.dart' @(
    'Color(0xFFE23E2B)', 'Color(0xFFFF512F)')
Test-Contains '主题色锚点(原型)' 'docs/ui/prototype/proto.js' @(
    "['#E23E2B', '影院红', null]", "['#FF512F', '落日焰火', '#F09819']")
$tt = Read-RepoText 'lib/models/common/theme/theme_color_type.dart'
if ($null -ne $tt -and $tt.IndexOf('影院红') -gt $tt.IndexOf('落日焰火')) {
    $violations.Add('[主题色顺序] theme_color_type.dart：影院红(索引0)必须出现在落日焰火(索引16)之前') | Out-Null
}

# ── 检查 4：易用性红线（历史三次回退的机检护栏，IMPLEMENTATION-PROMPT §三.1）──
Test-Contains '换源弹层' 'lib/pages/common/site_picker_sheet.dart' @(
    "kSitePickerLayouts = ['list', 'grid', 'compact', 'icons']",
    '搜索源', '刷新源列表')
Test-Contains '搜索页' 'lib/pages/search/search_page.dart' @(
    '已搜 ', '个源 · ', '标签云')

# ── 收尾 ──
if ($violations.Count -eq 0) {
    if ($Mode -eq 'enforce') { Write-Host 'proto_check: 全部断言通过。' }
    exit 0
}
foreach ($v in $violations) { Write-Host "proto_check: $v" }
if ($Mode -eq 'enforce') { exit 1 }
exit 0
