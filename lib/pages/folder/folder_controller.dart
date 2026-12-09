import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/common/widgets/paged.dart';
import 'package:ds_player/pages/shared/vod_entry.dart';
import 'package:ds_player/services/t4/t4_client.dart';

/// 目录浏览页控制器（docs/t4/FOLDER-DESIGN.md §3.3）：
/// folder 条目的 vod_id 直接当分类 id 发标准 ac=category 请求，
/// 「下一层」完全由源端 category 实现负责。
///
/// 生命周期归路由：binding 的 `Get.put(…, tag: args.tag)` 逐层独立实例
/// （同名路由嵌套 push 复用实例是 GetX 最大陷阱，tag 勿省），pop 时随
/// 路由自动 onClose
class FolderController extends PagedController<T4Vod> {
  FolderController(this.args);

  final FolderArgs args;

  @override
  String? precheck() =>
      args.folder.drillId.isEmpty ? '目录参数缺失，无法打开' : null;

  // 分页去重键（同 DrPlayer「新页 vod_id 与已加载完全相同即判底」保险）
  @override
  Object keyOf(T4Vod item) => item.vodId;

  // 全部协议语义就这一行：no_data 哨兵、extend=<site.ext> 叠加、
  // 源 api 自带 query（pwd）合并全由 t4_client 既有约定承担
  @override
  Future<PagedResult<T4Vod>> fetchPage(int page) async {
    final p = await T4Client(args.site)
        .category(tid: args.folder.drillId, pg: page);
    return PagedResult(p.list, hasNext: p.hasNext);
  }
}
