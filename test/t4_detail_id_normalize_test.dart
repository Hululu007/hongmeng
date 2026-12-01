import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/t4/t4_client.dart';
import 'package:flutter_test/flutter_test.dart';

/// detail 回显 vod_id 归一行为锁（传参源收藏/历史重进「获取详情失败」根修，
/// 2026-10-11 采王2026 实锤：入口 https://caiji.dbzy5.com$150675 → 回显 150675
/// → 持久化残缺 id → 重进必败）。
void main() {
  test('回显 id 与入口不同 → 归一为入口 id', () {
    const entryId = 'https://caiji.dbzy5.com\$150675';
    final echoed = T4Vod(vodId: '150675', vodName: '密爱');
    expect(T4Client.normalizeDetailId(entryId, echoed)!.vodId, entryId);
  });

  test('回显 id == 入口 id → 原样直通（非传参源零影响）', () {
    final vod = T4Vod(vodId: '42', vodName: 'x');
    expect(identical(T4Client.normalizeDetailId('42', vod), vod), isTrue);
  });

  test('null（detail 失败）→ null 直通', () {
    expect(T4Client.normalizeDetailId('42', null), isNull);
  });
}
