# 签名轮换血统（release-signing）

定版（2026-12-05，用户令：每个壳都要能换签名覆盖安装）：本壳发布签名支持
**密钥轮换**——新钥签出的包可直接覆盖安装旧钥包、数据不丢，走 Android
APK Signature Scheme v3/v3.1 的签名血统链（lineage）。形态与凡人线已验通的
口径一致：双套 Secret、lineage 由 CI 构建时现生成不入仓、双钉校验、每版
拆包验签名三断言。

## 一、形态总览

- Gradle 仍以旧钥签名（本体 `signingConfigs.debug` + 注入的
  `~/.android/debug.keystore`，口径不动）；Gradle 签名 DSL 挂不上 v3
  血统链，故 release 工作流在构建后以 **apksigner 双签重签**全部产物
  （本体三 ABI + MPV 内核插件，同钥同链）。
- 重签产物签名块构成（本机以 v2026.12.9 实包同参复刻实证）：
  - v2 段：旧钥签（API 24–32 口径；API 24–27 设备只认 v2，身份不变）；
  - v3 段：旧钥为当前签名者并携血统链（API 28–32）；
  - v3.1 段：新钥为当前签名者并携血统链（API 33+）；
  - 血统链顺序恒为 旧钥证书 → 新钥证书。
- 覆盖安装成立条件（平台规则）：同一 applicationId
  （`com.duoyuan.heying`）+ versionCode 递增 + 签名兼容——API 28+ 设备以
  血统链证明新钥是旧钥的合法轮换后继，API 24–27 设备走 v2 旧钥身份。
  两条路都认账，覆盖装数据保留。

## 二、材料路线（密钥存放口径）

| 材料 | 存放 | 证书 SHA-256（公开，可入仓） |
|---|---|---|
| 旧钥 keystore | CI Secret `ANDROID_DEBUG_KEYSTORE_B64`（既有）；维护者本机 `~/.android/debug.keystore` | `6930c9183a9ae68ec45adbca977962e052f245765dac640c28f46526cb9137bb` |
| 新钥 keystore | CI Secret `ANDROID_RELEASE_KEYSTORE_V2_B64`；维护者本机副本在构建机本地（不入仓） | `3398f373827e972317c19576a822d5995d7160cfa3f1315fc2639236652c8c21` |
| 新钥口令 | CI Secret `ANDROID_RELEASE_KEYSTORE_V2_PASSWORD`（只写不可读） | — |
| 血统链 lineage | **不存放**：CI 构建时以两钥现生成（`apksigner rotate`）；亦可从任一已发轮换包以 `apksigner lineage --in <apk> --print-certs` 读回 | — |

- 新钥参数：别名 `hongmeng-release`，RSA 4096，有效期 30 年
  （2026-12-05 生成）。私钥与口令绝不入仓、绝不落盘明文，只走 CI Secret。
- 双钉：release.yml 顶层 env 钉死两枚证书指纹
  （`LEGACY_SIGNER_SHA256` / `RELEASE_SIGNER_SHA256`）；恢复步校验新钥
  Secret 实持证书对新钉、签名自证步按形态逐包对钉，错钉硬拦。
- 旧钥 Secret 在存量设备退场前**不得删除**：血统链的根是它，且
  API 24–27 设备的覆盖装全靠 v2 旧钥身份。

## 三、CI 接线（.github/workflows/release.yml）

1. 「恢复轮换新钥」步：两件 V2 Secret 齐全 → 还原新钥并对钉，输出
   `has_rotation_signing=true`；不全 → 输出 false 并打 warning，本构建
   为旧钥单签形态。
2. 「轮换重签」步（仅 true 时）：`apksigner rotate` 现生成 lineage →
   对全部产物 `apksigner sign --ks 旧钥 --next-signer 新钥 --lineage`
   → 粗自证 v3.1 为 true。
3. 「签名自证」步（发版门）：逐包 `apksigner verify` 须过；双签形态另断
   当前签名者含新钥证书、血统链首位＝旧钥且末位＝新钥；单签形态断
   签名者＝旧钥。任一不过硬拦，产物不出 android job。

## 四、正式切换检查清单（下一版起换新钥签，由发版执行方逐项走）

能力已备齐（新钥已生成、双 Secret 已就位、工作流已接线），切换即下一次
发版，清单如下：

1. `gh secret list --repo hoyittvggfh45/duoyuan-heying` 确认三件 Secret 在位
   （`ANDROID_DEBUG_KEYSTORE_B64` + 两件 `ANDROID_RELEASE_KEYSTORE_V2_*`）。
2. 升版文档门照常（pubspec + 版本档案 + 归档指针同笔），打 tag 触发构建。
3. CI 日志确认：「恢复轮换新钥」输出对钉成功、「轮换重签」对四件产物
   逐件执行、「签名自证」打出双签形态对钉行。任一步缺失或 warning
   出现即停，先查 Secret 再重跑，**不得以单签形态冒充轮换版发布**。
4. 拆包验执行第五节三断言，全过才发 Release / TG。
5. MPV 内核插件的市场分发副本以本版 Release 资产刷新（同钥同链，
   免市场副本与 Release 副本形态分叉）。
6. 真机覆盖装实测：旧钥版（≤v2026.12.9 任一版）直装本版，确认装得上、
   数据在、能启动。**此项完成前，发布说明须如实标注「覆盖装待真机验」**；
   验通后在本文件本节留一行记录（版本 + 日期）。
7. 若构建异常需暂缓轮换：删除或改名两件 V2 Secret 即回到单签形态
   构建；但已装轮换版的设备不得再推单签包覆盖（平台对「退回旧钥单签」
   的认账未经本线实测），暂缓期间轮换版设备单列处理。

## 五、每版拆包验 · 签名三断言（发版门固定项）

自轮换版起，**每一版**拆包验都必须带签名三断言（对象＝arm64 主包，
其余产物抽验同法），缺一不发：

1. **证书链旧→新**：`apksigner lineage --in <主包> --print-certs`
   首位证书 SHA-256 ＝ `6930c918…37bb`（旧钥）、末位 ＝
   `3398f373…8c21`（新钥），顺序不得颠倒、不得缺节。
2. **lineage passed**：`apksigner verify --verbose --print-certs <主包>`
   验过，且 v2、v3、v3.1 三方案均为 true；API 33+ 口径行签名者＝新钥
   证书、API 24–32 口径行签名者＝旧钥证书。
3. **同包名覆盖条件**：`aapt dump badging <主包>` 包名 ＝
   `com.duoyuan.heying`（与上版一致）、versionCode 严格大于上版。

（三断言的全文指纹见第二节双钉；轮换版之前的存量版本为旧钥单签，
其拆包验按旧口径只断签名者＝旧钥，不在此列。）

## 六、后续轮换（预告）

再下一次轮换同法：生成 V3 新钥一套 Secret、双钉更新为
LEGACY＝当前新钥、RELEASE＝V3 证书，血统链延长为三节
（旧钥→新钥→V3）。链的每一节证书都必须保住对应 Secret，
任一节丢失即该节之后无法再延长链。
