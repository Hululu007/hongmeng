# 实验室·Linux 沙盒（PRoot）设计

> 状态：已实施（2026-10-13 小米 K60 Ultra 真机全链验收：安装/apk add nodejs/假 root/GID 注入/端口直通全过）
> ｜ 最后更新：2026-10-13 ｜ 关联版本：v0.9.10 ｜ 关联代码：lib/services/sandbox/、lib/pages/lab/sandbox_page.dart、plugins/proot/

## 一、是什么

免 root 在安卓手机上运行完整 Linux 环境（Termux PRoot 用户态沙盒），用户在沙盒内自由安装服务软件（`apk add nodejs ffmpeg`…）并注册为 DsPlayer 常驻服务——把 PC 端「自装服务」的体验搬到 Android。

调研来源：Kelivo（github.com/Chevey339/kelivo，AGPL-3.0）——**仅借鉴机制思路，代码独立实现**；PRoot 二进制取 Termux 官方池 pinned 版（GPL-2.0+，独立进程执行无许可传染）。

## 二、组成

| 层 | 位置 | 说明 |
|---|---|---|
| 插件（市场 `proot`） | `plugins/proot/` | arm64 四件套：`libproot_exec.so`（入口）/`libproot_loader.so`（PROOT_LOADER）/`libtalloc.so`（运行时复制为 SONAME `libtalloc.so.2` 暂存 tmp）/`libandroid-shmem.so`；binary-runtime 形态，bin/ 下 ELF 安装期自动补执行位 |
| 模型层 | `lib/services/sandbox/sandbox_model.dart` | 镜像清单（Alpine 3.22.5 arm64 推荐 / Ubuntu 24.04.4，sha256 对官方钉定；官方/清华/华为镜像变体）、`buildProotArgv`（两种命令模式）、`buildProotEnv`、env.json 序列化 |
| 安装/执行 | `lib/services/sandbox/sandbox_service.dart` | 下载（裸 HttpClient 流式+sha256）→ 自研 tar.gz 解压 → patch（DNS/hosts/GID 3003/apk 换源）→ 原子 rename；`runCommand`（sh -lc 包裹防注入）；`buildServiceLaunch`（服务化参数生成） |
| tar 解压器 | `lib/services/sandbox/tar_gz_extractor.dart` | 流式 gzip+tar：GNU 基本头+LongLink；hardlink 按「相对包根」解析以**复制**语义落盘；带 x 位文件收集后经 kernel_plugin MethodChannel chmod 批量补执行位 |
| UI | `lib/pages/lab/sandbox_page.dart` | 三卡：环境（安装/进度/重装/卸载）、快速命令（流式输出+停止）、沙盒服务（表单注册 → ServiceManager，executable=`__plugin:proot__/bin/libproot_exec.so` 占位符） |

目录布局（`<appSupport>/sandbox/`）：`rootfs/`（当前环境）、`staging/`、`downloads/`、`tmp/`（talloc 暂存+PROOT_TMP_DIR）、`env.json`（就绪判据）。

## 三、启动命令形态（对齐 Kelivo/Termux 惯例）

```
libproot_exec.so --root-id --link2symlink --kill-on-exit
  -r <rootfs> -w /root
  -b /dev -b /proc -b /sys
  /usr/bin/env -i HOME=/root PATH=… LANG=C.UTF-8 TERM=xterm-256color
  /bin/sh -lc 'cd -- "$1" && eval "$2"' ds <cwd> <command>
```

宿主侧 env：`PROOT_LOADER` / `PROOT_TMP_DIR` / `TMPDIR` / `LD_LIBRARY_PATH=<tmp>:<插件bin>`（`includeParentEnvironment: false` 清洁环境）。

## 四、踩坑记录（勿重踩）

1. **rootfs 解压不能用现成方案**：toybox tar 对 Alpine 的**绝对路径硬链接**（`bin/su -> /bin/busybox`）报 `can't link` 失败、且 chown 失败的条目被静默跳过；archive 包把 hardlink 落成**空文件**（busybox 体系静默全废）。必须走自研 TarGzExtractor。
2. **`bin/sh` 存在性检查必须 Link 感知**：rootfs 内符号链接指向 guest 视角绝对路径（`/bin/busybox`），`File.existsSync()` follow 后误判 false → 安装链静默中断（实锤：模拟器 18:02 前三轮假卡死）。用 `Link.existsSync() || File.existsSync()`。
3. **执行位**：Dart 建文件无 x 位，rootfs 内 bin/lib 无 x 则 guest 内 execve EACCES；批量 chmod 走 kernel_plugin MethodChannel（实测 21 文件 31ms）。
4. **Dart 无 `0o` 八进制字面量**（`0o755` 是语法错误），用十进制（0o111=73/0o755=493）。
5. **模拟器限制（雷电 Android 9 实锤）**：app uid 下 `ptrace(TRACEME): Permission denied`（SELinux 是 Permissive，非 SELinux 拒——内核层面拒绝 app 域 ptrace）；shell uid 不拒但 arm64-on-x86_64 双重转译下 exec 卡死。**沙盒执行验证必须真机**（Termux/Kelivo 生态证明真机 untrusted_app 域允许 same-uid ptrace）。
6. 服务化 env 值（PROOT_LOADER/LD_LIBRARY_PATH）在注册时展开为绝对路径写入——`__plugin:` 占位符只锚定串首，LD_LIBRARY_PATH 双路径无法整段占位；插件目录路径与版本无关不漂移，但**服务导出到其他设备失效**（已知边界）。

## 五、验收状态

- ✅ 单测：`test/sandbox_model_test.dart`（12）+ `test/tar_gz_extractor_test.dart`（5）；analyze 零问题
- ✅ 模拟器（雷电）：proot 插件检测、Alpine 下载（清华）+sha256+解压（520 条全量）+patch+原子切换+env.json 全链；proot 主程序 exec/loader/talloc/参数解析全通（错误信息正常输出）
- ❌ 模拟器：ptrace 执行（平台限制，见 §四.5，模拟器只验安装链与 UI）
- ✅ **真机验收（2026-10-13 小米 K60 Ultra / Android 13 / MIUI，全过）**：
  1. run-as 布置四件套（模拟市场安装）→ 实验室沙盒页装 Alpine（下载→解压→chmod→patch→rename→env.json 4 秒内完成）；
  2. `uname -a; cat /etc/alpine-release; id` → `aarch64` / `3.22.5` / **`uid=0(root)`**（假 root 生效）+ `3003(android_inet)`（GID patch 生效）；
  3. `apk update && apk add nodejs curl` → 清华源 26173 包、node **v22.23.2** 可用（75MiB/35 包）；
  4. 沙盒内 node http 服务监听 18080 + `curl 127.0.0.1:18080` → **`DS_SB_OK`**（localhost 端口直通，host/guest 共享网络栈）；
  5. 自动化通道 `action sandbox --es arg '...'`（输出 logcat [DSDEBUG]）。
- ⏳ 遗留观察项：服务注册表单的 UI 手工操作（argv 形态已被实际命令链验证）；Ubuntu 镜像未实测（同代码路径，仅体量差异）。
