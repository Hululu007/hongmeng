import 'dart:io';

import 'package:ds_player/services/media/image_cache.dart';
import 'package:flutter_test/flutter_test.dart';

/// VOD-PERF-OPT-DESIGN.md P0-3/P1-4 的纯逻辑检查：
/// 毒化分类门槛 + 磁盘治理（TTL/容量 LRU/.part 残留）+ data: URI 内嵌图解码
void main() {
  test('isPermanentImageFailure：403/404 毒化，其余一律视为暂时性', () {
    expect(isPermanentImageFailure(403), isTrue);
    expect(isPermanentImageFailure(404), isTrue);
    // 429/5xx 是限流/临时故障：不毒化，滚回视口重试
    expect(isPermanentImageFailure(429), isFalse);
    expect(isPermanentImageFailure(503), isFalse);
    expect(isPermanentImageFailure(500), isFalse);
    // -1 网络异常（原生透传）、null 未知：不毒化
    expect(isPermanentImageFailure(-1), isFalse);
    expect(isPermanentImageFailure(null), isFalse);
  });

  test('pruneDirectory：.part 残留清理 / TTL 过期直删 / 超限按最久未访问淘汰',
      () async {
    final dir = await Directory.systemTemp.createTemp('t4img_test');
    addTearDown(() => dir.deleteSync(recursive: true));

    File make(String name, {int kb = 1, DateTime? mtime}) {
      final file = File('${dir.path}/$name')
        ..writeAsBytesSync(List.filled(kb * 1024, 0x61));
      if (mtime != null) file.setLastModifiedSync(mtime);
      return file;
    }

    final now = DateTime.now();
    final old = make('old.jpg', mtime: now.subtract(const Duration(days: 40)));
    final mid =
        make('mid.jpg', kb: 4, mtime: now.subtract(const Duration(days: 2)));
    final fresh = make('fresh.jpg', kb: 4, mtime: now);
    make('broken.part', kb: 9); // 下载中断的原子写残留

    // 30 天 TTL：old 直删；.part 清理；余 8KB 未超限不动
    await T4ImageCache.pruneDirectory(dir, maxBytes: 16 * 1024);
    expect(old.existsSync(), isFalse, reason: 'TTL 过期应直删');
    expect(File('${dir.path}/broken.part').existsSync(), isFalse,
        reason: '.part 残留应清理');
    expect(mid.existsSync(), isTrue);
    expect(fresh.existsSync(), isTrue);

    // 超限：max 5KB、现存 8KB → 删到 90%（4.5KB），最久未访问的 mid 先删
    await T4ImageCache.pruneDirectory(dir, maxBytes: 5 * 1024);
    expect(mid.existsSync(), isFalse, reason: '超限应按最久未访问先删');
    expect(fresh.existsSync(), isTrue, reason: '最新访问的保留');
  });

  test('decodeDataUri：base64 内嵌图解码 / 容忍空白换行 / 坏形态返回 null',
      () {
    // 1×1 PNG 的标准 base64（源侧密文图内嵌封面的真实形态）
    const png =
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8'
        'z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';
    final bytes = decodeDataUri('data:image/png;base64,$png')!;
    expect(bytes, hasLength(greaterThan(0)));
    // PNG 签名头，字节内容正确
    expect(bytes.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);

    // payload 夹空白/换行（源侧 JSON 转义/折行常见）照常解码
    final wrapped =
        decodeDataUri('data:image/jpeg;base64,${png.substring(0, 40)}\n  '
            '${png.substring(40)}')!;
    expect(wrapped, bytes);

    // 非 data: 的普通链接原样放行走网络通道
    expect(decodeDataUri('https://example.com/a.jpg'), isNull);

    // 非 base64 形态（svg 明文/无 meta 无逗号）：不支持，返回 null
    expect(decodeDataUri('data:image/svg+xml,%3Csvg/%3E'), isNull);
    expect(decodeDataUri('data:image/png'), isNull);

    // 坏 base64 / 空 payload：解码失败返回 null（调用方毒化）
    expect(decodeDataUri('data:image/png;base64,@@not-base64@@'), isNull);
    expect(decodeDataUri('data:image/png;base64,'), isNull);
  });
}
