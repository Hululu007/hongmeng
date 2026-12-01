# 多配置接口管理（SOURCE-PROFILE）

> 状态：已实施 ｜ 最后更新：2026-09-15 ｜ 关联代码：lib/services/site_service.dart
> 对标成品「接口配置」页（[UI-DESIGN.md](../ui/UI-DESIGN.md) §5）：多份配置 URL 各自成组，
> 单选启用、拖拽排序、一键整体切换。现状 `SiteController.configUrls` 只是 URL 列表，
> 导入即全量合并进 `sites`——多配置互相污染，无法整体切换。

## 一、数据模型（`lib/services/site_service.dart` 扩展）

```dart
class SourceProfile {
  final String id;        // 'manual_<ms>' 或 url 的 md5 前 8 位
  final String name;      // 默认取 url host，可改
  final String url;       // 配置 JSON 地址（可空 = 纯手动 profile）
  final bool enabled;     // 当前启用（全局有且仅一个 true）
}
```

Hive `site` box 存储：
- `profiles`: `List<SourceProfile.toMap()>`
- `activeProfileId`: String
- `profileSites:<profileId>`: 该 profile 的站点集（`T4Site.toDbMap()` 列表）
- `sites`（现 key）**保留**：语义变为「当前启用 profile 的站点 + 手动添加源」的合成视图，
  启动时由 `_rebuildSites()` 重建，避免页面层改动。

`T4Site` 加来源字段 `fromProfile:String?`（手动添加为 null）——切 profile 时手动源保留、
带 `fromProfile` 的源整体替换。

## 二、行为定义

1. **导入配置 URL** → 创建 profile 并请求解析（`importConfigJson` 逻辑复用，结果写入
   `profileSites:<id>` 而非直接并入），成功后 `_rebuildSites()`。
2. **启用某 profile（radio 单选）** → `_rebuildSites()`：`sites = profileSites(active) + 手动源`；
   若 `current` 不在新集合，`setCurrent(firstOrNull)`。
3. **刷新**：下拉/按钮触发重新 GET 该 profile URL → 覆盖 `profileSites:<id>` → 重建。
   启动时后台静默刷新当前 profile（不阻塞 UI，失败静默）。
4. **删除 profile** → 删 `profileSites:<id>`，若是 active 则切到第一个。
5. **拖拽排序**：`ReorderableListView`，顺序只影响 profiles 列表展示（无其它语义）。
6. **迁移**：旧 `configUrls` 非空时首次启动自动转为 profiles（url → profile，逐个请求解析，
   第一个设为 active），完成后清空 `configUrls`。手头已有 `sites` 里带 config 来源无法区分——
   ponytail：不追溯，转换后第一次重建会把 sites 重置为 active profile + 手动源（fromProfile 全 null
   的旧源视为手动源保留）。

## 三、UI（设置页内新分组「接口配置」，对标成品样式）

```
[+ 添加接口]（对话框：名称 + URL）
─ 每行：radio(启用) | 名称 | host 副标题(站点数) | 「当前使用」徽标(active) | ⋮菜单(刷新/重命名/删除)
长按或拖拽手柄排序
```

- radio 点击 = 启用该 profile（二、2）。
- 行尾副标题：`N 个站点 · 上次刷新 hh:mm`（刷新时间存 profile map 内 `lastRefresh`）。

## 四、边界

| 场景 | 行为 |
|---|---|
| 配置 URL 请求失败 | toast 失败，profile 保留旧站点集 |
| active profile 被删 | 切到列表第一个，无则 sites 只剩手动源 |
| URL 返回无 sites 数组 | 保持旧集 + 报错（复用 importConfigJson 校验） |
| 收藏/历史 | 不受影响（存 SiteTuple 三元组，与 profile 无关） |

## 五、实施清单

1. `SourceProfile` 模型 + box key（storage_key.dart 加 `profiles/activeProfileId/profileSites/`）。
2. `SiteController`：profiles 管理、`_rebuildSites()`、迁移逻辑、启动静默刷新。
3. `T4Site.fromProfile` 字段（toDbMap/fromDbMap/fromJson 同步）。
4. 设置页「接口配置」分组（ReorderableListView + radio + ⋮菜单 + 添加对话框）。
5. 验收：导入两个真实配置 → 切换后源列表整体替换且手动源保留；收藏/历史/换源链路回归；
   重启后 active 与列表持久。
