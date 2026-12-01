// ignore_for_file: cascade_invocations
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/common/widgets/paged.dart';
import 'package:ds_player/pages/shared/vod_entry.dart';
import 'package:ds_player/pages/folder/folder_controller.dart';
import 'package:flutter_test/flutter_test.dart';

T4Vod _vod(String id, {String tag = ''}) =>
    T4Vod(vodId: id, vodName: 'n-$id', vodTag: tag);

/// 可脚本化的目录控制器：预置每页内容（模式同 paged_controller_test）。
/// 关首屏补齐：分页语义用例要逐步驱动 loadMore 验证，不让 autoFill 抢跑
class _ScriptedFolderController extends FolderController {
  _ScriptedFolderController(super.args, this.pages);

  /// pages[n] = 第 n+1 页的 vodId 列表
  final List<List<String>> pages;

  @override
  bool get autoFillOnFirstScreen => false;

  @override
  Future<PagedResult<T4Vod>> fetchPage(int page) async {
    final ids = pages.take(page).last;
    return PagedResult(
      ids.map(_vod).toList(),
      hasNext: page < pages.length,
    );
  }
}

void main() {
  group('T4Vod.isFolder 判定（docs/t4/FOLDER-DESIGN.md §3.1）', () {
    test('标准 folder / 附加词形态宽松命中', () {
      expect(_vod('a', tag: 'folder').isFolder, isTrue);
      expect(_vod('a', tag: 'folder xxx').isFolder, isTrue);
    });

    test('action / 空 / 其他值不误判', () {
      expect(_vod('a', tag: 'action').isFolder, isFalse);
      expect(_vod('a').isFolder, isFalse);
      expect(_vod('a', tag: '').isFolder, isFalse);
      expect(_vod('a', tag: 'fold').isFolder, isFalse);
    });

    test('isAction 优先级在前（单值两形态互斥，contains 不受影响）', () {
      expect(_vod('a', tag: 'action').isAction, isTrue);
      expect(_vod('a', tag: 'folder').isAction, isFalse);
    });
  });

  group('FolderController 分页（stub fetchPage）', () {
    late FolderArgs args;

    setUp(() {
      args = FolderArgs(
        site: T4Site(key: 'k', name: 's', api: 'http://x'),
        folder: _vod('root', tag: 'folder'),
        depth: 1,
      );
    });

    test('folder.vodId 直接当 tid 的请求语义由 fetchPage 承接', () async {
      // 这里验证控制器构造与 args 关联（真实请求语义在集成测试覆盖）
      final c = _ScriptedFolderController(args, [
        ['a', 'b'],
      ]);
      c.onInit();
      await Future<void>.delayed(Duration.zero);
      expect(c.args.folder.vodId, 'root');
      expect(c.list.map((e) => e.vodId), ['a', 'b']);
      expect(c.hasNext, isFalse);
      c.onClose();
    });

    test('no_data（空页）终止 + vodId 去重判底', () async {
      final c = _ScriptedFolderController(args, [
        ['a', 'b'],
        ['b', 'c'], // 新页部分重复：只追加 c
        ['a', 'b'], // 完全重复 → 判底
      ]);
      c.onInit();
      await Future<void>.delayed(Duration.zero);
      expect(c.hasNext, isTrue);
      await c.loadMore();
      expect(c.list.map((e) => e.vodId), ['a', 'b', 'c']);
      expect(c.hasNext, isTrue);
      await c.loadMore();
      expect(c.list.map((e) => e.vodId), ['a', 'b', 'c']);
      expect(c.hasNext, isFalse);
      c.onClose();
    });

    test('vodId 空串目录 precheck 拦截，不发请求', () async {
      final bad = FolderArgs(
        site: T4Site(key: 'k', name: 's', api: 'http://x'),
        folder: T4Vod(vodId: '', vodName: '空', vodTag: 'folder'),
        depth: 1,
      );
      final c = _ScriptedFolderController(bad, [
        ['a'],
      ]);
      c.onInit();
      await Future<void>.delayed(Duration.zero);
      expect(c.error.value, contains('目录参数缺失'));
      expect(c.list, isEmpty);
      c.onClose();
    });

    test('FolderArgs depth/tag 默认生成', () {
      final a = FolderArgs(
        site: T4Site(key: 'k', name: 's', api: 'http://x'),
        folder: _vod('r', tag: 'folder'),
        depth: 3,
      );
      expect(a.depth, 3);
      expect(a.tag, isNotEmpty);
      // path 缺省空（UI 回落 folder 名），显式传入时原样携带
      expect(a.path, isEmpty);
      final c = FolderArgs(
        site: a.site,
        folder: a.folder,
        depth: 4,
        path: ['root', 'a', 'b'],
      );
      expect(c.path, ['root', 'a', 'b']);
      // tag 未传时逐实例独立（微秒时间戳）
      final b = FolderArgs(
        site: a.site,
        folder: a.folder,
        depth: 3,
      );
      expect(b.tag, isNot(a.tag));
    });

    test('folderMaxDepth 软上限为 30', () {
      expect(folderMaxDepth, 30);
    });
  });
}
