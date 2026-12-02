/// 源结构预检（纯函数，不碰 IO）：写源入库前按**源种分道**做结构校验，
/// 不过检给中文原因、不落盘（write_source 的可选 validate 开关与
/// hiker/legado 规则写工具、py_run 草稿直跑共用本文件）。
///
/// 分种纪律（用户 2026-12-02 定版：「影视站点按照影视爬虫修复写，
/// 听书是听书，海阔是海阔」）：识别结果决定走哪道校验，不许跨种套用——
/// 影视 py 按影视爬虫的 Spider 契约查、听书 py 在同一骨架上加听书
/// 归属声明查、海阔规则按海阔规则 JSON 形态查（绝不按 py 蜘蛛查）、
/// legado 按书源形态查（音频型书源按听书道）。
///
/// 本文件只做**静态形态**校验（类名/方法面/导出面/JSON 骨架），不验
/// 语义与连通性——真能跑通要靠 py_run 试跑与 site_check 真检。
library;

import 'package:ds_player/services/hiker_plugin/hiker_rule.dart'
    show isHikerRuleMap;
import 'package:ds_player/services/py_plugin/py_file_header.dart'
    show PyFileHeader;
import 'package:ds_player/utils/json_utils.dart';

/// 预检结论：[ok]=false 时 [problems] 是中文原因（调用方据此不落盘）；
/// [notes] 是不拦入库的提示（如缺 searchContent 将不可搜索）。
class SourceStructureResult {
  final bool ok;

  /// 分道标识：video-py / audio-py / video-dr3 / video-dr2 /
  /// video-qjs / web / hiker / legado / legado-audio / unknown
  final String kind;
  final List<String> problems;
  final List<String> notes;

  const SourceStructureResult({
    required this.ok,
    required this.kind,
    this.problems = const [],
    this.notes = const [],
  });

  Map<String, Object?> toJson() => {
        'ok': ok,
        'kind': kind,
        if (problems.isNotEmpty) 'problems': problems,
        if (notes.isNotEmpty) 'notes': notes,
      };
}

/// 听书归属证据（与 utils/site_zone.dart 的 isAudioSite 同口径）：
/// category ∈ {音乐, 听, 听书} 或名字带 [听] 标签。
bool audioZoneEvidence({required String category, required String name}) =>
    const {'音乐', '听', '听书'}.contains(category.trim()) ||
    name.contains('[听]') ||
    name.contains('听书');

/// 蜘蛛树文件（py/js/dr3/dr2/html）预检。[zone] 显式指定走哪道
/// （'video' 影视 / 'audio' 听书）；不给时按文件头 category 与文件
/// 名标签推断，推不出按影视道。
SourceStructureResult validateSpiderFile({
  required String path,
  required String content,
  String? zone,
}) {
  final norm = path.replaceAll('\\', '/');
  final fileName = norm.split('/').last;
  final problems = <String>[];
  final notes = <String>[];

  if (content.trim().isEmpty) {
    problems.add('文件内容为空');
  }
  if (content.contains('\u0000')) {
    problems.add('内容含 NUL 字节，像是二进制文件，不是源代码文本');
  }

  if (norm.endsWith('.py')) {
    // 听书道识别：显式 zone > @header category > 文件名标签
    final header = PyFileHeader.parse(content);
    final isAudio = zone == 'audio' ||
        (zone == null &&
            audioZoneEvidence(
              category: header?.category ?? '',
              name: fileName,
            ));
    final kind = isAudio ? 'audio-py' : 'video-py';
    if (problems.isEmpty) {
      _validatePySpider(
        content,
        isAudio: isAudio,
        headerCategory: header?.category ?? '',
        fileName: fileName,
        problems: problems,
        notes: notes,
      );
      if (zone == 'audio' &&
          !audioZoneEvidence(
            category: header?.category ?? '',
            name: fileName,
          )) {
        problems.add('听书源未声明听书归属：@header 需声明 '
            "类型: '听书'（或音乐/听），或文件名带 [听] 标签——否则"
            '入库后会落进影视区，听书区里找不到');
      }
    }
    return SourceStructureResult(
      ok: problems.isEmpty,
      kind: kind,
      problems: problems,
      notes: notes,
    );
  }

  if (norm.endsWith('.js')) {
    // JS 三形态按首段目录分道（与 sourceSyncKindForPath 的
    // startsWith 口径一致：相对路径首段就是引擎目录）
    final kind = norm.startsWith('dr3/')
        ? 'video-dr3'
        : norm.startsWith('dr2/')
            ? 'video-dr2'
            : 'video-qjs';
    if (problems.isEmpty) {
      switch (kind) {
        case 'video-dr3':
          if (!content.contains('export default')) {
            problems.add('dr3 源缺 export default：drpy3 源必须默认导出'
                ' {meta, rule, 钩子} 对象');
          } else if (!content.contains('rule') &&
              !content.contains('meta')) {
            problems.add('dr3 源的默认导出里没找到 rule/meta：'
                '声明式字段（分类/一级/详情地址）无处落');
          }
        case 'video-dr2':
          if (!RegExp(r'(var|let|const)\s+rule\s*=').hasMatch(content) &&
              !RegExp(r'^\s*rule\s*=\s*\{', multiLine: true)
                  .hasMatch(content)) {
            problems.add('dr2 源缺 rule 对象定义（var rule = {...}）：'
                'drpy2 靠 rule 声明分类与解析规则');
          }
        default: // video-qjs（CatVod 形态）
          final hasEvalReturn = content.contains('__jsEvalReturn');
          final hasInit = RegExp(r'function\s+init\s*\(').hasMatch(content);
          final hasList = RegExp(r'function\s+(home|category)\s*\(')
              .hasMatch(content);
          if (!hasEvalReturn && !(hasInit && hasList)) {
            problems.add('qjs 源导出面不完整：需要 export function '
                '__jsEvalReturn() 返回含 init/home/category/detail/play/'
                'search 的对象，或至少定义 init 与 home/category 函数');
          }
      }
    }
    return SourceStructureResult(
      ok: problems.isEmpty,
      kind: kind,
      problems: problems,
      notes: notes,
    );
  }

  if (norm.endsWith('.html') || norm.endsWith('.json')) {
    if (problems.isEmpty) {
      if (norm.endsWith('.json')) {
        final parsed = JsonUtils.parse(content);
        if (parsed is! Map) {
          problems.add('web 源 .json 必须是单个 JSON 对象（站点清单形态）');
        }
      } else if (!content.contains('<')) {
        problems.add('web 源 .html 里没找到任何标签，不像 HTML 页面');
      }
    }
    return SourceStructureResult(
      ok: problems.isEmpty,
      kind: 'web',
      problems: problems,
      notes: notes,
    );
  }

  return SourceStructureResult(
    ok: false,
    kind: 'unknown',
    problems: ['无法识别的源文件类型：$fileName（只认 .py/.js/.html/.json）'],
  );
}

/// py Spider 骨架校验（影视/听书同一契约骨架，听书道额外查归属——
/// 见 [validateSpiderFile]；此处只查类与方法面）。
void _validatePySpider(
  String content, {
  required bool isAudio,
  required String headerCategory,
  required String fileName,
  required List<String> problems,
  required List<String> notes,
}) {
  final classMatch =
      RegExp(r'class\s+Spider\s*(?:\(([^)]*)\))?\s*:').firstMatch(content);
  if (classMatch == null) {
    problems.add('没找到 class Spider 定义：py 源的蜘蛛类必须命名为 '
        'Spider（壳子按此名装载）');
    return;
  }
  final bases = classMatch.group(1) ?? '';
  final inheritsBase = bases.contains('BaseSpider');
  final methods = RegExp(r'^\s*def\s+(\w+)\s*\(', multiLine: true)
      .allMatches(content)
      .map((m) => m.group(1)!)
      .toSet();
  if (!inheritsBase) {
    // 自包含类：核心方法必须自备（基类默认空实现帮不上忙）。
    // 影视与听书同骨架：分类/详情/播放是立身三件，缺一即废源。
    const core = [
      'homeContent',
      'categoryContent',
      'detailContent',
      'playerContent',
    ];
    final missing = core.where((m) => !methods.contains(m)).toList();
    if (missing.isNotEmpty) {
      problems.add('Spider 未继承 BaseSpider 且缺核心方法：'
          '${missing.join('、')}（自包含类必须自备，或改继承 BaseSpider '
          '只覆写需要的）');
    }
  } else if (!methods.contains('playerContent') &&
      !methods.contains('detailContent')) {
    notes.add('Spider 只继承了 BaseSpider 的空实现：detailContent/'
        'playerContent 都没覆写时详情与播放都是空的');
  }
  if (!methods.contains('searchContent')) {
    notes.add(isAudio
        ? '未实现 searchContent：该听书源将不可搜索（专辑只能翻分类找）'
        : '未实现 searchContent：该源将不可搜索');
  }
  if (isAudio && headerCategory.isEmpty && !fileName.contains('[听]')) {
    notes.add("听书源建议在 @header 写明 类型: '听书'，归属更稳");
  }
}

/// 海阔规则预检（海阔道：按规则 JSON 形态查，绝不按 py 蜘蛛查）。
SourceStructureResult validateHikerRule(String jsonText) {
  final problems = <String>[];
  final notes = <String>[];
  final decoded = JsonUtils.parse(jsonText.trim());
  if (decoded is! Map<String, dynamic>) {
    problems.add('海阔规则必须是单个 JSON 对象（解析失败或顶层不是对象）');
    return SourceStructureResult(ok: false, kind: 'hiker', problems: problems);
  }
  if (!isHikerRuleMap(decoded)) {
    problems.add('不是海阔规则：缺 title，或 find_rule/searchFind 都缺'
        '（海阔规则靠 find_rule 解析首页/分类、searchFind 解析搜索）');
  }
  // 分类名/址配对（海阔口径 & 分隔一一对应，错位会串分类）
  final names = (decoded['class_name']?.toString() ?? '')
      .split('&')
      .where((e) => e.trim().isNotEmpty)
      .length;
  final urls = (decoded['class_url']?.toString() ?? '')
      .split('&')
      .where((e) => e.trim().isNotEmpty)
      .length;
  if (names > 0 && urls > 0 && names != urls) {
    problems.add('class_name 与 class_url 数量对不上（$names 个名 vs '
        '$urls 个址）：海阔分类按 & 分隔一一配对，错位会串分类');
  }
  if ((decoded['url']?.toString() ?? '').isEmpty &&
      (decoded['search_url']?.toString() ?? '').isEmpty) {
    notes.add('url 与 search_url 都为空：规则只能靠分类直达，首页可能为空');
  }
  return SourceStructureResult(
    ok: problems.isEmpty,
    kind: 'hiker',
    problems: problems,
    notes: notes,
  );
}

/// legado 书源预检（书源道：bookSourceName/Url 必填；含音频型
/// （bookSourceType=1）时按听书道标注——听书书源的修复口径是章节
/// 与音频规则，不是影视详情/播放口径）。
SourceStructureResult validateLegadoRules(String jsonText) {
  final problems = <String>[];
  final notes = <String>[];
  final decoded = JsonUtils.parse(jsonText.trim());
  final List<dynamic> entries;
  if (decoded is List) {
    entries = decoded;
  } else if (decoded is Map) {
    entries = [decoded];
  } else {
    problems.add('legado 书源必须是 JSON 对象或对象数组');
    return SourceStructureResult(ok: false, kind: 'legado', problems: problems);
  }
  if (entries.isEmpty) {
    problems.add('书源数组为空，没有可入库的条目');
  }
  var hasAudio = false;
  for (var i = 0; i < entries.length; i++) {
    final e = entries[i];
    if (e is! Map) {
      problems.add('第 ${i + 1} 条不是 JSON 对象');
      continue;
    }
    final name = e['bookSourceName']?.toString().trim() ?? '';
    final url = e['bookSourceUrl']?.toString().trim() ?? '';
    if (name.isEmpty) problems.add('第 ${i + 1} 条缺 bookSourceName');
    if (url.isEmpty) problems.add('第 ${i + 1} 条缺 bookSourceUrl');
    final type = int.tryParse('${e['bookSourceType'] ?? 0}') ?? 0;
    if (type == 1) hasAudio = true;
    if (type == 0 && (e['ruleToc'] == null && e['exploreUrl'] == null)) {
      notes.add('「$name」是文本型书源但没给 ruleToc/exploreUrl：'
          '目录规则缺失时章节列表会为空');
    }
  }
  if (hasAudio) {
    notes.add('含音频型书源（bookSourceType=1）：按听书道入库，'
        '章节与音频地址走 ruleToc/ruleContent 的音频口径');
  }
  return SourceStructureResult(
    ok: problems.isEmpty,
    kind: hasAudio ? 'legado-audio' : 'legado',
    problems: problems,
    notes: notes,
  );
}
