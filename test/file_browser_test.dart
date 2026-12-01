import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/pages/shared/file_browser_content.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:ds_player/utils/file_icon.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_env.dart';

T4Vod _vod(String name, {String tag = ''}) =>
    T4Vod.fromJson({'vod_id': name, 'vod_name': name, 'vod_tag': tag});

void main() {
  // 令牌色（AppColors.danger/warning/success）经 isDark 读 Pref → Hive，
  // 裸单测需临时存储（同 category_filter_test 范式）
  setUpAll(initTestEnv);
  setUp(resetAllBoxes);

  group('fileIconColor / fileTypeName（docs/ui/FOLDER-UI-REDESIGN.md §4.5）', () {
    test('视频/音频/代码走功能恒定色，apk 走 danger 令牌', () {
      expect(fileIconColor('周杰伦-晴天.mp4'), kFileTypeVideo);
      expect(fileIconColor('晴天.flac'), kFileTypeAudio);
      expect(fileIconColor('main.py'), kFileTypeCode);
      // apk/xapk 在可执行组（本次新增）→ AppColors.danger
      expect(fileIconColor('kuwo_9.9.9.apk'), AppColors.danger);
      expect(fileIconColor('backup.7z'), AppColors.warning);
      expect(fileIconColor('IMG_1.jpg'), AppColors.success);
      // 无扩展名/未知 → 兜底文档色
      expect(fileIconColor('README'), kFileTypeDoc);
      expect(fileIconColor('x.unknownext'), kFileTypeDoc);
    });

    test('fileTypeName 组名与 apk/字幕新增组', () {
      expect(fileTypeName('a.mkv'), '视频');
      expect(fileTypeName('b.apk'), '应用');
      expect(fileTypeName('c.lrc'), '字幕');
      expect(fileTypeName('d.pdf'), '文档');
      expect(fileTypeName('无扩展名'), '文件');
    });
  });

  group('sortForBrowser（决议修订 #1：文件夹恒在前，source 恒源序）', () {
    test('source 不动顺序', () {
      final items = [_vod('b.mp4'), _vod('文件夹A', tag: 'folder'), _vod('a.mp4')];
      final out = sortForBrowser(items, FileSort.source);
      expect(out.map((e) => e.vodName).toList(),
          ['b.mp4', '文件夹A', 'a.mp4']);
    });

    test('名称升降序均文件夹优先', () {
      final items = [
        _vod('b.mp4'),
        _vod('子目录', tag: 'folder'),
        _vod('a.mp4'),
        _vod('AAA', tag: 'folder'),
      ];
      expect(
        sortForBrowser(items, FileSort.nameAsc).map((e) => e.vodName),
        ['AAA', '子目录', 'a.mp4', 'b.mp4'],
      );
      expect(
        sortForBrowser(items, FileSort.nameDesc).map((e) => e.vodName),
        ['子目录', 'AAA', 'b.mp4', 'a.mp4'],
      );
    });

    test('type 排序同型聚拢且不改入参', () {
      final items = [_vod('a.mp4'), _vod('b.flac'), _vod('c.mp4')];
      final out = sortForBrowser(items, FileSort.type);
      expect(out[0].vodName, anyOf('a.mp4', 'c.mp4'));
      expect(out.map((e) => e.vodName).contains('b.flac'), isTrue);
      expect(items[0].vodName, 'a.mp4');
    });
  });

  group('FileBrowserSites 站点级记忆（首页/点播同口径判定）', () {
    test('纯文件列表不 mark，出现过 folder 即全源浏览器化', () {
      const k = 'site-home-browser-test';
      expect(FileBrowserSites.contains(k), isFalse);
      // 纯文件目录（电影根只有 mp4）不标记——per-list 判定的会话级兜底
      FileBrowserSites.markIfAny(k, [_vod('a.mp4'), _vod('b.flac')]);
      expect(FileBrowserSites.contains(k), isFalse);
      FileBrowserSites.markIfAny(k, [_vod('子目录', tag: 'folder')]);
      expect(FileBrowserSites.contains(k), isTrue);
    });

    test('mark 落盘持久化（重启后 contains 直接命中，文件源推荐态识别不依赖先逛分类）', () {
      const k = 'site-home-browser-persist';
      FileBrowserSites.markIfAny(k, [_vod('Movies', tag: 'folder')]);
      final raw = GStorage.setting.get('fileBrowserSites');
      expect(raw is List && raw.contains(k), isTrue);
    });
  });

  group('FileViewMode 三态视图（二次设计：海报墙=点播布局形态）', () {
    test('setView 持久化往返，poster 新值落盘可恢复', () {
      final s = FileBrowseState();
      expect(s.view.value, FileViewMode.list); // 默认列表
      s.setView(FileViewMode.poster);
      expect(Pref.folderViewMode, 'poster');
      expect(FileBrowseState().view.value, FileViewMode.poster);
      s.setView(FileViewMode.grid);
      expect(Pref.folderViewMode, 'grid');
      s.setView(FileViewMode.list);
      expect(Pref.folderViewMode, 'list');
    });

    test('nextView 三态循环：列表→九宫格→海报墙→列表', () {
      final s = FileBrowseState()..setView(FileViewMode.list);
      expect(s.nextView(), FileViewMode.grid);
      s.setView(FileViewMode.grid);
      expect(s.nextView(), FileViewMode.poster);
      s.setView(FileViewMode.poster);
      expect(s.nextView(), FileViewMode.list);
    });
  });
}
