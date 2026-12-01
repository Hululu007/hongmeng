// EPG 服务（XMLTV 解析/频道匹配/时间格式/缓存/gzip/全局兜底）单测。
// 照抄对象：FongMi/TV EpgParser.java（<FongMi-TV>）——匹配策略/时间双形态/
// 当日有效缓存；全局兜底源 112114/51zmt（EPG-SERVICE 批次）。
import 'package:archive/archive.dart' show GZipDecoder, GZipEncoder;
import 'package:ds_player/services/t4/epg_service.dart';
import 'package:ds_player/services/t4/live_service.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:ds_player/utils/storage_key.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_env.dart';

/// 基础 XMLTV：两频道（CCTV1 带 display-name 别名 / 无 display-name 的 id）
const _xml = '''
<?xml version="1.0" encoding="UTF-8"?>
<tv>
  <channel id="cctv1.tvg">
    <display-name>CCTV1</display-name>
    <display-name>中央1台</display-name>
  </channel>
  <channel id="cctv2.tvg"/>
  <programme channel="cctv1.tvg" start="20261016080000 +0800" stop="20261016090000 +0800">
    <title>早安新闻</title>
  </programme>
  <programme channel="cctv1.tvg" start="20261016090000 +0800" stop="20261016103000 +0800">
    <title>大唐诗人传</title>
  </programme>
  <programme channel="cctv2.tvg" start="20261016093000 +0800" stop="20261016110000 +0800">
    <title>动画城</title>
  </programme>
</tv>
''';

void main() {
  group('EpgGuide.parse（XMLTV 解析）', () {
    test('节目按频道分组 + 时间升序 + 时区偏移换算', () {
      final guide = EpgGuide.parse(_xml);
      expect(guide, isNotNull);
      final cctv1 = guide!.byId['cctv1.tvg'];
      expect(cctv1, hasLength(2));
      expect(cctv1![0].title, '早安新闻');
      expect(cctv1[1].title, '大唐诗人传');
      expect(cctv1[0].start.hour, 8, reason: '+0800 偏移换算到本机时区');
      expect(cctv1[0].end.hour, 9);
      expect(cctv1[0].startHm, '08:00');
      expect(cctv1[0].rangeText, '08:00-09:00');
    });

    test('无偏移时间按本机时区解析', () {
      final guide = EpgGuide.parse('''
<tv>
  <channel id="a"/>
  <programme channel="a" start="20261016200000" stop="20261016213000">
    <title>无偏移</title>
  </programme>
</tv>''');
      expect(guide, isNotNull);
      expect(guide!.byId['a']![0].start.hour, 20);
    });

    test('坏 XML / 无节目返回 null；缺 stop 或 stop<=start 的档跳过', () {
      expect(EpgGuide.parse('not xml at all'), isNull);
      expect(EpgGuide.parse('<tv></tv>'), isNull);
      final guide = EpgGuide.parse('''
<tv>
  <channel id="a"/>
  <programme channel="a" start="20261016200000" stop="20261016190000">
    <title>倒挂档</title>
  </programme>
  <programme channel="a" start="20261016200000">
    <title>缺 stop</title>
  </programme>
  <programme channel="a" start="20261016200000" stop="20261016210000">
    <title>合法档</title>
  </programme>
</tv>''');
      expect(guide!.byId['a'], hasLength(1));
      expect(guide.byId['a']![0].title, '合法档');
    });

    test('title 缺失回落 desc；两者都缺跳过', () {
      final guide = EpgGuide.parse('''
<tv>
  <channel id="a"/>
  <programme channel="a" start="20261016100000" stop="20261016110000">
    <desc>描述兜底</desc>
  </programme>
  <programme channel="a" start="20261016110000" stop="20261016120000"/>
</tv>''');
      expect(guide!.byId['a'], hasLength(1));
      expect(guide.byId['a']![0].title, '描述兜底');
    });
  });

  group('EpgGuide.match（三级匹配策略，FongMi 同口径）', () {
    late EpgGuide guide;
    setUp(() => guide = EpgGuide.parse(_xml)!);

    test('tvg-id 直查命中', () {
      final ch = LiveChannel(name: 'CCTV-1 综合', urls: ['http://x/1'],
          tvgId: 'cctv1.tvg');
      final m = guide.match(ch);
      expect(m, isNotNull);
      expect(m!.programs, hasLength(2));
    });

    test('tvg-name 命中（无 tvg-id 时）', () {
      final ch = LiveChannel(name: '随意名', urls: ['http://x/1'],
          tvgName: 'CCTV1');
      expect(guide.match(ch), isNotNull, reason: 'display-name 别名命中');
    });

    test('频道名回落命中（无 tvg 属性）', () {
      final ch = LiveChannel(name: '中央1台', urls: ['http://x/1']);
      expect(guide.match(ch), isNotNull, reason: 'display-name 别名按频道名命中');
    });

    test('匹配不上返回 null（不误配）', () {
      final ch = LiveChannel(name: '不存在的台', urls: ['http://x/1']);
      expect(guide.match(ch), isNull);
    });

    test('attach：全频道批量附节目表，未命中保持 null', () {
      final groups = [
        LiveGroup(name: '央视', channels: [
          LiveChannel(name: 'CCTV1', urls: ['http://x/1'], tvgId: 'cctv1.tvg'),
          LiveChannel(name: '未知台', urls: ['http://x/2']),
        ]),
      ];
      guide.attach(groups);
      expect(groups[0].channels[0].epg, isNotNull);
      expect(groups[0].channels[1].epg, isNull);
    });

    test('前缀模糊：带后缀频道名命中干净表名（EPG-SERVICE 批次）', () {
      final ch = LiveChannel(name: 'CCTV1综合频道', urls: ['http://x/1']);
      expect(guide.match(ch), isNotNull, reason: '"CCTV1综合频道"→表 "CCTV1"');
    });

    test('前缀模糊最长优先：65 码频道（CCTV10）不吃 CCTV1 的表', () {
      // 构造双表：CCTV1 与 CCTV10
      final g2 = EpgGuide.parse('''
<tv>
  <channel id="a"><display-name>CCTV1</display-name></channel>
  <channel id="b"><display-name>CCTV10</display-name></channel>
  <programme channel="a" start="20261016100000 +0800" stop="20261016110000"><title>中央一台节目</title></programme>
  <programme channel="b" start="20261016100000 +0800" stop="20261016110000"><title>科教频道节目</title></programme>
</tv>''')!;
      final ch10 = LiveChannel(name: 'CCTV10科教', urls: ['http://x/1']);
      final m = g2.match(ch10);
      expect(m, isNotNull);
      expect(m!.programs.first.title, '科教频道节目',
          reason: '最长前缀 CCTV10 优先，不能吃成 CCTV1');
      final ch1 = LiveChannel(name: 'CCTV1综合', urls: ['http://x/2']);
      expect(g2.match(ch1)!.programs.first.title, '中央一台节目');
    });

    test('单字表名不做模糊（防误配）', () {
      final g3 = EpgGuide.parse('''
<tv>
  <channel id="a"><display-name>凤</display-name></channel>
  <programme channel="a" start="20261016100000 +0800" stop="20261016110000"><title>X</title></programme>
</tv>''')!;
      expect(g3.match(LiveChannel(name: '凤凰卫视', urls: ['http://x/1'])),
          isNull);
    });
  });

  group('EpgChannel（当前档/下一档）', () {
    test('current/next 按当前时间取', () {
      final now = DateTime.now();
      final epg = EpgChannel([
        EpgProgram(
            title: '已播完',
            start: now.subtract(const Duration(hours: 2)),
            end: now.subtract(const Duration(hours: 1))),
        EpgProgram(
            title: '正在播',
            start: now.subtract(const Duration(minutes: 30)),
            end: now.add(const Duration(minutes: 30))),
        EpgProgram(
            title: '下一档',
            start: now.add(const Duration(minutes: 30)),
            end: now.add(const Duration(hours: 1))),
      ]);
      expect(epg.current?.title, '正在播');
      expect(epg.next?.title, '下一档');
    });

    test('无当前档：current 为 null，next 取未来首档', () {
      final now = DateTime.now();
      final epg = EpgChannel([
        EpgProgram(
            title: '未来档',
            start: now.add(const Duration(hours: 1)),
            end: now.add(const Duration(hours: 2))),
      ]);
      expect(epg.current, isNull);
      expect(epg.next?.title, '未来档');
    });
  });

  group('LiveService EPG 相关（m3u 属性与地址提取）', () {
    test('parseM3u 捕获 tvg-id/tvg-name（EPG 匹配前提）', () {
      final groups = LiveService.parseM3u('''
#EXTM3U url-tvg="http://epg.example/tv.xml"
#EXTINF:-1 tvg-id="cctv1.tvg" tvg-name="CCTV1" tvg-logo="http://l/1.png" group-title="央视",CCTV1
http://x/1
#EXTINF:-1 group-title="央视",CCTV2
http://x/2''');
      final c1 = groups[0].channels[0];
      expect(c1.tvgId, 'cctv1.tvg');
      expect(c1.tvgName, 'CCTV1');
      expect(c1.logo, 'http://l/1.png');
      final c2 = groups[0].channels[1];
      expect(c2.tvgId, '');
      expect(c2.tvgName, '');
    });

    test('extractEpgUrl：url-tvg 引号/裸值/无头三形态', () {
      expect(
          LiveService.extractEpgUrl(
              '#EXTM3U url-tvg="http://a/b.xml"\n#EXTINF:-1,x\nhttp://y'),
          'http://a/b.xml');
      expect(
          LiveService.extractEpgUrl(
              '#EXTM3U tvg-url=http://a/b.xml\n#EXTINF:-1,x\nhttp://y'),
          'http://a/b.xml');
      expect(LiveService.extractEpgUrl('#EXTINF:-1,x\nhttp://y'), '');
    });
  });

  group('全局 EPG 兜底源（EPG-SERVICE 批次）', () {
    setUpAll(initTestEnv);

    test('预置常量：模板形态与全量表地址稳定（防漂移锚点）', () {
      expect(Pref.kEpg112114,
          'https://epg.112114.xyz/?ch={name}&date={date}');
      expect(Pref.kEpg51zmtDiyp,
          'https://epg.51zmt.top:8001/api/diyp/?ch={name}&date={date}');
      expect(Pref.kEpg51zmtFull, 'https://epg.51zmt.top:8001/e.xml.gz');
      expect(Pref.kEpgLocalService,
          'http://127.0.0.1:5678/index.php?ch={name}&date={date}');
    });

    test('epgGlobalUrl：键缺省 = 内置 51zmt 逐频道（实测直连稳定为默认）',
        () async {
      await GStorage.setting.delete(SettingBoxKey.epgGlobalUrl);
      expect(Pref.epgGlobalUrl, Pref.kEpg51zmtDiyp);
    });

    test('候选链（纯函数）：跟随 = 源 > url-tvg > 全局；不跟随 = 仅全局', () {
      expect(
          EpgService.guideCandidates(
              sourceEpg: 'http://s/e.xml',
              m3uEpgUrl: 'http://m/e.xml',
              globalUrl: 'http://g/e.xml',
              followSource: true),
          ['http://s/e.xml', 'http://m/e.xml', 'http://g/e.xml']);
      // 模板形态不进整表链（逐频道专用）
      expect(
          EpgService.guideCandidates(
              sourceEpg: 'http://s/?ch={name}',
              m3uEpgUrl: '',
              globalUrl: 'http://g/e.xml',
              followSource: true),
          ['http://g/e.xml']);
      // 不跟随：忽略源与 url-tvg
      expect(
          EpgService.guideCandidates(
              sourceEpg: 'http://s/e.xml',
              m3uEpgUrl: 'http://m/e.xml',
              globalUrl: 'http://g/e.xml',
              followSource: false),
          ['http://g/e.xml']);
      // 全局置空 = 关闭兜底（关 + 源在 = 源单独可用；不跟随 + 空 = 空链）
      expect(
          EpgService.guideCandidates(
              sourceEpg: '',
              m3uEpgUrl: '',
              globalUrl: '',
              followSource: true),
          isEmpty);
      // 逐频道模板链
      expect(
          EpgService.templateCandidates(
              sourceEpg: 'http://s/?ch={name}&date={date}',
              globalUrl: 'http://g/?ch={name}&date={date}',
              followSource: true),
          ['http://s/?ch={name}&date={date}', 'http://g/?ch={name}&date={date}']);
      expect(
          EpgService.templateCandidates(
              sourceEpg: 'http://s/?ch={name}',
              globalUrl: 'http://g/?ch={name}',
              followSource: false),
          ['http://g/?ch={name}']);
      // 源配的是整表地址（非模板）→ 模板链不含它
      expect(
          EpgService.templateCandidates(
              sourceEpg: 'http://s/e.xml',
              globalUrl: 'http://g/?ch={name}',
              followSource: true),
          ['http://g/?ch={name}']);
    });

    test('熔断状态机：连续失败 2 次进冷却；成功复位；冷却期满放行', () {
      EpgService.resetBreakerForTest();
      const k = 'http://dead.example/e.xml';
      expect(EpgService.isCoolingUrl(k), isFalse);
      EpgService.recordFailureForTest(k);
      expect(EpgService.isCoolingUrl(k), isFalse, reason: '首次失败不熔断');
      EpgService.recordFailureForTest(k);
      expect(EpgService.isCoolingUrl(k), isTrue, reason: '连续 2 次失败熔断');
      EpgService.recordSuccessForTest(k);
      expect(EpgService.isCoolingUrl(k), isFalse, reason: '成功复位');
      // 冷却期满：直接注入过期冷却记录模拟
      EpgService.recordFailureForTest(k);
      EpgService.recordFailureForTest(k);
      EpgService.forceExpireCooldownForTest(k);
      expect(EpgService.isCoolingUrl(k), isFalse, reason: '期满自动放行并清记录');
      EpgService.resetBreakerForTest();
    });

    test('epgFollowInterface：缺省 true（跟随）；可关', () async {
      await GStorage.setting.delete(SettingBoxKey.epgFollowInterface);
      expect(Pref.epgFollowInterface, isTrue);
      Pref.epgFollowInterface = false;
      expect(Pref.epgFollowInterface, isFalse);
      GStorage.setting.delete(SettingBoxKey.epgFollowInterface);
      expect(Pref.epgFollowInterface, isTrue, reason: '删键回落默认跟随');
    });

    test('epgGlobalUrl：显式置空 = 关闭兜底；写入后读回；删键回落默认',
        () async {
      Pref.epgGlobalUrl = '';
      expect(Pref.epgGlobalUrl, '');
      Pref.epgGlobalUrl = Pref.kEpg51zmtFull;
      expect(Pref.epgGlobalUrl, Pref.kEpg51zmtFull);
      await GStorage.setting.delete(SettingBoxKey.epgGlobalUrl);
      expect(Pref.epgGlobalUrl, Pref.kEpg51zmtDiyp, reason: '删键回落默认');
    });
  });

  group('EpgService.epgNameVariants（EPG 接口名归一化，2026-10-17 实测形态）', () {
    // 51zmt 接口只认紧凑标准名：下列原名直传一律「未提供」占位（7 形态
    // 实测——CCTV-1 综合/CCTV1综合/CCTV1高清/湖南卫视高清 全 miss；
    // CCTV1/cctv1/CCTV5+/湖南卫视 命中）
    test('连字符+中文后缀 → 紧凑标准名（CCTV-1 综合 → CCTV1）', () {
      expect(EpgService.epgNameVariants('CCTV-1 综合'), ['CCTV1']);
      expect(EpgService.epgNameVariants('CCTV-2 财经'), ['CCTV2']);
      expect(EpgService.epgNameVariants('CCTV-1'), ['CCTV1']);
    });

    test('+ 号台标保留（CCTV-5+ 体育赛事 → CCTV5+）', () {
      expect(EpgService.epgNameVariants('CCTV-5+ 体育赛事'), ['CCTV5+']);
    });

    test('中文紧邻后缀剥离（CCTV13新闻 → CCTV13）', () {
      expect(EpgService.epgNameVariants('CCTV13新闻'), ['CCTV13']);
    });

    test('画质后缀剥离（湖南卫视高清 → 湖南卫视）', () {
      expect(EpgService.epgNameVariants('湖南卫视高清'), ['湖南卫视']);
      expect(EpgService.epgNameVariants('湖南卫视 高清'), ['湖南卫视']);
      expect(EpgService.epgNameVariants('北京卫视HD'), ['北京卫视']);
    });

    test('双路径产出同值时去重（CCTV1高清 → 单条 CCTV1）', () {
      expect(EpgService.epgNameVariants('CCTV1高清'), ['CCTV1']);
    });

    test('标准名无变体（原名直传即命中，零额外请求）', () {
      expect(EpgService.epgNameVariants('CCTV1'), isEmpty);
      expect(EpgService.epgNameVariants('CCTV5+'), isEmpty);
      expect(EpgService.epgNameVariants('湖南卫视'), isEmpty);
    });

    test('小写保留原样；纯中文/空名无变体', () {
      expect(EpgService.epgNameVariants('cctv-1 综合'), ['cctv1']);
      expect(EpgService.epgNameVariants('央视一套'), isEmpty);
      expect(EpgService.epgNameVariants('  '), isEmpty);
    });
  });

  group('gzip 解压（gz magic → 解压 → 解析全链）', () {
    test('gzip XMLTV 解压后可正常解析', () {
      final raw = const GZipEncoder().encode([..._xml.codeUnits]);
      // _decodeBody 的 gz 判定：前两字节 0x1F 0x8B
      expect(raw[0], 0x1F);
      expect(raw[1], 0x8B);
      final decoded =
          String.fromCharCodes(const GZipDecoder().decodeBytes(raw));
      final guide = EpgGuide.parse(decoded);
      expect(guide, isNotNull, reason: 'gzip 解压后的 XMLTV 可正常解析');
      expect(guide!.byId['cctv1.tvg'], hasLength(2));
    });
  });
}
