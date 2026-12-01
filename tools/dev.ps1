<#
.SYNOPSIS
  DsPlayer 开发 CLI：把 CLAUDE.md 里的调试/打包/自动化命令封装成子命令。
  环境铁律（钉 Flutter SDK、清镜像变量）在脚本内自动完成。

.EXAMPLE
  .\tools\dev.ps1 analyze                       # flutter analyze --no-pub
  .\tools\dev.ps1 test                          # flutter test --no-pub（默认排除 live 标签）
  .\tools\dev.ps1 test -Live                    # 只跑 live 标签（真连本地 drpyS）
  .\tools\dev.ps1 test -Full                    # 真全量（含 live，收尾用）
  .\tools\dev.ps1 verify                        # 改动面验证：自动选受影响测试集
  .\tools\dev.ps1 test -File sniffer_test       # 单个测试文件（可只给名字）
  .\tools\dev.ps1 build-debug                   # arm64 debug 包
  .\tools\dev.ps1 build-release                 # 出包 split-per-abi + 混淆 + 拷 dist + SHA256
  .\tools\dev.ps1 build-plugin                  # MPV 插件 assembleRelease + 拷 dist
  .\tools\dev.ps1 install -Pkg debug            # 装 debug 包（release/plugin 可选）
  .\tools\dev.ps1 devices                       # 列出 adb 设备
  .\tools\dev.ps1 connect 192.0.2.20:40191   # 连接无线调试
  .\tools\dev.ps1 log -Grep DSDEBUG             # logcat 过滤（默认 flutter tag）
  .\tools\dev.ps1 shot -Out a.png               # 截图拉到 build\（处理编码/路径坑）
  .\tools\dev.ps1 ds play                       # DebugAutomation：自动播放
  .\tools\dev.ps1 ds site -Arg 红果              # 切源
  .\tools\dev.ps1 ds tab -Arg 1                 # 切点播 tab
  .\tools\dev.ps1 ds tap -Arg player.next       # 按语义 id 点自绘控件
  .\tools\dev.ps1 ds dump                       # 状态转储
#>
param(
    [Parameter(Position = 0)][string]$Command,
    [Parameter(Position = 1)][string]$Arg1,
    [string]$Arg,      # ds：广播的 arg 参数
    [string]$Device,   # adb 设备序号；缺省自动选第一台真机
    [string]$File,     # test：单个测试文件
    [string]$Out,      # shot：输出文件名
    [string]$Pkg,      # install：debug / release / plugin
    [string]$Abi,      # build-debug：arm64（默认）/ arm32 / x64
    [string]$Grep,     # log：额外过滤关键字
    [switch]$Live,     # test：只跑 live 标签（真连 drpyS）
    [switch]$Full,     # test：真全量（含 live，收尾用）
    [string]$Base,     # verify：git diff 基线（默认 HEAD，可 origin/main）
    [string]$ServerUrl, # build-release/build-debug：注入 PRO_SERVER_URL（open 版不再使用）
    [switch]$NoServerUrl # 保留参数位（open 版不再注入服务地址）
)

# open 版不再有服务端授权地址（原 DefaultProServerUrl = dsplayer.nokia.press 已随授权层删除）

$ErrorActionPreference = 'Continue'

# ===== 环境准备：钉 Flutter SDK（需 3.47.2）+ 清镜像残留 =====
# flutter 路径解析：
#   1) $env:FLUTTER_SDK（显式指定，推荐）
#   2) PATH 上已有的 flutter（直接用系统解析结果）
$flutterBin = $null
if ($env:FLUTTER_SDK) {
    $flutterBin = Join-Path $env:FLUTTER_SDK 'bin'
}
if ($flutterBin) { $env:PATH = "$flutterBin;$env:PATH" }
Remove-Item Env:\PUB_HOSTED_URL -ErrorAction SilentlyContinue
Remove-Item Env:\FLUTTER_STORAGE_BASE_URL -ErrorAction SilentlyContinue
# adb 路径解析：$env:ANDROID_HOME > PATH 上的 adb
$adb = if ($env:ANDROID_HOME -and (Test-Path (Join-Path $env:ANDROID_HOME 'platform-tools\adb.exe'))) {
    Join-Path $env:ANDROID_HOME 'platform-tools\adb.exe'
} elseif (Get-Command adb -ErrorAction SilentlyContinue) {
    (Get-Command adb).Source
} else {
    Write-Host '找不到 adb：请设 ANDROID_HOME 或将 adb 加入 PATH' -ForegroundColor Red; $null
}
$root = Split-Path -Parent $PSScriptRoot

function Select-Device {
    if ($Device) { return $Device }
    $lines = & $adb devices 2>$null | Where-Object { $_ -match "`tdevice$" } |
        ForEach-Object { ($_ -split "`t")[0] }
    # 优先级（CLAUDE.md 约定）：数据线真机 > 无线调试真机 > 本机模拟器
    # 数据线 serial 是纯标识（无冒号）；无线是 ip:port；模拟器 127.0.0.1/emulator-*
    $usb  = $lines | Where-Object { $_ -notmatch ':' -and $_ -notmatch '^emulator-' } | Select-Object -First 1
    $wifi = $lines | Where-Object { $_ -match ':' -and $_ -notmatch '^127\.0\.0\.1' } | Select-Object -First 1
    $emu  = $lines | Where-Object { $_ -match '^(emulator-|127\.0\.0\.1)' } | Select-Object -First 1
    $dev  = if ($usb) { $usb } elseif ($wifi) { $wifi } elseif ($emu) { $emu }
    if (-not $dev) { Write-Host '未找到 adb 设备（先 connect 或插数据线）' -ForegroundColor Red; exit 1 }
    Write-Host "==> 设备: $dev" -ForegroundColor DarkGray
    $dev
}

function Test-SessionDead {
    # 假活检测：以「最后一次 Syncing files」为界—— Lost connection 出现在它
    # 之后才是真断线（崩溃残留的旧日志会与新会话交叠在同一文件，不能只看尾部）
    if (-not (Test-Path $script:logPath)) { return $false }
    $tail = Get-Content $script:logPath -Tail 80
    $sync = ($tail | Select-String 'Syncing files to device' | Select-Object -Last 1)
    $lost = ($tail | Select-String 'Lost connection' | Select-Object -Last 1)
    if ($lost -and (-not $sync -or $lost.LineNumber -gt $sync.LineNumber)) { return $true }
    return $false
}

function Send-RunCtl([string]$keys) {
    # 向遥控文件追加指令。不能用 Add-Content：tail 占用文件时其默认共享
    # 模式会抛 IOException（指令发不出去还误报已发送），必须显式 ReadWrite 共享
    $path = Join-Path $root 'build\run.ctl'
    if (-not (Test-Path $path)) { Write-Host 'run.ctl 不存在（会话未启动）' -ForegroundColor Red; exit 1 }
    try {
        $fs = [System.IO.File]::Open($path, 'Append', 'Write', [System.IO.FileShare]::ReadWrite)
        $bytes = [System.Text.Encoding]::ASCII.GetBytes($keys)
        $fs.Write($bytes, 0, $bytes.Length)
        $fs.Dispose()
    } catch {
        Write-Host "遥控指令发送失败：$_" -ForegroundColor Red; exit 1
    }
}

function Run([string]$cmdline) { Invoke-Expression $cmdline; if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE } }

switch ($Command) {
    'analyze' { Run 'flutter analyze --no-pub' }

    'test' {
        # 三态（AGILE-FOUNDATION-PLAN T1）：默认快速全量排除 live（drpyS 未跑不再拖尾延迟）
        if ($File) {
            $f = if ($File.EndsWith('.dart')) { $File } else { "test\$File" + '_test.dart' }
            Run "flutter test --no-pub $f"
        } elseif ($Live) {
            # --concurrency=1：live 文件串行连本地 drpyS（dart_test.yaml tags 段不支持 concurrency）
            Run 'flutter test --no-pub --tags=live --concurrency=1'
        } elseif ($Full) {
            Run 'flutter test --no-pub'
        } else {
            Run 'flutter test --no-pub --exclude-tags=live'
        }
    }

    'verify' {
        # L1 反馈环（AGILE-FOUNDATION-PLAN T2）：git 改动面 → 受影响测试集（import 一跳闭包）→ 排除 live 跑。
        # 命中集是「下限保护」不是「充分覆盖」——防漏跑，不替代收尾全量。
        $base = if ($Base) { $Base } else { 'HEAD' }
        $changed = @(& git diff --name-only $base -- lib/) +
            @(& git ls-files --others --exclude-standard -- lib/)
        $changed = $changed | Where-Object { $_ -and $_ -like '*.dart' } | Sort-Object -Unique
        if (-not $changed) { Write-Host "lib/ 对 $base 无改动，无受影响测试" -ForegroundColor Yellow; exit 0 }
        # lib 内相对路径（去 lib/ 前缀）为统一比较键
        $changedKeys = @($changed | ForEach-Object { $_ -replace '^lib/', '' })
        # 测试 → 直接依赖：test/*_test.dart 的 package:ds_player import + 相对 import（helpers）内层再展开一层
        $libDir = Join-Path $root 'lib'
        $depCache = @{}
        function Get-LibDeps([string]$file) {
            # 单个 lib/test 文件 import/export 的 ds_player 内文件（lib 相对路径键）
            if ($depCache.ContainsKey($file)) { return $depCache[$file] }
            $deps = @()
            if (Test-Path $file) {
                $dir = Split-Path -Parent $file
                $dirLib = if ($dir -like "$libDir*") { $dir } else { $null }
                foreach ($m in [regex]::Matches((Get-Content $file -Raw), "(?:import|export)\s+'([^']+)'")) {
                    $spec = $m.Groups[1].Value
                    if ($spec -like 'package:ds_player/*') { $deps += $spec -replace '^package:ds_player/', '' }
                    elseif ($spec.StartsWith('.') -and $dirLib) {
                        # lib 内部相对 import：解析成 lib 相对键（../ 回溯）
                        $abs = [System.IO.Path]::GetFullPath((Join-Path $dirLib $spec))
                        if ($abs -like "$libDir*") { $deps += $abs.Substring($libDir.Length + 1) -replace '\\', '/' }
                    }
                }
            }
            $depCache[$file] = $deps
            return $deps
        }
        $hits = @()
        foreach ($t in Get-ChildItem (Join-Path $root 'test') -Recurse -Filter '*_test.dart') {
            $direct = @(Get-LibDeps $t.FullName)
            # test 内相对 import（helpers/*）：helpers 的 lib 依赖并入直接依赖
            foreach ($m in [regex]::Matches((Get-Content $t.FullName -Raw), "import\s+'(\.[^']+)'")) {
                $helperAbs = [System.IO.Path]::GetFullPath((Join-Path $t.DirectoryName $m.Groups[1].Value))
                $direct += @(Get-LibDeps $helperAbs)
            }
            $direct = @($direct | Sort-Object -Unique)
            if (-not $direct) { continue }
            # 一跳闭包：直接依赖的 lib 文件再展开一层其 import
            $closure = @($direct)
            foreach ($d in $direct) { $closure += @(Get-LibDeps (Join-Path $libDir ($d -replace '/', '\'))) }
            $closure = $closure | Sort-Object -Unique
            if (Compare-Object $changedKeys $closure -IncludeEqual -ExcludeDifferent) { $hits += $t.FullName }
        }
        if (-not $hits) {
            Write-Host "改动文件无测试覆盖（纯新增/无依赖方，属正常）：" -ForegroundColor Yellow
            $changed | ForEach-Object { Write-Host "  $_" -ForegroundColor DarkGray }
            $last = Join-Path $root 'build\verify.last'
            if (Test-Path $last) { Write-Host "上次命中集合（参考）：$((Get-Content $last) -join ', ')" -ForegroundColor DarkGray }
            exit 0
        }
        $rel = $hits | ForEach-Object { $_.Substring($root.Length + 1) }
        New-Item -ItemType Directory -Path (Join-Path $root 'build') -Force | Out-Null
        Set-Content (Join-Path $root 'build\verify.last') $rel
        Write-Host "受影响测试（$($rel.Count) 个）：" -ForegroundColor Cyan
        $rel | ForEach-Object { Write-Host "  $_" -ForegroundColor DarkGray }
        $list = ($rel | ForEach-Object { "`"$_`"" }) -join ' '
        Run "flutter test --no-pub --exclude-tags=live $list"
    }

    'build-debug' {
        $tp = switch ($Abi) { 'arm32' { 'android-arm' } 'x64' { 'android-x64' } default { 'android-arm64' } }
        Run "flutter build apk --debug --no-pub --target-platform $tp"
    }

    'build-release' {
        # open 版不再注入服务端授权地址；保留 --obfuscate 作为通用体积/加固手段。
        Run "flutter build apk --release --split-per-abi --obfuscate --split-debug-info=build/symbols --no-pub"
        # pubspec 是 YAML 不能走 [xml]（会抛 invalid cast，$ver 落空拷出坏文件名）
        $pubspec = Get-Content (Join-Path $root 'pubspec.yaml') -Raw
        if ($pubspec -notmatch '(?m)^version:\s*([0-9][0-9.]*)\+') {
            Write-Host '无法从 pubspec.yaml 解析 version' -ForegroundColor Red; exit 1
        }
        $ver = $Matches[1]
        $map = @{ 'arm64-v8a' = 'arm64'; 'armeabi-v7a' = 'arm32'; 'x86_64' = 'x86_64' }
        $dist = Join-Path $root 'pack\dist'
        foreach ($k in $map.Keys) {
            Copy-Item "build\app\outputs\flutter-apk\app-$k-release.apk" "$dist\DsPlayer-$ver-$($map[$k]).apk" -Force
        }
        Push-Location $dist
        Get-ChildItem "DsPlayer-$ver-*.apk" | ForEach-Object {
            (Get-FileHash $_.Name -Algorithm SHA256).Hash + '  ' + $_.Name
        } | Set-Content SHA256SUMS.txt
        Pop-Location
        Write-Host "已出包并更新 pack/dist（v$ver）与 SHA256SUMS.txt" -ForegroundColor Green
    }

    'build-plugin' {
        Push-Location (Join-Path $root 'ext\plugin_mpv')
        Run '.\gradlew.bat assembleRelease'
        Pop-Location
        Copy-Item (Join-Path $root 'ext\plugin_mpv\app\build\outputs\apk\release\app-release.apk') `
            (Join-Path $root 'pack\dist\DsPlayer-MPV-kernel-plugin-arm64.apk') -Force
        Write-Host '插件已更新 pack/dist/DsPlayer-MPV-kernel-plugin-arm64.apk' -ForegroundColor Green
    }

    'install' {
        $d = Select-Device
        $apk = switch ($Pkg) {
            'plugin' { "$root\pack\dist\DsPlayer-MPV-kernel-plugin-arm64.apk" }
            'release' {
                (Get-ChildItem "$root\pack\dist" -Filter '*arm64*.apk' |
                    Where-Object Name -NotLike '*plugin*' |
                    Sort-Object LastWriteTime -Descending | Select-Object -First 1).FullName
            }
            default { "$root\build\app\outputs\flutter-apk\app-debug.apk" }
        }
        Run "& '$adb' -s $d install -r `"$apk`""
    }

    'devices'    { & $adb devices }
    'connect'    { & $adb connect $Arg1 }
    'disconnect' { & $adb disconnect $Arg1 }

    'log' {
        $d = Select-Device
        $base = "& '$adb' -s $d logcat -d -s flutter"
        if ($Grep) { Invoke-Expression "$base | Select-String '$Grep'" } else { Invoke-Expression $base }
    }

    'shot' {
        $d = Select-Device
        $name = if ($Out) { $Out } else { "shot_$(Get-Date -Format 'HHmmss').png" }
        $target = if ($name -match '^([a-zA-Z]:\\|build/)') { $name } else { Join-Path $root "build\$name" }
        & $adb -s $d shell "screencap -p /sdcard/_ds_shot.png"
        & $adb -s $d pull /sdcard/_ds_shot.png $target
        & $adb -s $d shell "rm /sdcard/_ds_shot.png"
        Write-Host "截图已保存 $target" -ForegroundColor Green
    }

    'ds' {
        # DebugAutomation 广播（CLAUDE.md 通道）：ds <action> [-Arg xxx]
        $d = Select-Device
        $cmd = "am broadcast -a com.dsplayer.DEBUG --es action $Arg1"
        if ($Arg) { $cmd += " --es arg $Arg" }
        & $adb -s $d shell $cmd
    }

    # ===== 热重载会话（等价 Vue3 HMR：装一次 debug 包，改 Dart 秒级生效）=====
    'run' {
        # 启动 flutter run 会话（后台）：tail -f 遥控文件喂 stdin（MSYS 管道，
        # CLAUDE.md 已验证方案）；已有会话则提示
        $script:ctlPath = Join-Path $root 'build\run.ctl'
        $script:logPath = Join-Path $root 'build\run.log'
        $pidFile = Join-Path $root 'build\run.pid'
        if ((Test-Path $pidFile) -and (Get-Process -Id (Get-Content $pidFile) -ErrorAction SilentlyContinue)) {
            # 假活检测：bash tail 进程活着 ≠ 会话活着（flutter run 可能已 Lost connection）
            if (Test-SessionDead) {
                Write-Host '检测到假活会话（Lost connection），清理后重启…' -ForegroundColor Yellow
                Stop-Process -Id (Get-Content $pidFile) -Force -ErrorAction SilentlyContinue
                Remove-Item $pidFile -ErrorAction SilentlyContinue
            } else {
                Write-Host '会话已在跑（reload/restart/stop 操作它）'; exit 0
            }
        }
        # 清理僵尸 tail：旧会话崩溃后 tail 可能残留并占用 run.ctl，
        # 不清会导致 New-Item 写入失败 + 多个 tail 抢消费遥控指令
        Get-CimInstance Win32_Process -Filter "Name='tail.exe'" -ErrorAction SilentlyContinue |
            Where-Object { $_.CommandLine -match 'run\.ctl' } |
            ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
        $d = Select-Device
        New-Item -ItemType File -Path $script:ctlPath -Force | Out-Null
        $bashCmd = "tail -f '" + ($script:ctlPath -replace '\\', '/') + "' | flutter run --no-pub -d $d > '" + ($script:logPath -replace '\\', '/') + "' 2>&1"
        # 必须用 Git Bash 绝对路径：裸 `bash` 在装了 WSL 的机器上会解析到
        # System32 的 WSL bash（无发行版 → execvpe(/bin/bash) 秒死，会话起不来）
        $gitBash = "$env:ProgramFiles\Git\bin\bash.exe"
        if (-not (Test-Path $gitBash)) { $gitBash = 'C:\Program Files\Git\bin\bash.exe' }
        $p = Start-Process -FilePath $gitBash -ArgumentList '-c', "`"$bashCmd`"" -WindowStyle Hidden -PassThru
        Set-Content $pidFile $p.Id
        Write-Host "热重载会话启动中（bash pid=$($p.Id)），日志 build\run.log" -ForegroundColor Green
        Write-Host '首次全量编译需几分钟；之后用 reload / restart / run-stop 秒级迭代' -ForegroundColor Yellow
        Write-Host "盯日志：.\tools\dev.ps1 log -Grep flutter（或 Get-Content build\run.log -Wait）"
    }

    'reload' {
        # hot reload（~1-3s，保留页面状态）——改 UI/方法体后用
        $script:logPath = Join-Path $root 'build\run.log'
        if (Test-SessionDead) {
            Write-Host '会话已断线（设备掉线/app 被杀），请重新 run' -ForegroundColor Red
            exit 1
        }
        Send-RunCtl 'r'
        Write-Host "hot reload 指令已发送（$(Get-Date -Format HH:mm:ss)）"
    }

    'restart' {
        # hot restart（~3-5s，状态重置）——改 main/初始化/全局状态后用
        Send-RunCtl 'R'
        Write-Host "hot restart 指令已发送（$(Get-Date -Format HH:mm:ss)）"
    }

    'run-stop' {
        $pidFile = Join-Path $root 'build\run.pid'
        if (Test-Path (Join-Path $root 'build\run.ctl')) { Send-RunCtl 'q' }
        Start-Sleep -Seconds 2
        if (Test-Path $pidFile) {
            Stop-Process -Id (Get-Content $pidFile) -Force -ErrorAction SilentlyContinue
            Remove-Item $pidFile -ErrorAction SilentlyContinue
        }
        Write-Host '会话已停止'
    }

    default {
        Write-Host @"
用法：.\tools\dev.ps1 <子命令> [参数]
  analyze | test [-File 名字] [-Live] [-Full] | verify [-Base HEAD|origin/main]
    test 默认快速全量（排除 live）；-Live 只跑 live 标签；-Full 真全量
    verify = 改动面验证：自动选受影响测试集（L1 反馈环，10~40s）
  build-debug [-Abi arm64/arm32/x64] | build-release | build-plugin
  install -Pkg debug/release/plugin | devices | connect <ip:port> | disconnect <ip:port>
  log [-Grep 关键字] | shot [-Out 文件名]
  ds <action> [-Arg xxx]   # DebugAutomation：tab/site/play/fs/repeat/seekend/ep/line/quality/
                           # speed/danmu/pip/fav/live/channel/source/tap/list/dump/back/reload/nav/exit
  run / reload / restart / run-stop   # 热重载会话（改 Dart 秒级生效，等价 Vue3 HMR）
"@ -ForegroundColor Yellow
        exit 1
    }
}
