# v0.5.2 — 补丁：修复 release 包切换 IJK 内核 ClassCastException

荣耀等机型 **release 包**切换 IJK 播放内核报 `java.lang.ClassCastException`（debug 包正常）：桥接契约接口被 R8 混淆改名，插件加载时接口类出现两份导致转型失败。已保留契约接口原名。

> 从 v0.5.0/v0.5.1 升级：覆盖安装本包即可，IJK 插件与配置不受影响。

## 修复

- release 混淆保留桥接契约接口原名（`proguard-rules.pro` 新增 keep 规则）——修复切 IJK 报 ClassCastException，桥接式插件恢复正常加载

## 校验

SHA-256 见 `SHA256SUMS`（`sha256sum -c SHA256SUMS`）。

---
完整变更档案：[docs/changelog/v0.5.2.md](https://github.com/hjdhnx/DsPlayer/blob/main/docs/changelog/v0.5.2.md)
