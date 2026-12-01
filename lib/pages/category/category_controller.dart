/// cr 跳转分类页（FongMi CLICKER 约定）：cr JSON 数组的全部 {id,name} 作
/// 分类 tabs，每个 tab 直接 GET 对应 id 拿列表（T4Client.customList）。
/// tag 隔离与 FolderArgs 同款——分类页内下钻再叠分类页时两层并存，
/// 无 tag 会共享控制器串页
library;

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/common/widgets/paged.dart';
import 'package:ds_player/router/app_pages.dart';
import 'package:ds_player/utils/clicker_text.dart';
import 'package:ds_player/services/t4/t4_client.dart';
import 'package:flutter/widgets.dart' show Route;
import 'package:get/get.dart';

class CategoryArgs {
  final T4Site site;
  final String title;

  /// 全量 tab（cr JSON 数组）
  final List<ClickerItem> tabs;

  /// 初始选中 tab（被点词条的下标）
  final int initialTab;

  /// 跳入本页的旧详情路由（词条从详情页点出时传入）。**销毁语义**：本页
  /// 点条目下钻进详情/目录时把该路由从栈中摘除（Navigator.removeRoute，
  /// 不影响本页）——对齐 TVBox 行为「从分页类数据进详情，销毁之前的详情」；
  /// 直接返回则照常回到旧详情（未下钻前详情不销毁）。null = 无此语义
  final Route? fromDetailRoute;
  final String tag;

  static int _seq = 0;

  CategoryArgs({
    required this.site,
    required this.title,
    required this.tabs,
    this.initialTab = 0,
    this.fromDetailRoute,
    String? tag,
  }) : tag = tag ?? '${DateTime.now().microsecondsSinceEpoch}_${_seq++}';
}

class CategoryController extends PagedController<T4Vod> {
  CategoryController(this.args) : tabIndex = args.initialTab.obs;

  final CategoryArgs args;
  final RxInt tabIndex;

  late final T4Client _client = T4Client(args.site);

  /// chips 条 tabs（CategoryChipsBar 吃 T4Category）
  List<T4Category> get chipTabs => [
        for (final t in args.tabs) T4Category(typeId: t.id, name: t.name),
      ];

  @override
  Object keyOf(T4Vod item) => item.vodId;

  @override
  Future<PagedResult<T4Vod>> fetchPage(int page) async {
    final p = await _client.customList(args.tabs[tabIndex.value].id, pg: page);
    return PagedResult(p.list, hasNext: p.hasNext);
  }

  void switchTab(int i) {
    if (i == tabIndex.value || i < 0 || i >= args.tabs.length) return;
    tabIndex.value = i;
    reload();
  }
}

/// 详情页 cr 词条点击统一入口：普通 push（返回可回旧详情；下钻时才由
/// CategoryArgs.fromDetailRoute 驱动销毁旧详情，见其注释）
void openClickerCategory(
  T4Site site,
  List<ClickerItem> items, {
  int initial = 0,
  String? title,
  Route? fromRoute,
}) {
  final tabs = items.where((e) => e.id.isNotEmpty).toList();
  if (tabs.isEmpty) return;
  final i = initial.clamp(0, tabs.length - 1);
  Get.toNamed(
    Routes.category,
    arguments: CategoryArgs(
      site: site,
      title: (title?.isNotEmpty ?? false) ? title! : tabs[i].name,
      tabs: tabs,
      initialTab: i,
      fromDetailRoute: fromRoute,
    ),
  );
}
