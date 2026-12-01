# v0.5.3 — 插件体验补全：IJK 卡片切换内核 + 打开 Web 直达 + 接入约定与杜绝机制

- **IJK 插件卡片补「切换内核」按钮**（与 MPV 卡同款，原位弹内核切换面板，Exo/MPV/IJK 任切）
- **binary 服务插件卡（mediaProxy 等）补「打开 Web」直达按钮**：运行中直达 Web 管理页（与「服务」tab 同款），未运行点击弹提示引导；server 服务包在「服务」tab 已有不受影响
- **桥接插件零壳子改动接入**：R8 混淆自动兜底（convention 注入，第三方开不开混淆都可用）/ 市场 id 映射单一事实源 / 第三方 apk 条目 `pkg` 字段通用判定——以后其他人开发的插件不再需要改壳子代码
- **新增内置插件的杜绝机制**：`_cardOf` 漏分支改为 fail fast（红屏即暴露）+ 覆盖性测试对账 + CLAUDE.md 落「插件体系接入约定」
- 仓库卫生：清理误入库的 plugin_ijk 构建产物

> 从 v0.5.0~v0.5.2 升级：覆盖安装即可，插件与配置不受影响。

## 校验

SHA-256 见 `SHA256SUMS`（`sha256sum -c SHA256SUMS`）。

---
完整变更档案：[docs/changelog/v0.5.3.md](https://github.com/hjdhnx/DsPlayer/blob/main/docs/changelog/v0.5.3.md)
