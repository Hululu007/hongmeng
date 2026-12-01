import 'package:ds_player/utils/clicker_text.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('cr 跳转链接解析（lib/utils/clicker_text.dart）', () {
    const raw = '[a=cr:['
        '{"id":"hongguo/actor_info.php?user_id=885548252665226","name":"许汝祺"},'
        '{"id":"hongguo/actor_info.php?user_id=1870710670898964","name":"磊磊"},'
        '{"id":"hongguo/actor_info.php?user_id=3524381147933867","name":"陈海香"},'
        '{"id":"hongguo/actor_info.php?user_id=203852957092937","name":"崔雄伟"}'
        ']/]许汝祺/磊磊/陈海香/崔雄伟[/a]';

    test('数组形态：4 词条与 4 目标一一对应', () {
      final segs = parseClickerText(raw);
      expect(segs.length, 1);
      final link = segs.single as ClickerLink;
      expect(link.items.length, 4);
      expect(link.items[0].id, 'hongguo/actor_info.php?user_id=885548252665226');
      expect(link.items[0].name, '许汝祺');
      expect(link.items[3].name, '崔雄伟');
      expect(link.words.map((w) => w.text).toList(),
          ['许汝祺', '磊磊', '陈海香', '崔雄伟']);
      expect(link.words.map((w) => w.index).toList(), [0, 1, 2, 3]);
    });

    test('单对象形态：整块一个词条', () {
      final segs = parseClickerText(
          '[a=cr:{"id":"a/list.php?type=1","name":"科幻"}/]科幻[/a]');
      final link = segs.single as ClickerLink;
      expect(link.items.length, 1);
      expect(link.words.single.text, '科幻');
      expect(link.words.single.index, 0);
    });

    test('混合文本：前后普通段保留', () {
      final segs = parseClickerText(
          '前文[a=cr:{"id":"x/1","name":"张三"}/]张三[/a]后文');
      expect(segs.length, 3);
      expect((segs[0] as ClickerPlain).text, '前文');
      expect((segs[1] as ClickerLink).items.single.id, 'x/1');
      expect((segs[2] as ClickerPlain).text, '后文');
    });

    test('词条数与目标数不齐：整块收敛单词条', () {
      final segs = parseClickerText(
          '[a=cr:[{"id":"x/1","name":"a"},{"id":"x/2","name":"b"}]/]甲乙丙[/a]');
      final link = segs.single as ClickerLink;
      expect(link.items.length, 2);
      expect(link.words.single.text, '甲乙丙');
      expect(link.words.single.index, 0);
    });

    test('坏 JSON：保底原串显示不吞正文', () {
      const bad = '[a=cr:{oops/]张三[/a]';
      final segs = parseClickerText(bad);
      expect(segs.single, isA<ClickerPlain>());
      expect(stripClicker(bad), bad);
    });

    test('无标记文本原样', () {
      final segs = parseClickerText('普通简介，没有标记');
      expect(segs.single, isA<ClickerPlain>());
      expect(stripClicker('普通简介，没有标记'), '普通简介，没有标记');
    });

    test('strip：多段混合剥成纯显示文本', () {
      expect(stripClicker('前[a=cr:{"id":"x/1","name":"张三"}/]张三[/a]后'),
          '前张三后');
    });

    // 优酷真源实锤形态（type_id/type_name 主键名 + 嵌套 filters），首版只认
    // id/name 时整块退原始文本——SOURCE-COMPAT #26
    const youku =
        '[a=cr:{"type_id":"youku_actor@@@actor_id=1002163&actor_name=%E5%8A%A0%E5%A5%88%E9%82%A3",'
        '"type_name":"演员作品","type_flag":"1","actor_name":"加奈那","actor_id":"1002163",'
        '"filters":[{"key":"actor_name","name":"演员","init":"加奈那","value":[{"n":"加奈那","v":"加奈那"}]}]}'
        '/]加奈那[/a] 饰夏莲, [a=cr:{"type_id":"youku_actor@@@actor_id=916189","type_name":"演员作品",'
        '"actor_name":"景研竣"}/]景研竣[/a] 饰郭得友';

    test('优酷 type_id 主键名：整块解析成词条，夹注文本保留', () {
      final segs = parseClickerText(youku);
      expect(segs.length, 4);
      final link1 = segs[0] as ClickerLink;
      expect(link1.items.single.id,
          'youku_actor@@@actor_id=1002163&actor_name=%E5%8A%A0%E5%A5%88%E9%82%A3');
      expect(link1.items.single.name, '演员作品');
      expect(link1.words.single.text, '加奈那');
      expect((segs[1] as ClickerPlain).text, ' 饰夏莲, ');
      final link2 = segs[2] as ClickerLink;
      expect(link2.items.single.id, 'youku_actor@@@actor_id=916189');
      expect((segs[3] as ClickerPlain).text, ' 饰郭得友');
    });

    test('优酷形态 strip：剥出干净人名', () {
      expect(stripClicker(youku), '加奈那 饰夏莲, 景研竣 饰郭得友');
    });

    test('id/name 别名兜底：type_id 缺失时仍可解析', () {
      final link =
          parseClickerText('[a=cr:{"id":"x/1","name":"张三"}/]张三[/a]')
              .single as ClickerLink;
      expect(link.items.single.id, 'x/1');
      expect(link.items.single.name, '张三');
    });

    test('纯 id 形态：cr 后非 JSON，整值当跳转目标', () {
      const raw = '[a=cr:分类页入口id/]名称[/a]';
      final link = parseClickerText(raw).single as ClickerLink;
      expect(link.items.single.id, '分类页入口id');
      expect(link.items.single.name, '');
      expect(link.words.single.text, '名称');
    });

    test('纯 id 顿号多块：各块独立解析，顿号留在纯文本', () {
      const raw = '[a=cr:id1/]名称1[/a]、[a=cr:id2/]名称2[/a]、[a=cr:id3/]名称3[/a]';
      final segs = parseClickerText(raw);
      expect(segs.length, 5);
      expect((segs[0] as ClickerLink).items.single.id, 'id1');
      expect((segs[1] as ClickerPlain).text, '、');
      expect((segs[4] as ClickerLink).items.single.id, 'id3');
    });

    test('JSON 意图但解析失败：退原文不给假链接', () {
      const bad = '[a=cr:{oops/]张三[/a]';
      expect(parseClickerText(bad).single, isA<ClickerPlain>());
      const badArr = '[a=cr:[1,2/]张三[/a]';
      expect(parseClickerText(badArr).single, isA<ClickerPlain>());
    });

    test('JSON 有效但无 id 字段：退原文', () {
      const bad = '[a=cr:{"foo":"bar"}/]张三[/a]';
      expect(parseClickerText(bad).single, isA<ClickerPlain>());
    });
  });
}
