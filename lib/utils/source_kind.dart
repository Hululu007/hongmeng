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
