/// 条目点击统一分发（action/folder/msearch/普通四态），5 处列表入口共用：
/// 首页 home_controller / 点播 vod_page / 搜索 search_page /
/// 收藏 favorite_page / 源内搜索 self_search_page
/// （docs/t4/FOLDER-DESIGN.md §3.2）
library;

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/pages/action/action_entry.dart';
import 'package:ds_player/pages/detail/detail_controller.dart' show DetailArgs;
import 'package:ds_player/pages/detail/site_audio_detail_page.dart';
import 'package:ds_player/pages/fanqie/fanqie_audio_detail_page.dart';
import 'package:ds_player/pages/fanqie/fanqie_comic_detail_page.dart';
import 'package:ds_player/pages/fanqie/fanqie_novel_detail_page.dart';
import 'package:ds_player/pages/search/search_controller.dart';
import 'package:ds_player/router/app_pages.dart';
import 'package:ds_player/services/fanqie/fanqie_sites.dart';
import 'package:ds_player/utils/site_zone.dart';
import 'package:flutter/widgets.dart' show BuildContext;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';

/// 目录嵌套软上限：防脏源自环数据无限压栈（正常源层级 ≤ 5）。
/// 由 FolderArgs.depth 计数实现——勿用「查路由栈层数」：Navigator 1.0
/// 命令式 push 下无公开 API 枚举栈内 named route（§3.3）
const int folderMaxDepth = 30;

/// 目录页参数；tag = 层级隔离键（微秒时间戳 + 自增序号，同微秒也唯一），
/// 嵌套 push 的同名路由各挂各的 FolderController，pop 时随路由自动 onClose
class FolderArgs {
  final T4Site site;
  final T4Vod folder; // 被点开的目录条目

  /// 当前层级（外层入口 push 根目录 = 1）
  final int depth;

  /// 面包屑路径名（根目录名…当前目录名，**含自身**）：目录页路径条显示 +
  /// 点路径段跳级（popUntil 按 depth 判定落点，网盘式体验）
  final List<String> path;
  final String tag;

  static int _seq = 0;

  FolderArgs({
    required this.site,
    required this.folder,
    required this.depth,
    this.path = const [],
    String? tag,
  }) : tag = tag ?? '${DateTime.now().microsecondsSinceEpoch}_${_seq++}';
}

/// 小说落点判据（2026-12-03 小说统一落点批，纯函数、契约测试
/// 钉死）：站点归小说区（siteZoneOf 单点口径），或条目分类明示
/// 小说（影视站分流小说在列表层唯一可得的标记）。action/folder/
/// msearch 三态不经本判据（在 openVod 里先行分发，语义不变）。
bool isNovelDetailTarget(T4Site site, T4Vod vod) =>
    siteZoneOf(site) == SiteZone.novel || vod.vodClass.contains('小说');

/// 小说统一落点：番茄虚拟站 → 番茄形态小说详情页；其余站点 →
/// 同页站点形态。DS 通用详情页不再接小说（用户 2026-12-03 令：
/// 不论什么小说源，点开落番茄小说详情页、点读进番茄小说阅读器）。
void openNovelDetailPage(T4Site site, T4Vod vod) {
  if (site.key == FanqieSites.novelKey) {
    Get.to<void>(
      () => FanqieNovelDetailPage(
        bookId: vod.vodId,
        title: vod.vodName,
        cover: vod.vodPic,
      ),
    );
  } else {
    Get.to<void>(
      () => FanqieNovelDetailPage.site(
        siteKey: site.key,
        vodId: vod.vodId,
        title: vod.vodName,
        cover: vod.vodPic,
      ),
    );
  }
}

/// 条目点击统一分发：action 条目走动作流程并回传结束信号；folder 条目
/// push 目录页（下一层）；msearch 条目拿搜索词跳全局搜索；普通条目进详情。
///
/// [depth] = 当前目录层级（外层列表入口传 0，目录页内点击传 args.depth）。
/// [folderPath] = 当前目录的面包屑路径名（目录页内点击传 args.path），
/// 子目录 path = 父路径 + 子目录名，根目录入口不传（自动取 [T4Vod.vodName]）。
/// [categoryTid] = mergeList 源的合并上下文（docs/t4/MERGE-LIST-DESIGN.md §三）：
/// 点播页传当前 tid（'' = 推荐流合并），详情页把整流并表「合并播放」选集；
/// 其他入口不传（null → merge 不生效，退化普通单集详情）。
/// [onAction] = action 动作信号回调，各入口自行消化：刷新列表 / 跳源内
/// 搜索 / 丢弃——类型为 [ActionExitSignal]（action_entry.dart:19，含
/// refresh/selfSearch 两字段）；不建议顺带重命名，会碰 5 处调用点。
/// [tabId] = 特化标签页 id（docs/ui/CUSTOM-NAV-TAB-DESIGN.md §三）：详情
/// 换源收敛在该 tab 过滤域内；其他入口不传保持全局行为。
Future<void> openVod(
  BuildContext context,
  T4Site site,
  T4Vod vod, {
  int depth = 0,
  List<String>? folderPath,
  String? categoryTid,
  String? categoryName,
  String? tabId,
  required void Function(ActionExitSignal signal) onAction,
}) async {
  if (vod.isAction) {
    final signal = await handleVodTap(context, site, vod);
    onAction(signal);
    return;
  }
  if (vod.isFolder) {
    if (depth >= folderMaxDepth) {
      SmartDialog.showToast('目录层级过深');
      return;
    }
    // ⚠️ preventDuplicates: false 必传——getx fork 的 toNamed 默认
    // preventDuplicates = true，目录页内点子目录时 currentRoute 已是
    // '/folder'，push 会被静默吞掉（点了没反应且无报错）；先例见
    // action_entry.dart:115,167
    Get.toNamed(
      Routes.folder,
      arguments: FolderArgs(
        site: site,
        folder: vod,
        depth: depth + 1,
        path: [...?folderPath, vod.vodName],
      ),
      preventDuplicates: false,
    );
    return;
  }
  // msearch 条目（TVBox 源生态约定，SOURCE-COMPAT #27）：列表条目本质是
  // 搜索关键词入口——不进详情，拿搜索词走全局搜索。arguments 预填通道与
  // 「手动输入后点搜索」同路（search_page initState → _submit），只搜默认
  // 源/聚合等设置由搜索页既有逻辑消化，此处零特判
  if (vod.msearchKeyword != null) {
    final kw = vod.msearchKeyword!;
    // 已在全局搜索页（热搜卡/搜索结果内点击）：就地驱动常驻控制器重搜——
    // 再 push 一层搜索页要返回 N 次，且与「手输词点搜索」行为不一致
    // （push_inbox.search 同款判定；热搜=首页源 msearch 词条实锤 2026-10-03）
    if (Get.currentRoute == Routes.search &&
        Get.isRegistered<SearchController>()) {
      Get.find<SearchController>().search(kw);
      return;
    }
    // preventDuplicates: false：源内搜索页等场景 push /search 时当前路由
    // 可能与搜索相关，默认 true 会被静默吞掉（同 folder 分支先例）
    Get.toNamed(Routes.search, arguments: kw, preventDuplicates: false);
    return;
  }
  // 听书区分发（2026-12-03 用户令「听书不管什么来源一律进番茄听书
  // 播放面」）：听书区源的普通条目不落 DS 通用详情页（视频形态页），
  // 番茄听书虚拟站回番茄听书详情页、其余站点进站点听书详情页（同
  // 形态）。判据走 site_zone 单点 siteZoneOf/isAudioSite，与
  // DetailController._isMusicSite 判定式同源。一处覆盖全部 openVod
  // 调用方：听书区浏览面、全局/源内搜索、分类、目录、收藏夹、点播页。
  if (siteZoneOf(site) == SiteZone.audio) {
    if (site.key == FanqieSites.audioKey) {
      Get.to<void>(
        () => FanqieAudioDetailPage(
          bookId: vod.vodId,
          title: vod.vodName,
          cover: vod.vodPic,
        ),
      );
    } else {
      Get.to<void>(
        () =>
            SiteAudioDetailPage(site: site, vod: vod, categoryTid: categoryTid),
      );
    }
    return;
  }
  // 小说统一落点（2026-12-03）：判据命中不进 DS 通用详情页。
  // 小说区浏览面、点播分类页、全局搜索、收藏等共用本分发的入口
  // 一并生效；视频/短剧/漫画判据不命中、落点不变（听书在上一
  // 分支已分发）。
  if (isNovelDetailTarget(site, vod)) {
    openNovelDetailPage(site, vod);
    return;
  }
  // 漫画区分发（2026-12-03 漫画全来源统一批，用户令「不管什么
  // 漫画源一律进番茄漫画阅读器」）：漫画区源条目落番茄漫画详情
  // 页，判据走 siteZoneOf 单点（与上方听书分支同点）。影视区站
  // 的分流漫画事前不可判型，不在此列——仍进站点自身详情，解析
  // 出 pics 后由阅读链自动全屏进番茄漫画阅读器。
  if (siteZoneOf(site) == SiteZone.comic) {
    Get.to<void>(() => FanqieComicDetailPage(site: site, vod: vod));
    return;
  }
  Get.toNamed(
    Routes.detail,
    arguments: DetailArgs(
      siteKey: site.key,
      vod: vod,
      // tid 原样透传：'' = 推荐流合并（推荐页入口），null = 不支持的入口
      categoryTid: categoryTid,
      // 合并线路名后缀（来源分类名，如「儿歌」/「推荐」）
      categoryName: categoryName,
      // 特化标签页 id（详情换源收敛过滤域；null = 全局）
      tabId: tabId,
    ),
  );
}
