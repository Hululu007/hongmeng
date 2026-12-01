# v0.5.1 — 补丁：IJK 插件卡片缺失 + 市场判定未安装修复

v0.5.0 引入的 IJK 插件在**插件页不显示卡片**（被兜底渲染成第二张「AI 助手」卡）、**市场安装后仍显示「未安装」**——两处 descriptor 映射登记遗漏，物理安装与播放功能本身不受影响。本版修复显示与判定。

## 修复

- **市场安装判定**：`descriptorIdOf` 补登记 IJK 映射（漏登记回退完整包名与市场条目 id 对不上 → 恒判未安装）；安装后计数正确（10 → 11）
- **插件页 IJK 卡片**：`_cardOf` 分发器补 IJK 分支 + 新增 IJK 卡片（启用开关 / 版本双概念 / 卸载；桥接插件无固化通道）
- 跨包 so 探测加 `DSDEBUG-NATIVE` 诊断日志（排障第一现场）

> 从 v0.5.0 升级的用户：覆盖安装本包即可，IJK 插件数据/配置不受影响。

## 校验

SHA-256 见 `SHA256SUMS`（`sha256sum -c SHA256SUMS`）。

---
完整变更档案：[docs/changelog/v0.5.1.md](https://github.com/hjdhnx/DsPlayer/blob/main/docs/changelog/v0.5.1.md)
