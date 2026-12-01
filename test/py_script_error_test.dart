import 'package:ds_player/services/py_plugin/py_result_cache.dart';
import 'package:ds_player/services/py_plugin/py_spider_client.dart';
import 'package:flutter_test/flutter_test.dart';

/// py 源脚本内容类失败的自愈链纯逻辑检查（红果漫剧(hipy) 双 docstring 坏
/// 缓存实锤的回归防护）：错误特征判定 + 空结果不落缓存的配套语义。
void main() {
  group('isScriptContentError（脚本内容类失败特征）', () {
    test('引擎真实报错样本命中', () {
      // 红果漫剧(hipy) 实锤原文
      expect(
          PySpiderClient.isScriptContentError(
              'from __future__ imports must occur at the beginning of the file '
              '(7ec36f87.py, line 22)'),
          isTrue);
      expect(PySpiderClient.isScriptContentError('Create Spider failed: '
          'from __future__ imports must occur at the beginning of the file'),
          isTrue);
      expect(PySpiderClient.isScriptContentError('invalid syntax'),
          isTrue);
      expect(
          PySpiderClient.isScriptContentError(
              "${'E'}:\\x missing class 'Spider'"),
          isTrue);
    });

    test('瞬时/环境类错误不命中（重试有意义，不应触发重下载）', () {
      expect(PySpiderClient.isScriptContentError('引擎调用超时'), isFalse);
      expect(PySpiderClient.isScriptContentError('unknown key (source not loaded)'),
          isFalse);
      expect(PySpiderClient.isScriptContentError('下载源脚本失败：HTTP 404'),
          isFalse);
      expect(PySpiderClient.isScriptContentError('Connection refused'), isFalse);
    });
  });

  group('PyResultCache 空结果防护配套语义', () {
    test('put/get 基础语义不变（调用方过滤空后正常值仍可缓存命中）', () {
      final ck = PyResultCache.keyOf('src', 'home', ['1']);
      PyResultCache.put('src', ck, 'value');
      expect(PyResultCache.get(ck, isHome: true), 'value');
    });

    test('invalidate 按源清空（切源失效路径不受影响）', () {
      PyResultCache.put('s1', PyResultCache.keyOf('s1', 'home', ['1']), 'v1');
      PyResultCache.put('s2', PyResultCache.keyOf('s2', 'home', ['1']), 'v2');
      PyResultCache.invalidate('s1');
      expect(PyResultCache.get(PyResultCache.keyOf('s1', 'home', ['1']),
          isHome: true), isNull);
      expect(PyResultCache.get(PyResultCache.keyOf('s2', 'home', ['1']),
          isHome: true), 'v2');
    });
  });
}
