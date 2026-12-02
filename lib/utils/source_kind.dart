import 'package:ds_player/models/t4/t4.dart';

/// 源类型判定（docs/reader/READER-DESIGN.md §3.6 + BOOKSHELF-DESIGN.md §3.3）：
/// **drpyS config 的 `类型` 字段优先**（小说/漫画/图片等），源名后缀标签
/// `[书]/[画]/[漫]` 兜底（实测 126/314 个源无类型字段）。
/// 仅用于 UI 预判与书架统一书柜联动，**不改变数据流**——play 解析出的
/// 协议前缀（novel:// / pics://）才是最终裁判。
enum SourceKind { video, novel, comic }

SourceKind resolveSourceKind(T4Site site) {
  // 类型字段（drpyS config `类型`：影视/小说/漫画/图片/短剧/音乐/听书…）
  switch (site.category) {
    case '小说':
      return SourceKind.novel;
    case '漫画':
    case '图片': // pics:// 协议源（爱推图/推图网等）
      return SourceKind.comic;
  }
  // 源名标签兜底
  return guessSourceKind(site.name);
}

/// 源名标签判定（历史入口，resolveSourceKind 的兜底层）
SourceKind guessSourceKind(String siteName) {
  if (siteName.contains('[书]')) return SourceKind.novel;
  if (siteName.contains('[画]') || siteName.contains('[漫]')) {
    return SourceKind.comic;
  }
  return SourceKind.video;
}

/// 自动全屏阅读的**解析期**判据（2026-12-02 分流阅读器批）：触发与否
/// 只看解析产物类型，不再过 [resolveSourceKind] 站点预判——影视站的
/// 小说/图片分流产物（novel:// / pics://）预判是 video 却照样该自动
/// 全屏，旧判据在 DetailController.onInit 按预判先行算死、把这条路挡
/// 在门外（潮流AV 站内小说真机实锤）。站点预判只保留驱动详情页过渡
/// 视觉（解析前），触发以本函数为准。
///
/// [explicit] = 入口显式入参（书架直点 DetailArgs.autoReader），恒优先；
/// 否则偏好 [pref] 开且产物为 novel/pics 才触发。纯视频产物永不命中。
bool readerAutoFullscreenOnResolve({
  required bool pref,
  required bool explicit,
  required PlayType resolvedType,
}) =>
    explicit ||
    (pref &&
        (resolvedType == PlayType.novel || resolvedType == PlayType.pics));

/// 全类别归一化（比 resolveSourceKind 的三分粒度细，供自定义 tab 过滤用，
/// docs/ui/CUSTOM-NAV-TAB-DESIGN.md §2.2）。**与 resolveSourceKind/_isMusicSite
/// 双口径禁合并**（红线 R8）：本函数只回答「列表可见性」，播放行为
/// （音乐接管/书架分流）判定互不影响。
String siteCategoryOf(T4Site site) {
  final c = site.category.trim();
  if (c.isNotEmpty) return c;                    // ① category 字面优先
  if (site.name.contains('[书]')) return '小说';  // ② 标签兜底：[书][画][漫] 与 guessSourceKind 同口径
  if (site.name.contains('[画]') || site.name.contains('[漫]')) return '漫画';
  if (site.name.contains('[听]')) return '听书';   // [听] 为本设计扩展兜底（guessSourceKind 无此分支）
  return '影视';                                  // ③ 缺省与导入补齐口径一致
}
