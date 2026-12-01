import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/plugin/player_kernel/ijk_kernel.dart';

/// IJK seek 读数守卫（真机实锤：拖进度条先跳回旧位/0 再回目标——
/// seek 完成前的 position tick 读数不可信，只接受接近目标的读数）
void main() {
  group('seekTickAcceptable', () {
    test('接近目标(±2s)接受——seek 完成的读数', () {
      expect(seekTickAcceptable(60000, 60500, 500), isTrue);
      expect(seekTickAcceptable(58500, 60000, 500), isTrue); // 差 1.5s 边界内
    });

    test('远离目标且未超时丢弃——seek 前读数（旧位/0）', () {
      expect(seekTickAcceptable(0, 60000, 500), isFalse); // 归零读数
      expect(seekTickAcceptable(5000, 60000, 1500), isFalse); // 旧位读数
      expect(seekTickAcceptable(57000, 60000, 100), isFalse); // 差 3s
    });

    test('超 5s 兜底解封——防 seek 失败（流不支持 seek 回原位）冻结进度', () {
      expect(seekTickAcceptable(5000, 60000, 5001), isTrue);
      expect(seekTickAcceptable(0, 60000, 60000), isTrue);
    });

    test('重播回零目标：尾部旧位丢弃、零点接受', () {
      expect(seekTickAcceptable(599000, 0, 500), isFalse);
      expect(seekTickAcceptable(500, 0, 500), isTrue);
    });
  });
}
