// IDM+ 下载文件名构造（IdmDownloader.buildFilename）——规范名
// 「片名_集名.扩展名」的特例分支单测（协议背景：1DM+ ACTION_VIEW +
// extra_filename，2026-10-10 反编译 v18.2 + 真机验证生效）
import 'package:flutter_test/flutter_test.dart';
import 'package:ds_player/services/media/idm_downloader.dart';

void main() {
  group('IdmDownloader.buildFilename', () {
    test('片名+集名下划线分隔+URL 扩展名', () {
      expect(
        IdmDownloader.buildFilename(
          vodName: '凡人修仙传',
          epName: '第01集',
          url: 'https://a.com/v/8a3f9d2e.mp4?sign=x',
        ),
        '凡人修仙传_第01集.mp4',
      );
    });

    test('集名含片名先剥片名防叠加（片名第01集 形态）', () {
      expect(
        IdmDownloader.buildFilename(
          vodName: '凡人修仙传',
          epName: '凡人修仙传第01集',
          url: 'https://a.com/e/1.mp4',
        ),
        '凡人修仙传_第01集.mp4',
      );
    });

    test('剥片名后残留首部连接符一并清理', () {
      expect(
        IdmDownloader.buildFilename(
          vodName: 'X剧',
          epName: 'X剧-第02集',
          url: 'https://a.com/e/1.mp4',
        ),
        'X剧_第02集.mp4',
      );
    });

    test('集名与片名相同（单集源）只留片名', () {
      expect(
        IdmDownloader.buildFilename(
          vodName: '泰坦尼克号',
          epName: '泰坦尼克号',
          url: 'https://a.com/mk/abc.MKV',
        ),
        '泰坦尼克号.mkv',
      );
    });

    test('集名空只留片名', () {
      expect(
        IdmDownloader.buildFilename(
          vodName: '电影',
          url: 'https://a.com/e/1.flv',
        ),
        '电影.flv',
      );
    });

    test('片名内部空格也归一为下划线', () {
      expect(
        IdmDownloader.buildFilename(
          vodName: '蜘蛛侠 崭新之日',
          epName: '第01集',
          url: 'https://a.com/e/1.mp4',
        ),
        '蜘蛛侠_崭新之日_第01集.mp4',
      );
    });

    test('m3u8 后缀归一 mp4（1DM+ 内部合成）', () {
      expect(
        IdmDownloader.buildFilename(
          vodName: '电影',
          url: 'https://a.com/e/1.m3u8',
        ),
        '电影.mp4',
      );
    });

    test('无后缀兜底 mp4 且忽略 query 伪后缀', () {
      expect(
        IdmDownloader.buildFilename(
          vodName: '片',
          epName: '02',
          url: 'https://a.com/play?id=1.ts',
        ),
        '片_02.mp4',
      );
    });

    test('非法字符替换、连续空白收敛为单下划线', () {
      expect(
        IdmDownloader.buildFilename(
          vodName: 'A/B',
          epName: '第:"3"集',
          url: 'https://a.com/x.flv',
        ),
        'A_B_第_3_集.flv',
      );
    });

    test('片名空返回 null（走 IDM 默认名）', () {
      expect(
        IdmDownloader.buildFilename(vodName: ' ', epName: '1', url: 'u.mp4'),
        isNull,
      );
    });
  });
}
