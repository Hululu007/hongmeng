// ignore_for_file: cascade_invocations
import 'package:ds_player/plugin/player_kernel/media_container.dart'
    show effectivePathOf;
import 'package:flutter_test/flutter_test.dart';

/// Exo 容器判定穿透代理 URL（2026-09-20 真机央视频实锤 + 用户指出参数名缺口后加固）。
///
/// 背景：本地网关把播放地址包装为
/// `/api/<key>/proxy?do=js&siteKey=..&url=<encoded 真实地址>&_type=m3u8`，
/// 真实容器在 **query** 里。原实现只看 `Uri.path`（=`/api/<key>/proxy`）
/// → 恒判「无后缀」→ 每次都先按未知容器初始化、Exo sniff 失败（Source
/// error）后才按 HLS 重试成功，每次播放白等约 2 秒。
///
/// 加固（用户指出）：**不枚举参数名**——`_type`/`type`/`ext`/`format` 等
/// 命名五花八门，改为「扫描参数值内容」。判定顺序：真实目标参数 → 类型声明
/// 型参数（名字宽松匹配）→ 全部参数值 → 原 path。
void main() {
  group('effectivePathOf：真实目标参数优先', () {
    test('query 的 url= 还原真实路径', () {
      final u = Uri(
        scheme: 'http',
        host: '127.0.0.1',
        port: 9978,
        path: '/api/local_js_央视频/proxy',
        queryParameters: {
          'do': 'js',
          'siteKey': 'local_js_央视频',
          'url': 'https://dh5wx.cntv.cn/asp/h5e/hls/2000/x/2000.m3u8',
          '_type': 'm3u8',
        },
      ).toString();
      expect(effectivePathOf(u), endsWith('2000.m3u8'));
    });

    test('url= 指向无扩展名地址时，继续找其他线索（不误采信）', () {
      // 真实目标无容器特征 → 落到类型声明参数
      expect(
        effectivePathOf('http://h/p?url=http://a/play&type=m3u8'),
        '.m3u8',
      );
    });

    test('u= / src= / target= 同族参数也认', () {
      expect(
        effectivePathOf('http://h/p?u=https://a/x.mpd'),
        endsWith('.mpd'),
      );
      expect(
        effectivePathOf('http://h/p?src=https://a/y.mp4'),
        endsWith('.mp4'),
      );
    });
  });

  group('effectivePathOf：类型声明参数（不枚举参数名）', () {
    test('type=（无下划线）——用户指出的形态', () {
      expect(effectivePathOf('http://127.0.0.1:9978/api/k/proxy?type=m3u8'),
          '.m3u8');
      expect(effectivePathOf('http://127.0.0.1:9978/api/k/proxy?type=mp4'),
          '.mp4');
    });

    test('_type= / ext= / format= / fmt= / container= / suffix= 全覆盖', () {
      expect(effectivePathOf('http://h/p?_type=m3u8'), '.m3u8');
      expect(effectivePathOf('http://h/p?ext=mp4'), '.mp4');
      expect(effectivePathOf('http://h/p?container=flv'), '.flv');
      expect(effectivePathOf('http://h/p?suffix=ts'), '.ts');
      expect(effectivePathOf('http://h/p?video_format=m3u8'), '.m3u8');
    });

    test('格式名别名：hls→m3u8 / dash→mpd', () {
      expect(effectivePathOf('http://h/p?format=hls'), '.m3u8');
      expect(effectivePathOf('http://h/p?type=dash'), '.mpd');
      expect(effectivePathOf('http://h/p?type=m3u'), '.m3u8');
    });

    test('带前导点的值（ext=.mp4）', () {
      expect(effectivePathOf('http://h/p?ext=.mp4'), '.mp4');
    });

    test('大小写归一', () {
      expect(effectivePathOf('http://h/p?type=M3U8'), '.m3u8');
      expect(effectivePathOf('http://h/p?format=HLS'), '.m3u8');
    });
  });

  group('effectivePathOf：宽松兜底与误判防护', () {
    test('非类型名的参数值含扩展名也认（代理自定义命名兜底）', () {
      // 形态 B 只返回扩展名（调用方用 endsWith 判定，无需完整路径）
      expect(effectivePathOf('http://h/p?media=https://a/b.m3u8&x=1'), '.m3u8');
    });

    test('伪命中防护：x.m3u8bak 不算', () {
      // 值里 `.m3u8` 后面接字母 → 不是扩展名边界
      expect(
        effectivePathOf('http://h/p?type=m3u8bak'),
        '/p',
        reason: 'm3u8bak 不是 m3u8（别名精确匹配 + 边界校验双重防护）',
      );
    });

    test('无关参数不误判（do=js / siteKey=.. 等网关自有参数）', () {
      final r = effectivePathOf(
          'http://h/api/local_js_央视频/proxy?do=js&siteKey=local_js_央视频');
      expect(r, endsWith('/proxy'),
          reason: 'js 不是媒体扩展名，不应命中；无可用线索时返回原 path');
      expect(r, isNot(contains('.')),
          reason: '无扩展名线索时不得凭空造出扩展名');
    });

    test('普通直链原样返回 path', () {
      expect(effectivePathOf('https://a.com/x/y.mp4'), '/x/y.mp4');
      expect(effectivePathOf('https://a.com/live.m3u8'), '/live.m3u8');
    });

    test('坏 URL 不抛（返回空串）', () {
      expect(effectivePathOf(''), '');
      expect(effectivePathOf('not a url'), isA<String>());
    });

    test('畸形 percent-encoding 不抛（queryParameters 会 throw）', () {
      expect(
        effectivePathOf('http://h/x.mp4?url=%%%bad'),
        '/x.mp4',
        reason: '格式异常时回退 path，容器判定崩在播放前是最不该崩的位置',
      );
    });
  });
}
