# mediaMTX 本地 RTMP 测试流配方

直播 RTMP 链路的真机测试设施（PLAYBACK-COMPAT-DESIGN §三验收用）。
exe 本体不入 git（27MB 二进制），按下面重新获取。

## 获取

mediaMTX 单文件（RTMP/RTSP/HLS/WEBRTC 全协议分发）：
<https://github.com/bluenviron/mediamtx/releases/latest> 下
`mediamtx_v*_windows_amd64.zip`，解压 `mediamtx.exe` 与 `mediamtx.yml`
到本目录即可（默认配置即用，RTMP 1935）。

## 启动与推流

```bash
# 1. 起服务（0.0.0.0:1935）
./mediamtx.exe mediamtx.yml

# 2. 推两条测试流（另开两个终端；testsrc2=彩色测试图 / smptebars=SMPTE 彩条）
ffmpeg -re -f lavfi -i "testsrc2=size=1280x720:rate=25" -f lavfi -i "sine=frequency=1000" \
  -c:v libx264 -preset veryfast -tune zerolatency -g 50 -pix_fmt yuv420p \
  -c:a aac -b:a 64k -f flv "rtmp://127.0.0.1:1935/demo1"
ffmpeg -re -f lavfi -i "smptebars=size=1280x720:rate=25" -f lavfi -i "sine=frequency=500" \
  -c:v libx264 -preset veryfast -tune zerolatency -g 50 -pix_fmt yuv420p \
  -c:a aac -b:a 64k -f flv "rtmp://127.0.0.1:1935/demo2"

# 3. 活性验证（宿主机）
ffmpeg -v error -rw_timeout 5000000 -i "rtmp://127.0.0.1:1935/demo1" -t 2 -f null -
```

## 手机直播源

同网段直连宿主机 IP（`ipconfig` 查，如 `192.0.2.50`），lives.txt 形态：

```
RTMP测试组,#genre#
本地彩条,rtmp://192.0.2.50:1935/demo1
本地彩条二,rtmp://192.0.2.50:1935/demo2
美国测试流,rtmp://ns8.indexforce.com/home/mystream
```

DebugAutomation 配置通道：`action live --es arg "http://127.0.0.1:8901/lives.txt"`
（`adb reverse tcp:8901 tcp:8901` + 任意静态服务伺服该文件）。

## 背景

2026-10-07 批量验证外网公开 RTMP 测试流基本死绝（十来个经典地址只剩
`rtmp://ns8.indexforce.com/home/mystream` 一条活着），RTMP 链路验收改用
本地自建流，稳定可重复。手机端验收要点：Exo 缺省切 rtmp 频道自动切
MPV/IJK（预判选核）、IJK 1.0.2 白名单修复后直接可播、手动切 Exo 被拦截
toast（PLAYBACK-COMPAT-DESIGN §三 / rtmp-live-compat-ijk-whitelist 记忆）。
