import 'dart:async' show TimeoutException;

import 'package:ds_player/services/player/playback_error.dart';
import 'package:flutter_test/flutter_test.dart';

/// 报错分层契约（2026-12-02 火蚁口径对齐批2）：
/// - 五类分类：结构化 HTTP 状态优先于文本；文本按权限→网络→解码→站源序匹配
/// - 每类有中文标题/建议；站源/解码/权限三类建议换线路
/// - 站点收口：中文定版文案透传（剥异常前缀）、英文原文不出屏、
///   带地址的文本不透传、超时单独口径、分不出类回 fallback
void main() {
  group('classifyPlaybackError 分类', () {
    test('结构化状态优先于文本', () {
      // 文本像网络问题，但状态码 403 是权限事实
      expect(
        classifyPlaybackError('connection timeout', httpStatus: 403),
        PlaybackErrorKind.permission,
      );
      expect(
        classifyPlaybackError('whatever', httpStatus: 404),
        PlaybackErrorKind.source,
      );
      expect(
        classifyPlaybackError('whatever', httpStatus: 503),
        PlaybackErrorKind.network,
      );
      // 2xx/3xx 不定性，回落文本
      expect(
        classifyPlaybackError('codec failed', httpStatus: 200),
        PlaybackErrorKind.decode,
      );
    });

    test('文本分类五类', () {
      expect(classifyPlaybackError('请先登录'), PlaybackErrorKind.permission);
      expect(classifyPlaybackError('会员专享'), PlaybackErrorKind.permission);
      expect(
        classifyPlaybackError('SocketException: connection refused'),
        PlaybackErrorKind.network,
      );
      expect(classifyPlaybackError('请求超时'), PlaybackErrorKind.network);
      expect(
        classifyPlaybackError('no decoder for codec'),
        PlaybackErrorKind.decode,
      );
      expect(classifyPlaybackError('站源未返回播放地址'), PlaybackErrorKind.source);
      expect(classifyPlaybackError('something odd'), PlaybackErrorKind.other);
    });

    test('文案与换线建议', () {
      for (final kind in PlaybackErrorKind.values) {
        expect(kind.label, isNotEmpty);
        expect(kind.suggestion, isNotEmpty);
      }
      expect(PlaybackErrorKind.source.suggestRoute, isTrue);
      expect(PlaybackErrorKind.decode.suggestRoute, isTrue);
      expect(PlaybackErrorKind.permission.suggestRoute, isTrue);
      expect(PlaybackErrorKind.network.suggestRoute, isFalse);
      expect(PlaybackErrorKind.other.suggestRoute, isFalse);
    });
  });

  group('siteUserFacingError 收口', () {
    test('中文定版文案透传并剥异常前缀', () {
      expect(
        siteUserFacingError(FormatException('站点未返回播放地址：playerContent 未给出 url')),
        '站点未返回播放地址：playerContent 未给出 url',
      );
      expect(siteUserFacingError(Exception('该源响应过慢')), '该源响应过慢');
    });

    test('英文原文不出屏：按分类出中文', () {
      final out = siteUserFacingError(
        StateError('Bad state: failed host lookup'),
      );
      expect(out, contains('网络问题'));
      expect(out, isNot(contains('Bad state')));
    });

    test('带地址的文本不透传', () {
      final out = siteUserFacingError(
        Exception('播放 https://example.com/a.m3u8?sign=xyz 失败'),
      );
      expect(out, isNot(contains('sign=xyz')));
      expect(out, isNot(contains('example.com')));
    });

    test('超时单独口径、分不出类回 fallback', () {
      expect(siteUserFacingError(TimeoutException('x')), '加载超时，请检查网络后重试');
      expect(
        siteUserFacingError(StateError('zzz'), fallback: '加载失败，请稍后重试'),
        '加载失败，请稍后重试',
      );
    });
  });
}
