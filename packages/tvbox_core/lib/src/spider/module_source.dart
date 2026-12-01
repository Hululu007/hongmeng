import 'dart:io' show File;
import 'dart:typed_data';

/// `assets://` 模块说明符 → 本地库文件路径（catvod 生态约定）。
///
/// cat 源常见 `import … from 'assets://js/lib/mod.js'` 形态：FongMi 语义是
/// 读 APK 内置 assets/js/lib/（库打包进包体），drpy-node 服务端语义是重写
/// 到 spider/catLib/（esm-register.mjs）。本实现取 drpy-node 语义——库文件
/// 由市场 catLib 源码包装到设备固定目录（dsplayer/catLib/），引擎按
/// [libDirs] 候选顺序探测，不打进 APK。
///
/// 映射规则：剥 `assets://` 前缀后，`js/lib/` 前缀同样剥掉（生态里唯一在
/// 用的子路径），剩余文件名落候选目录探测；其余 `assets://<path>` 容错直落。
/// 任一候选命中返回真实本地路径；未命中返回 null（调用方回落原逻辑，
/// 保持「缺依赖返回空模块」的既有降级）。
String? resolveAssetModule(String name, List<String> libDirs) {
  if (libDirs.isEmpty || !name.startsWith('assets://')) return null;
  var rest = name.substring('assets://'.length);
  while (rest.startsWith('/')) {
    rest = rest.substring(1);
  }
  if (rest.startsWith('js/lib/')) rest = rest.substring('js/lib/'.length);
  if (rest.isEmpty || rest.contains('..')) return null;
  for (final dir in libDirs) {
    final f = File('$dir/$rest');
    if (f.existsSync()) return f.path;
  }
  return null;
}

/// 模块说明符是否带协议前缀（`xxx://`，含 `assets://`/`file://`）或
/// `data:` 数据 URI。
///
/// 带协议的说明符是**绝对引用**，任何 base 拼接都是错的——拼接产物
/// `http://host/cat/assets://js/lib/mod.js` 既不是有效 URL 也永远下载不到
/// （2026-10-15 真机实锤：cat 源 assets:// 未命中 catLib 时被拼成该形态 →
/// 网关 404 → 空模块 → "Could not find export 'distance' in module
/// 'http://…/cat/assets://…'" 误导性报错）。Windows 裸盘符（`C:/x`）不带
/// `//`，不在此列，本地路径拼接语义不受影响。
bool isProtocolModuleSpec(String name) =>
    _protocolRe.hasMatch(name) || name.startsWith('data:');

final _protocolRe = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.\-]*://');

/// `assets://` 未命中库目录的一次性可操作提示（同说明符去重，防依赖树
/// 递归刷屏）。典型场景 = catLib 库包未安装：源侧最终报错是引擎的
/// 「Could not find export …」，没有这行日志看不出该装什么。
void hintMissingAssetModule(
  String spec,
  void Function(String message)? logger,
  List<String> libDirs,
) {
  if (!spec.startsWith('assets://')) return;
  if (!_assetMissHinted.add(spec)) return;
  final dirs = libDirs.isEmpty ? '未注入库目录' : libDirs.join(', ');
  logger?.call('cat 源依赖库未找到: $spec（已探测: $dirs；'
      '请在「插件中心 → 市场」安装 catlib 库包）');
}

final Set<String> _assetMissHinted = <String>{};

/// 爬虫模块来源。
///
/// 对应原版 `FileUtils.loadModule`。**这个接口必须是同步的**：
/// 模块加载发生在 JS 引擎的 import 回调里，引擎在等待返回值，
/// 没有 await 的机会。因此网络下载必须在引擎初始化之前由外层完成，
/// 这里只负责读本地缓存 / assets。
abstract class ModuleSource {
  /// 返回模块内容。可能是源码，也可能是 `//bb` 或 `//DRPY` 前缀的
  /// base64 bytecode；不存在时返回 null。
  String? loadSync(String name);

  /// 保存模块内容，供下次直接命中缓存。
  void save(String name, String content);

  /// 缓存已编译的字节码，避免每次启动都重新编译 cheerio（680KB）。
  void saveBytecode(String name, Uint8List bytecode);

  Uint8List? loadBytecode(String name);
}

/// 模块内容有效性判定。
///
/// 严格对齐原版 `JsSpider.isInvalidModuleContent`：站点把 404 页面当
/// 模块返回是家常便饭，不做这层判定会在引擎里抛出难以理解的语法错误。
bool isInvalidModuleContent(String? content) {
  if (content == null || content.isEmpty) return true;
  var trim = content.trim();
  // 去掉 UTF-8 BOM
  if (trim.startsWith('\uFEFF')) trim = trim.substring(1).trim();
  final lower = trim.toLowerCase();
  return lower.startsWith('<') ||
      lower.startsWith('{"code":404') ||
      lower.startsWith('404') ||
      lower.startsWith('not found');
}

/// 把 `//bb` 编码的 bytecode 转成引擎可直接读取的格式。
///
/// 对齐原版 `JsSpider.byteFF`：丢弃前 4 个字节的头部，
/// 首字节置 1（JS_READ_OBJ_BYTECODE 标志）。
Uint8List decodeBbBytecode(String content) {
  final raw = content.replaceFirst('//bb', '');
  return _byteFF(base64UrlSafeToBytes(raw));
}

/// 把 `//DRPY` 编码的 bytecode 转成引擎可读格式（已是完整 bytecode）。
Uint8List decodeDrpyBytecode(String content) =>
    base64UrlSafeToBytes(content.replaceFirst('//DRPY', ''));

Uint8List _byteFF(List<int> bytes) {
  final out = Uint8List(bytes.length - 4);
  out[0] = 1;
  out.setRange(1, out.length, bytes, 5);
  return out;
}

/// base64 解码，兼容标准与 URL-safe 两种字母表，并容忍缺失 padding。
Uint8List base64UrlSafeToBytes(String input) {
  var s = input.replaceAll(RegExp(r'\s'), '').replaceAll('-', '+').replaceAll('_', '/');
  final remainder = s.length % 4;
  if (remainder != 0) s += '=' * (4 - remainder);
  const table =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  final out = <int>[];
  var buffer = 0;
  var bits = 0;
  for (var i = 0; i < s.length; i++) {
    final c = s[i];
    if (c == '=') break;
    final v = table.indexOf(c);
    if (v < 0) continue;
    buffer = (buffer << 6) | v;
    bits += 6;
    if (bits >= 8) {
      bits -= 8;
      out.add((buffer >> bits) & 0xFF);
    }
  }
  return Uint8List.fromList(out);
}
