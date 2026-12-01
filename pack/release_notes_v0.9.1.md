# v0.9.1 — cat 源精准识别 + 同名源覆盖收敛

> Android 本体 0.9.1+83 ｜ 2026-10-07 ｜ 单笔功能补丁（v0.9.0 后 1 笔提交）

## 修复与优化

### 📥 cat 源导入精准识别

- `.js` 源含 `export default new Spider` 或 `__jsEvalReturn` 特征时精准识别为 cat 源（置顶判定）——此前 cat 源里若同时含 `var rule`/`async`/`meta:` 字样，会被误判成 ds/dr3 源落错目录；命中后正确落 `spider/catvod/`。

### 🧹 同名源覆盖收敛（防多版本堆积）

- QQ/网盘下载的同名文件会带 `(1)` 序号后缀缓存，此前导入会堆积成同一源的多份文件；
- 现在落盘前识别版本更迭：提示「已存在同名源，确认后将覆盖」，确认后更新原文件并自动清掉全部旧版本变体；
- 订阅（sub）导入的同名提示行为不变。

---

| 资产 | SHA256 |
|---|---|
| DsPlayer-0.9.1-arm64.apk | db1d49382f8fb27f2d1a1ba2a80e992c774383ee46711dacddd3bad1b9b26041 |
| DsPlayer-0.9.1-arm32.apk | eaf821cede7a1a1500af3aac6e9f1306453ec1feba650b65782cf85605648627 |
| DsPlayer-0.9.1-x86_64.apk | edf6cab620a8c65ec1f6a83bf49ce94177f9b1b98f16f82dacba479edfa9bad8 |
| DsPlayer-0.9.1-windows-x64.zip | cec4d219464516372ec70bf6eaa7700fcdf25639d925a8b0630de24666542f07 |
