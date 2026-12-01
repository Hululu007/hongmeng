import 'package:ds_player/services/subtitle/sub_entry.dart';
import 'package:ds_player/services/subtitle/subtitle_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SRT 解析', () {
    test('标准块：序号 + 逗号毫秒时间轴 + 多行文本', () {
      const srt = '1\n00:00:01,000 --> 00:00:04,000\n你好\n世界\n\n'
          '2\n00:00:05,500 --> 00:00:08,250\n第二条';
      final cues = parseSubtitle(srt);
      expect(cues, hasLength(2));
      expect(cues[0].start, const Duration(seconds: 1));
      expect(cues[0].end, const Duration(seconds: 4));
      expect(cues[0].text, '你好\n世界');
      expect(cues[1].start, const Duration(milliseconds: 5500));
      expect(cues[1].text, '第二条');
    });

    test('行内 HTML 标签剥除（<i>/<font>）', () {
      const srt = '1\n00:00:01,000 --> 00:00:02,000\n<i>斜体</i>与<font color="red">红色</font>';
      final cues = parseSubtitle(srt);
      expect(cues.single.text, '斜体与红色');
    });

    test('空白文本块跳过', () {
      const srt = '1\n00:00:01,000 --> 00:00:02,000\n   \n\n2\n00:00:03,000 --> 00:00:04,000\n有效';
      expect(parseSubtitle(srt), hasLength(1));
    });

    test('乱序输入按 start 排序；end<=start 的倒挂条目剔除', () {
      const srt = '1\n00:00:05,000 --> 00:00:02,000\n倒挂\n\n'
          '2\n00:00:03,000 --> 00:00:04,000\n后出现\n\n'
          '3\n00:00:01,000 --> 00:00:02,000\n先出现';
      final cues = parseSubtitle(srt);
      expect(cues, hasLength(2));
      expect(cues[0].text, '先出现');
      expect(cues[1].text, '后出现');
    });
  });
  group('WebVTT 解析', () {
    test('WEBVTT 头 + cue id 行 + 点毫秒时间轴', () {
      const vtt = 'WEBVTT\n\n'
          'intro\n00:00:01.000 --> 00:00:03.000\n欢迎观看\n\n'
          '00:00:04.500 --> 00:00:06.000 position:50% align:center\n带设置行';
      final cues = parseSubtitle(vtt);
      expect(cues, hasLength(2));
      expect(cues[0].text, '欢迎观看');
      expect(cues[1].start, const Duration(milliseconds: 4500));
      expect(cues[1].text, '带设置行');
    });

    test('vtt 语音标签 <v Speaker> 剥除', () {
      const vtt = 'WEBVTT\n\n00:00:01.000 --> 00:00:02.000\n<v 张三>你好';
      expect(parseSubtitle(vtt).single.text, '你好');
    });
  });

  group('ASS 解析', () {
    const assHeader = '[Script Info]\nScriptType: v4.00+\n\n'
        '[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n';

    test('Dialogue 提取：覆写标签剥除 + \\N 换行 + 文本含逗号', () {
      const ass = '$assHeader'
          'Dialogue: 0,0:00:01.00,0:00:03.50,Default,,0,0,0,,{\\pos(300,50)}你好,世界\\N第二行\n';
      final cues = parseSubtitle(ass);
      expect(cues, hasLength(1));
      expect(cues.single.start, const Duration(seconds: 1));
      expect(cues.single.end, const Duration(milliseconds: 3500));
      expect(cues.single.text, '你好,世界\n第二行');
    });

    test('同起止双行（双语）合并为一条', () {
      const ass = '$assHeader'
          'Dialogue: 0,0:00:01.00,0:00:02.00,CHS,,0,0,0,,简体\n'
          'Dialogue: 0,0:00:01.00,0:00:02.00,ENG,,0,0,0,,English\n'
          'Dialogue: 0,0:00:03.00,0:00:04.00,CHS,,0,0,0,,第三条\n';
      final cues = parseSubtitle(ass);
      expect(cues, hasLength(2));
      expect(cues[0].text, '简体\nEnglish');
      expect(cues[1].text, '第三条');
    });

    test('Comment 行与 Style/Format 行不误吃', () {
      const ass = '$assHeader'
          'Comment: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,注释\n'
          'Dialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,正文\n';
      expect(parseSubtitle(ass).single.text, '正文');
    });
  });

  group('格式嗅探', () {
    test('三格式特征', () {
      expect(detectSubFormat('WEBVTT\n\n'), SubFormat.vtt);
      expect(detectSubFormat('[Script Info]\n'), SubFormat.ass);
      expect(
          detectSubFormat('1\n00:00:01,000 --> 00:00:02,000\n文本'), SubFormat.srt);
      // BOM 后的特征也认
      expect(detectSubFormat('\uFEFFWEBVTT\n'), SubFormat.vtt);
    });
  });

  group('cue 时间边界', () {
    const cue = SubCue(
      start: Duration(seconds: 10),
      end: Duration(seconds: 20),
      text: 'x',
    );
    test('contains 半开区间 [start, end)', () {
      expect(cue.contains(const Duration(seconds: 10)), isTrue);
      expect(cue.contains(const Duration(seconds: 19, milliseconds: 999)), isTrue);
      expect(cue.contains(const Duration(seconds: 20)), isFalse);
      expect(cue.contains(const Duration(seconds: 9)), isFalse);
      expect(cue.contains(const Duration(seconds: -1)), isFalse);
    });
  });
}
