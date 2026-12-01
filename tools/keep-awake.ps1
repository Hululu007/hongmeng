<#
.SYNOPSIS
  防锁屏保活：svc power stayon true（充电时不熄屏，真正的防锁屏手段）
  + 每轮补发一次 WAKEUP 键兜底（已熄屏时点屏；**不重置无操作计时器**）。

  ⚠️ 2026-11-04 实测（Android 14 / 小米）：`input keyevent 224` 在屏幕已亮时
  是空操作——`dumpsys power` 的 lastUserActivityTime 连发两次完全不变，
  屏幕照常按 screen_off_timeout 熄灭。所以保活必须靠 stayon（需插充电线，
  System 走 STAY_ON_WHILE_PLUGGED_IN）；未充电时脚本会明确警告。

  间隔默认 5 分钟（仅用于 WAKEUP 兜底；stayon 每轮重发一次防被系统清掉）。

.EXAMPLE
  .\tools\keep-awake.ps1                          # 自动选真机（数据线 > 无线真机 > 仅剩模拟器则拒绝）
  .\tools\keep-awake.ps1 -Device 192.0.2.13:37085
  .\tools\keep-awake.ps1 -IntervalMinutes 3       # 自定义间隔
  Ctrl+C 停止。设备是 mdns/TLS 形态（adb-xxx._adb-tls-connect._tcp）掉线时，
  到手机「无线调试」页看新端口后 adb connect 重连即可（无需重新配对）。
  停掉 stayon：adb shell svc power stayon false（该设置持久化，重启后仍生效）。
#>
param(
    [string]$Device,
    [double]$IntervalMinutes = 5
)

$ErrorActionPreference = 'Continue'
# adb 路径解析：$env:ANDROID_HOME > PATH 上的 adb > 本机 legacy $ANDROID_SDK（与 dev.ps1 同策略）
$adb = if ($env:ANDROID_HOME -and (Test-Path (Join-Path $env:ANDROID_HOME 'platform-tools\adb.exe'))) {
    Join-Path $env:ANDROID_HOME 'platform-tools\adb.exe'
} elseif (Get-Command adb -ErrorAction SilentlyContinue) {
    (Get-Command adb).Source
} elseif (Test-Path 'adb') {
    'adb'
} else {
    Write-Host '找不到 adb：请设 ANDROID_HOME 或将 adb 加入 PATH' -ForegroundColor Red; exit 1
}

# 设备选择与 dev.ps1 同优先级：数据线真机（无冒号 serial，含 mdns/TLS 形态）> 无线 ip:port > 模拟器
if (-not $Device) {
    $lines = & $adb devices 2>$null | Where-Object { $_ -match "`tdevice$" } |
        ForEach-Object { ($_ -split "`t")[0] }
    $usb  = $lines | Where-Object { $_ -notmatch ':' -and $_ -notmatch '^emulator-' } | Select-Object -First 1
    $wifi = $lines | Where-Object { $_ -match ':' -and $_ -notmatch '^127\.0\.0\.1' } | Select-Object -First 1
    $emu  = $lines | Where-Object { $_ -match '^(emulator-|127\.0\.0\.1)' } | Select-Object -First 1
    $Device = if ($usb) { $usb } elseif ($wifi) { $wifi } elseif ($emu) { $emu }
    if (-not $Device) { Write-Host '未找到 adb 设备（先 adb connect 或插数据线）' -ForegroundColor Red; exit 1 }
    if ($emu -and -not $usb -and -not $wifi) {
        Write-Host "只找到模拟器（$emu），防锁屏对它无意义，拒绝执行" -ForegroundColor Red; exit 1
    }
    Write-Host "==> 设备: $Device" -ForegroundColor DarkGray
}

function Send-Wakeup {
    & $adb -s $Device shell input keyevent 224 2>$null | Out-Null
    return ($LASTEXITCODE -eq 0)
}

# 真正的防锁屏手段：svc power stayon true（Settings.Global.STAY_ON_WHILE_PLUGGED_IN）。
# 2026-11-04 实测：KEYCODE_WAKEUP(224) **不重置** 无操作计时器——连发两次
# `dumpsys power` 的 lastUserActivityTime 完全不变，屏幕照常在超时后熄灭
# （用户亲眼看到锁屏）。而 stayon 让系统在充电时无视 screen_off_timeout。
# 只在「供电中」生效：拔线后 mStayOn 失效，脚本会在日志里提示。
function Set-StayOn {
    $out = & $adb -s $Device shell "dumpsys power" 2>$null
    if ($out -match 'mIsPowered=true') {
        & $adb -s $Device shell "svc power stayon true" 2>$null | Out-Null
        return $true
    }
    return $false
}

# 启动先验证连通性，并立即打开 stayon
if (-not (Send-Wakeup)) { Write-Host "向 $Device 发送失败，先确认 adb devices 里有它" -ForegroundColor Red; exit 1 }
$stayOn = Set-StayOn
if ($stayOn) {
    Write-Host "防锁屏已启动：stayon=true（充电时不熄屏）+ 每 $IntervalMinutes 分钟一次 WAKEUP 兜底，Ctrl+C 停止"
} else {
    Write-Host "防锁屏已启动，但设备**未在充电**：stayon 不生效，屏幕仍会按系统超时熄灭。" -ForegroundColor Yellow
    Write-Host "  请插上充电线，或把 设置→锁屏→自动锁屏 调成最长时间。WAKEUP 只能把已熄的屏点亮。" -ForegroundColor Yellow
}

$sec = [int]($IntervalMinutes * 60)
while ($true) {
    Start-Sleep -Seconds $sec
    $stayOn = Set-StayOn
    if (Send-Wakeup) {
        $tag = if ($stayOn) { 'WAKEUP 已发送 · stayon 生效' } else { 'WAKEUP 已发送 · 未充电，stayon 不生效' }
        Write-Host ("[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $tag)
        continue
    }
    # ip:port 形态可自动重连；mdns/TLS 形态端口会变，需到手机无线调试页看新端口
    if ($Device -match '^\d+\.\d+\.\d+\.\d+:\d+$') {
        Write-Host ("[{0}] 发送失败，尝试重连 {1}" -f (Get-Date -Format 'HH:mm:ss'), $Device)
        & $adb connect $Device 2>$null | Out-Null
        Send-Wakeup | Out-Null
    } else {
        Write-Host ("[{0}] 发送失败（mdns/TLS 形态掉线：到手机无线调试页看新端口后 adb connect）" -f (Get-Date -Format 'HH:mm:ss'))
    }
}
