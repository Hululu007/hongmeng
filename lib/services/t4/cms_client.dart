import 'dart:convert' show Encoding, utf8;
import 'dart:isolate' show Isolate;
import 'dart:typed_data' show Uint8List;

import 'package:charset/charset.dart' show Charset, gbk;
import 'package:dio/dio.dart' show Options, ResponseType;
import 'package:ds_player/http/init.dart' show T4Request;
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/qjs_plugin/qjs_plugin_manager.dart'
    show LocalGatewayPort;
import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/txt_codec.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:xml/xml.dart';

/// CMS 响应归一结构（XML/JSON 双格式解析的统一出口）。
/// 公开 + 测试可见：离线单测注入固定响应体直连 [CmsClient.parseResponse]
///（docs/t4/CMS-ADAPTER-DESIGN.md §三）
typedef CmsPage = ({
  List<T4Category> classes,
  List<T4Vod> vods,
  int? pagecount,
  int? total,
  int? limit,
});

/// CMS 资源站适配器（t0 XML / t1 JSON，docs/t4/CMS-ADAPTER-DESIGN.md）。
///
/// 协议基准 = FongMi TV SiteApi：首页 GET 裸 api；分类 ac=videolist(t0)/detail(t1)
/// + t + pg；详情同 ac + ids；搜索 wd + pg；**播放不发请求**（集 URL 即直链，
/// 直链/嗅探分流在 PlayResolver）。方法签名与 T4Client 同构，调用点无感。
class CmsClient {
  final T4Site site;
  CmsClient(this.site);

  bool get _isXml => site.cmsType == 0;

  /// FongMi SiteApi.ac()：t0=videolist，其余=detail
  String get _ac => _isXml ? 'videolist' : 'detail';

  // ============ 请求层（bytes + 编码自适应，GBK 站必需） ============

  /// GET 并按响应编码解码为文本。复用 T4Request.dio 单例（重试/超时/UA 全继承），
  /// 走 bytes 通道绕开其恒 utf8 的 responseDecoder（GBK 体会被替换符毁掉且不可逆）。
  /// ⚠️ dio autoUncompress=false 且 bytes 模式跳过 responseDecoder——gzip/br
  /// 压缩字节必须在此手动解压，否则全是乱码（360zyzz 实锤：HTML 判定/解析全挂）
  /// file:// api 经网关 /file 代理转 http（FILE-PROXY §C8，dio 无 file 适配器；
  /// 静态全量 xml 形态理论可通，R3 待验证）
  Future<String?> _getText(String url) async {
    try {
      final res = await T4Request.dio.get(
        LocalGatewayPort.gatewayUrlOf(url),
        options: Options(responseType: ResponseType.bytes),
      );
      final data = res.data;
      if (data is! List<int>) return null;
      final bytes = T4Request.responseBytesDecoder(data, res.headers.map);
      return decodeBytes(bytes, res.headers.value('content-type'));
    } catch (_) {
      return null;
    }
  }

  /// 编码判定：Content-Type charset 参数（GBK 系经 charset 包，其余
  /// dart:convert）→ decodeTxtBytes 启发式（BOM → UTF-8 严格 → GBK 兜底）
  @visibleForTesting
  static String decodeBytes(List<int> bytes, String? contentType) {
    final m = RegExp(
      r'charset=([\w-]+)',
      caseSensitive: false,
    ).firstMatch(contentType ?? '')?.group(1);
    if (m != null) {
      final codec = _codecByName(m);
      if (codec != null) {
        try {
          return codec.decode(bytes);
        } catch (_) {}
      }
    }
    final u8 = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    try {
      return decodeTxtBytes(u8);
    } catch (_) {
      return utf8.decode(u8, allowMalformed: true);
    }
  }

  static Encoding? _codecByName(String name) {
    final norm = name.trim().toLowerCase();
    if (norm.contains('gb') || norm == 'cp936' || norm == 'ms936') return gbk;
    try {
      return Charset.getByName(norm);
    } catch (_) {
      return null;
    }
  }

  Uri _uri(Map<String, String> params) {
    final base = Uri.parse(site.api);
    // 保留 site.api 自带 query（pwd 类参数不丢，对齐 T4Client._uri 铁律）
    return base.replace(queryParameters: {...base.queryParameters, ...params});
  }

  Future<String?> _get(Map<String, String> params) =>
      _getText(_uri(params).toString());

  // ============ 六方法同构面 ============

  Future<({
    List<T4Category> classes,
    Map<String, List<T4FilterGroup>> filters,
    List<T4Vod> list,
  })?>
  home() async {
    // CMS 首页 = GET 裸 api（FongMi 不带任何参数）
    final page = await parseResponse(await _getText(site.api));
    if (page == null) return null;
    final list = await _fetchPics(page.vods);
    return (
      classes: page.classes,
      filters: const <String, List<T4FilterGroup>>{},
      list: list,
    );
  }

  Future<T4Page> category({
    required String tid,
    int pg = 1,
    Map<String, String> ext = const {},
  }) async {
    // CMS 无筛选元数据下发（filters 恒空），ext 忽略；分类页不补图（对齐 FongMi）
    final page = await parseResponse(await _get({'ac': _ac, 't': tid, 'pg': '$pg'}));
    // 空页用可增长空表（`<T4Vod>[]` 而非 const []）：_fetchPics 对空表原样
    // 返回，列表最终会被直接赋进 RxList，const 表作 backing 后 clear/add 抛
    // "Cannot change the length of an unmodifiable list"（同 t4_client 注释）
    final vods = page?.vods ?? <T4Vod>[];
    return T4Page(list: vods, page: pg, hasNext: hasNext(page, vods, pg));
  }

  Future<T4Vod?> detail(String vodId) async {
    final page = await parseResponse(await _get({'ac': _ac, 'ids': vodId}));
    if (page == null) return null;
    for (final vod in page.vods) {
      if (vod.vodId == vodId) return vod;
    }
    final first = page.vods.firstOrNull;
    // 对齐 T4Client：部分源不回传 vod_id，用请求 id 回填
    if (first != null && first.vodId.isEmpty) {
      return first.copyWith(vodId: vodId);
    }
    return first;
  }

  Future<T4Page> search(String keyword, {int pg = 1}) async {
    final page = await parseResponse(await _get({'wd': keyword, 'pg': '$pg'}));
    final list = await _fetchPics(page?.vods ?? <T4Vod>[]);
    return T4Page(list: list, page: pg, hasNext: hasNext(page, list, pg));
  }

  Future<bool> ping() async {
    try {
      final vod = await detail('1');
      return vod != null;
    } catch (_) {
      return false;
    }
  }

  /// 测活诊断（手动添加源「测试」按钮）：返回直接可 toast 的结论文案。
  /// 区分网络失败 / 网页误填 / 格式错误 / 可用（含统计）四种结论
  Future<String> probe() async {
    final text = await _getText(site.api);
    if (text == null) return '请求失败：无法连接或超时';
    final page = await parseResponse(text);
    if (page == null) {
      // HTML 判定用前缀窗口 contains：站点首页常见 <!--注释--> / 空行 /
      // BOM 打头，startsWith 会漏判（360zyzz 实测）
      final head = text.trimLeft().toLowerCase();
      final window = head.length > 512 ? head.substring(0, 512) : head;
      final isHtml =
          window.contains('<!doctype') || window.contains('<html');
      return isHtml
          ? '返回的是网页不是采集接口，请填完整接口地址（如 https://域名/api.php/provide/vod/at/json）'
          : '响应不是有效的 CMS ${_isXml ? 'XML' : 'JSON'} 数据';
    }
    if (page.classes.isEmpty && page.vods.isEmpty) {
      return '接口可达但没有返回分类/影片数据';
    }
    return '可用 · ${page.classes.length} 个分类 · ${page.vods.length} 条影片';
  }

  // ============ 补图（FongMi fetchPic） ============

  /// videolist/首页响应常缺 pic：列表首条无图时按 ids 重拉一次详情口径换回
  /// 带图列表（对齐 FongMi：只补 home/search；一页约 20 条 URL 长度无虞）。
  /// 重拉空/失败保留原列表（优雅降级，不因补图失败整页空白）
  Future<List<T4Vod>> _fetchPics(List<T4Vod> vods) async {
    if (vods.isEmpty || vods.first.vodPic.isNotEmpty) return vods;
    final ids = [for (final v in vods) if (v.vodId.isNotEmpty) v.vodId];
    if (ids.isEmpty) return vods;
    final page = await parseResponse(await _get({'ac': _ac, 'ids': ids.join(',')}));
    if (page == null || page.vods.isEmpty) return vods;
    return page.vods;
  }

  // ============ 响应解析（XML / JSON 双格式归一） ============

  /// cms0 恒按 XML、cms1 恒按 JSON；形态探测兜底误配源（声明 t1 实回 XML 等）
  Future<CmsPage?> parseResponse(String? raw) async {
    if (raw == null) return null;
    // U+FEFF 非空白字符，trimLeft 不剥，手工去（BOM 字节已在解码层剥，
    // 这里兜 content-type 声明解码路径漏网的）
    final text = raw.startsWith('\uFEFF') ? raw.substring(1) : raw;
    // XML 大文本解析降载（PERF B1-2）：xml 包纯 Dart、坏 XML 双遍正则
    // 扫描，MB 级响应主 isolate 百 ms 级；CmsPage record 纯值可跨 isolate
    if (_isXml || _looksXml(text)) {
      if (text.length > 256 * 1024) {
        return Isolate.run(() => parseXml(text));
      }
      return parseXml(text);
    }
    return parseJson(text);
  }


  static bool _looksXml(String text) {
    final full = text.trimLeft();
    final head = full.length > 256 ? full.substring(0, 256) : full;
    return head.startsWith('<?xml') || head.startsWith('<rss');
  }

  /// JSON → 归一结构（离线单测直连）
  @visibleForTesting
  static CmsPage? parseJson(String text) {
    final json = JsonUtils.parseMap(text);
    if (json == null) return null;
    final classes = [
      for (final e in json['class'] as List? ?? [])
        if (e is Map) T4Category.fromJson(Map<String, dynamic>.from(e)),
    ];
    final vods = [
      for (final e in json['list'] as List? ?? [])
        if (e is Map) T4Vod.fromJson(Map<String, dynamic>.from(e)),
    ];
    return (
      classes: classes,
      vods: vods,
      pagecount: _toInt(json['pagecount']),
      total: _toInt(json['total']),
      limit: _toInt(json['limit']),
    );
  }

  /// XML → 归一结构。坏 XML 容错：CMS 站常见裸 `&`（未转义）——首解失败
  /// 补转义重试一次，再失败返回 null（不抛，保持列表可渲染）
  @visibleForTesting
  static CmsPage? parseXml(String text) {
    XmlDocument? doc;
    try {
      doc = XmlDocument.parse(text);
    } on XmlException {
      try {
        doc = XmlDocument.parse(_escapeBareAmpersands(text));
      } on XmlException {
        return null;
      } on ArgumentError {
        return null;
      }
    } on ArgumentError {
      return null;
    }
    final classes = [
      for (final ty in doc.findAllElements('ty'))
        T4Category(typeId: ty.getAttribute('id') ?? '', name: ty.innerText.trim()),
    ];
    final vods = [
      for (final video in doc.findAllElements('video')) _xmlVod(video),
    ];
    int? pagecount;
    int? total;
    int? limit;
    final listEl = doc.findAllElements('list').firstOrNull;
    if (listEl != null) {
      pagecount = _toInt(listEl.getAttribute('pagecount'));
      // MacCMS XML 属性名是 pagesize/recordcount（limit/total 是 JSON 顶层键）
      total = _toInt(listEl.getAttribute('total')) ??
          _toInt(listEl.getAttribute('recordcount'));
      limit = _toInt(listEl.getAttribute('limit')) ??
          _toInt(listEl.getAttribute('pagesize'));
    }
    return (
      classes: classes,
      vods: vods,
      pagecount: pagecount,
      total: total,
      limit: limit,
    );
  }

  /// 转义非实体裸 `&`（`&amp;` `&#123;` 等合法实体保留）
  static String _escapeBareAmpersands(String text) {
    return text.replaceAllMapped(
      RegExp(r'&(?!(#\d+|#x[0-9a-fA-F]+|amp|lt|gt|quot|apos);)'),
      (m) => '&amp;',
    );
  }

  /// XML `<video>` → T4Vod：字段短形态映射 + dl/dd 组装 playFrom/playUrl
  /// （`$$$` 连接多线路），选集解析复用 T4Vod.lines 零改写
  static T4Vod _xmlVod(XmlElement video) {
    String t(String name) => video.getElement(name)?.innerText.trim() ?? '';
    final flags = <String>[];
    final urls = <String>[];
    for (final dl in video.findElements('dl')) {
      for (final dd in dl.findElements('dd')) {
        flags.add(dd.getAttribute('flag')?.trim() ?? '');
        urls.add(dd.innerText.trim());
      }
    }
    return T4Vod(
      vodId: t('id'),
      vodName: t('name'),
      vodPic: t('pic'),
      vodRemarks: t('note'),
      content: t('des'),
      year: t('year'),
      area: t('area'),
      actor: t('actor'),
      director: t('director'),
      playFrom: flags.join(r'$$$'),
      playUrl: urls.join(r'$$$'),
    );
  }

  // ============ 分页终止（对齐 T4Client._resolveHasNext 语义） ============

  /// 离线单测直连（实例路径经 category/search 消费）
  @visibleForTesting
  static bool hasNext(CmsPage? page, List<T4Vod> list, int pg) {
    if (page == null) return false;
    final pc = page.pagecount;
    if (pc != null) return pg < pc;
    if (list.isEmpty) return false;
    final total = page.total;
    final limit = page.limit;
    if (total != null && limit != null && limit > 0) {
      return pg * limit < total;
    }
    // 无法判定时假定还有下一页，空列表翻页终止兜底
    return true;
  }

  static int? _toInt(dynamic v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v);
    return null;
  }
}

/// CMS 集地址直链判定（PlayResolver 分流用）：媒体后缀 → direct，其余当网页
/// → sniff。自包含后缀集（FongMi SNIFFER 白名单同族从宽补常见视频后缀），
/// 不引入嗅探器的模糊特征（`type=m3u8` 等模糊命中走嗅探更稳）
final RegExp _cmsDirectMediaRe = RegExp(
  r'\.(m3u8|mp4|mkv|flv|avi|ts|webm|mp3|m4a|aac|mov|wmv|mpd)(\?|#|$)',
  caseSensitive: false,
);

bool isCmsDirectMedia(String url) =>
    _cmsDirectMediaRe.hasMatch(url.split('#').first);
