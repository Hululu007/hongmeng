# epg-tool — 自建 EPG 节目单服务（市场条目源）

> DsPlayer 服务包：把上游 **iptv-tool** 的 EPG 核心裁成 headless 服务，
> 装后自动创建「EPG 节目单服务」（php -S），为电视页提供稳定的节目单数据源。

## 与上游的关系

| 项 | 内容 |
|---|---|
| 上游 | [taksssss/iptv-tool](https://github.com/taksssss/iptv-tool)（GPL-2.0，PHP + SQLite） |
| 许可策略 | **独立插件包分发 + 保留原许可**（用户 2026-10-16 拍板）：上游文件逐字不改随包分发，GPL 全文 `LICENSE.iptv-tool.txt`；DsPlayer 主仓仅收录打包脚手架与引导层，不含上游代码本体于源码树的编译链路 |
| 我们的改动 | 仅新增 `router.php` 引导层（物理分离、不 patch 上游文件）：建表引导 / 短路由重写 / 数据新鲜度自愈（替代上游 crond 常驻循环）；`vendor/assets/defaultConfig.json` 预置 51zmt 数据源 |
| 裁剪 | 20MB → 1.4MB（裁管理页 UI/tinyfilemanager/phpliteadmin/Parsedown；清单见 build_zip.py 头注释） |

## 包结构

```
epg-tool-<版本>.zip
├── server.json              安装指令（runtime=php / port 5678 / autoStart）
├── router.php               DsPlayer 引导层（新增代码）
├── index.php public.php …   上游查询/抓取核心（GPL-2.0 逐字不改）
├── assets/                  opencc + 默认配置（裁剪后）
└── LICENSE.iptv-tool.txt    上游许可全文
```

## 安装与使用

1. 先装 `php` 运行时插件（市场 env 类）；
2. 装本包 → 自动创建「EPG 节目单服务」（`php -S 0.0.0.0:5678 router.php`）并自启；
3. 首次请求触发后台抓取（51zmt 全量约 1 分钟），之后 6 小时自动刷新；
4. 电视设置 → EPG 设置 → 选「本机自建服务」，或手动填
   `http://127.0.0.1:5678/index.php?ch={name}&date={date}`。

## 发布流程

```bash
python plugins/epg-tool/build_zip.py <版本>   # 产物 pack/dist/epg-tool-<版本>.zip
```

→ 拷到 `<dsplayer-plugin>/packages/`（旧版删除）→ `market.json` 更新
version/size/md5/changelog/updatedAt + README 条目表 → push → raw 复核。

升上游版本：重新 sparse clone 上游 `epg/` → 重放 build_zip.py 的裁剪清单 →
双处升版本（server.json + 脚本默认值）。
