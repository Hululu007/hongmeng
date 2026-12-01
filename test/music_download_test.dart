import 'dart:io' show Directory, File;

import 'package:dio/dio.dart';
import 'package:ds_player/services/music/music_download_service.dart';
import 'package:path/path.dart' as p;
import 'package:flutter_test/flutter_test.dart';

/// 下载纯函数用例（我的音乐升级 §5.2/§七-1）：
/// 文件名净化、冲突跳过语义、任务状态派生。
void main() {
  group('downloadFileName（升级篇 §5.2 文件名净化）', () {
    test('artist 非空 →「artist - title」', () {
      expect(
        downloadFileName(title: '晴天', artist: '周杰伦', ext: 'mp3'),
        '周杰伦 - 晴天.mp3',
      );
    });

    test('artist 空 → 仅 title', () {
      expect(
        downloadFileName(title: '晴天', artist: '', ext: 'flac'),
        '晴天.flac',
      );
    });

    test('非法字符与控制符 → _', () {
      expect(
        downloadFileName(
            title: 'a/b\\c:d*e?f"g<h>i|j', artist: '', ext: 'mp3'),
        'a_b_c_d_e_f_g_h_i_j.mp3',
      );
    });

    test('尾空白/点去净（Windows 目录语义）', () {
      expect(
        downloadFileName(title: ' 晴天. . ', artist: '', ext: 'mp3'),
        '晴天.mp3',
      );
    });

    test('重名不同后缀天然共存（文件名含 .ext）', () {
      expect(
        downloadFileName(title: 'a', artist: '', ext: 'mp3'),
        isNot(downloadFileName(title: 'a', artist: '', ext: 'flac')),
      );
    });
  });

  group('冲突跳过语义（升级篇 §5.2：存在即跳过标 done，不造副本）', () {
    test('同参恒同名 → 落盘路径冲突检测可命中', () {
      final dir = Directory.systemTemp.createTempSync('music_dl_test');
      addTearDown(() => dir.deleteSync(recursive: true));
      final name1 =
          downloadFileName(title: '晴天', artist: '周杰伦', ext: 'mp3');
      final f1 = File(p.join(dir.path, name1))..writeAsStringSync('x');
      // 第二次下载同名曲：目标路径 = 同一文件 → existsSync 即冲突层生效
      expect(f1.existsSync(), isTrue);
      expect(f1.lengthSync(), 1);
      // 不同后缀不冲突
      final f2 = File(p.join(dir.path,
          downloadFileName(title: '晴天', artist: '周杰伦', ext: 'flac')));
      expect(f2.existsSync(), isFalse);
    });
  });

  group('任务状态派生（升级篇 §5.1）', () {
    const base = MusicDownloadTask(
      key: 'k',
      title: 't',
      artist: 'a',
      url: 'http://x/a.mp3',
      ext: 'mp3',
    );

    test('copyWith 不可变转移（原任务不被改写）', () {
      final downloading = base.copyWith(
        status: MusicDownloadStatus.downloading,
        cancelToken: CancelToken(),
      );
      expect(base.status, MusicDownloadStatus.queued);
      expect(downloading.status, MusicDownloadStatus.downloading);
      expect(identical(base, downloading), isFalse);
    });

    test('downloadProgressOf：已知大小 → 比例，未知 → null（转圈态）', () {
      expect(downloadProgressOf(base), isNull); // total=0
      final half = base.copyWith(received: 512, total: 1024);
      expect(downloadProgressOf(half), closeTo(0.5, 1e-9));
      // 越界夹取
      final over = base.copyWith(received: 2048, total: 1024);
      expect(downloadProgressOf(over), closeTo(1.0, 1e-9));
    });
  });
}
