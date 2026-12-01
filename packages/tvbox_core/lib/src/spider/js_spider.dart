import 'dart:convert';
import 'dart:io' show File, gzip, sleep;
import 'dart:typed_data';

import '../host/host_api.dart';
import '../js/js_engine.dart';
import 'cat_runtime_globals.dart';
import 'cat_selector_globals.dart';
import 'module_source.dart';
import 'spider.dart';

/// 模块化加载器。
///
/// 对应原版 `JsSpider.createCtx()` 里的 `BytecodeModuleLoader`。
/// 爬虫 import 的每一个模块都会走这里：cheerio、crypto-js、gbk、
/// cat.js、utils.js、模板.js……命中不了就返回空模块，让 import 拿到
/// undefined 而不是抛错——这样缺依赖的站点还能部分可用。
class TvBoxModuleLoader implements JsModuleLoader {
  TvBoxModuleLoader(this._engine, this._modules,
      {this.logger, this.assetLibDirs = const []});

  final JsEngine _engine;
  final ModuleSource _modules;
  final void Function(String message)? logger;

  /// `assets://` 库目录候选（见 resolveAssetModule；空 = 不识别该协议）。
  final List<String> assetLibDirs;

  Uint8List? _emptyBytecode;

  /// 预置模块桩（docs/plugin/DR2-OPT-DESIGN.md W4）：pako/JSON5 的 import 请求
  /// 返回导出全局实现的 ESM 桩——全局由 worker 预置（pako→so zlib 的 C
  /// 实现、JSON5→官方 UMD），不再落空模块。bundle 拍平通路不经 module
  /// loader，由 JsSpider._depLoadExpr 的同名分支接到全局。
  static bool _isPresetModule(String name) =>
      name.contains('pako') || name.contains('json5');

  static const String _pakoStubSource = '''
const pako = globalThis.pako;
export default pako;
export const inflate = pako && pako.inflate;
export const inflateRaw = pako && pako.inflateRaw;
export const deflate = pako && pako.deflate;
export const deflateRaw = pako && pako.deflateRaw;
export const gzip = pako && pako.gzip;
export const ungzip = pako && pako.ungzip;
export const unzip = pako && pako.unzip;
''';

  static const String _json5StubSource = '''
const JSON5 = globalThis.JSON5;
export default JSON5;
export const parse = JSON5 && JSON5.parse;
export const stringify = JSON5 && JSON5.stringify;
''';

  final _presetBytecodes = <String, Uint8List?>{};

  Uint8List _presetBytecode(String kind) {
    final cached = _presetBytecodes[kind];
    if (cached != null) return cached;
    final compiled = _engine.compileModule(
        kind == 'pako' ? _pakoStubSource : _json5StubSource,
        fileName: '__preset_$kind.js');
    _presetBytecodes[kind] = compiled;
    return compiled;
  }

  /// 预编译空模块。对应原版 `compileModule(EMPTY_MODULE_CODE, "empty.js")`。
  void prepare() {
    _emptyBytecode ??=
        _engine.compileModule(_emptyModuleCode, fileName: 'empty.js');
  }

  @override
  Uint8List? getModuleBytecode(String moduleName) {
    if (moduleName.contains('pako')) return _presetBytecode('pako');
    if (moduleName.contains('json5')) return _presetBytecode('json5');
    final cached = _modules.loadBytecode(moduleName);
    if (cached != null) return cached;

    final content = _modules.loadSync(moduleName);
    if (isInvalidModuleContent(content)) {
      if (moduleName.startsWith('assets://')) {
        logger?.call('catLib 库缺失，返回空模块: $moduleName（'
            '请在「插件中心 → 市场」安装 catlib 库包，'
            '或把库文件放到 sdcard/dsplayer/catLib/）');
      } else {
        logger?.call('模块缺失，返回空模块: $moduleName');
      }
      return _emptyBytecode;
    }
    final source = _prepareModuleSource(content!, moduleName);
    try {
      if (source.startsWith('//DRPY')) {
        return decodeDrpyBytecode(source);
      }
      if (source.startsWith('//bb')) {
        return decodeBbBytecode(source);
      }
      final compiled = _engine.compileModule(source, fileName: moduleName);
      // 编译缓存全量落盘（.bb 键带 so 版本指纹，见 ModuleSource 实现）：
      // dr2 适配树 ~210KB 每次冷启动全量编译是切源冷启动的主要 CPU 开销
      // （docs/plugin/DR2-OPT-DESIGN.md W7）
      _modules.saveBytecode(moduleName, compiled);
      return compiled;
    } catch (e) {
      logger?.call('模块编译失败 $moduleName: $e');
      return _emptyBytecode;
    }
  }

  @override
  String? getModuleSource(String moduleName) {
    if (moduleName.contains('pako')) return _pakoStubSource;
    if (moduleName.contains('json5')) return _json5StubSource;
    // 引擎应优先走 getModuleBytecode；这里只兜底返回纯源码模块，
    // //bb 与 //DRPY 前缀的内容对源码加载器无意义。
    final content = _modules.loadSync(moduleName);
    if (isInvalidModuleContent(content)) return null;
    if (content!.startsWith('//bb') || content.startsWith('//DRPY')) {
      return null;
    }
    return content;
  }

  /// 编译前的源码预处理，对齐原版 `getModuleBytecode` 的替换行为：
  /// `__JS_SPIDER__` → `globalThis.__JS_SPIDER__`，
  /// 让模板里 `__JS_SPIDER__ = ...` 的赋值挂到全局对象上。
  String _prepareModuleSource(String content, String moduleName) {
    if (content.contains('__JS_SPIDER__')) {
      return content.replaceAll('__JS_SPIDER__', 'globalThis.__JS_SPIDER__');
    }
    return content;
  }

  @override
  String normalizeName(String moduleBaseName, String moduleName) {
    // assets:// 先于相对解析：cat 生态库导入协议（resolveAssetModule 文档）
    final asset = resolveAssetModule(moduleName, assetLibDirs);
    if (asset != null) return asset;
    if (moduleName.startsWith('http://') || moduleName.startsWith('https://')) {
      return moduleName;
    }
    // 其余协议说明符（assets:// 未命中 catLib、file://、data:…）原样返回：
    // 绝对引用禁止拼 base（拼接产物是无效 URL，见 isProtocolModuleSpec）；
    // 保留协议名让下游「模块缺失/找不到导出」报错自带定位信息
    if (isProtocolModuleSpec(moduleName)) {
      hintMissingAssetModule(moduleName, logger, assetLibDirs);
      return moduleName;
    }
    if (moduleName.startsWith('/')) return moduleName;
    final base = moduleBaseName;
    final idx = base.lastIndexOf('/');
    if (idx < 0) return moduleName;
    return '${base.substring(0, idx + 1)}$moduleName';
  }
}

/// JS 爬虫。
///
/// 对应原版 `util/js/JsSpider.java`。**必须在创建 [JsEngine] 的那个
/// isolate 里使用**，且方法都是同步的——因为 JS 侧大量依赖同步 HTTP。
/// UI 侧请通过 isolate 封装（见 `spider_runner.dart`）间接调用，
/// 否则同步请求会卡死界面。
class JsSpider implements Spider {
  JsSpider({
    required String siteKey,
    required this.api,
    required JsEngine engine,
    required ModuleSource modules,
    required JsHostApi host,
    this.logger,
    this.assetLibDirs = const [],
  })  : siteKey = siteKey,
        key = 'J${safeIdent(siteKey)}',
        _engine = engine,
        _modules = modules,
        _host = host;

  @override
  final String siteKey;

  /// 全局对象上挂载 spider 时用的名字。
  /// 原版是 `"J" + MD5(siteKey)`，这里省去 md5——每个爬虫一个独立引擎，
  /// 名字只需要保证唯一。**必须清洗成合法 JS 标识符**：key 会被拼进
  /// `globalThis.$key` 脚本（root 模板/包装器），dr2 配置的 key 常带
  /// `[官]`/`.` 等符号（如 `drpy2_百忙无果[官]`），`[` 直接变成员访问
  /// 运算导致属性永远挂不上（中文标识符本身合法，实测无碍）。
  final String key;

  /// siteKey → 合法 JS 标识符：非 `[A-Za-z0-9_$]` 一律替换为 `_`。
  /// J 前缀保证首字符合法，无需处理数字开头。
  static String safeIdent(String s) =>
      s.replaceAll(RegExp(r'[^A-Za-z0-9_$]'), '_');

  /// 引擎中毒标记：栈溢出等不可恢复错误后，异常文本携带此标记，
  /// pool 层识别后强杀 worker 重建
  static const poisonMarker = '__sp_poison__';

  /// 爬虫地址。
  final String api;

  final JsEngine _engine;
  final ModuleSource _modules;
  final JsHostApi _host;
  final void Function(String message)? logger;

  /// `assets://` 库目录候选（module loader 与 bundle 拍平两通路共用，
  /// 见 [resolveAssetModule]）。
  final List<String> assetLibDirs;

  /// 是否为 cat 生态源（需要 cat 全局注入 + `init(cfg)` 形态，见
  /// [isCatSource]）。
  bool _cat = false;

  /// cat 源判定（三类信号，2026-10-15 扩展）：
  /// ① `__jsEvalReturn`——drpy 系 cat 直连源工厂（云游[游戏]）；
  /// ② `BaseSpider`——drpy-node cat 生态的类继承约定（`extends BaseSpider`，
  ///    甜圈短剧/哩哩/央央… 6 源实锤）；
  /// ③ `lang: 'cat'`——drpy-node 写入源头的 `@header` 标记（cat 引擎
  ///    配置生成 `lang: 'cat'`，alist 这类「init(cfg) 读 cfg.ext」的
  ///    单文件源全靠它进 cat 分支）。
  /// 漏判的后果各不同：②漏 → 类求值 ReferenceError、主模块导出落空
  /// （「爬虫未在全局对象上导出」）；③漏 → init 收到裸 ext 串而非 cfg，
  /// 源静默空数据（alist 的 drives 恒空实锤）。
  static bool isCatSource(String content) =>
      content.contains('__jsEvalReturn') ||
      content.contains('BaseSpider') ||
      _catLangRe.hasMatch(content);

  static final _catLangRe = RegExp(r"""lang\s*[:=]\s*['"]cat['"]""");

  /// async 方法 Promise 落定的忙等上限。
  static const _callTimeout = Duration(seconds: 30);

  Object? _spiderObject;
  bool _destroyed = false;

  /// 初始化。必须在 [JsHostApi.install] 之后调用。
  void initialize() {
    final loader = TvBoxModuleLoader(_engine, _modules,
        logger: logger, assetLibDirs: assetLibDirs);
    loader.prepare();
    _engine.setModuleLoader(loader);
    _engine.setConsoleSink(logger);
    _host.install();

    final content = _modules.loadSync(api);
    if (isInvalidModuleContent(content)) {
      throw StateError('爬虫内容无效: $api');
    }

    // 对齐新版 Spider.java：主模块从不单独 evaluateModule，统一由
    // root 模板（spider.js）import 后经 loader 的 getModuleBytecode
    // 编译并执行；cat 判定基于主模块源码是否含 `__jsEvalReturn`。
    // loader 内已做 `__JS_SPIDER__` → `globalThis.__JS_SPIDER__` 替换。
    if (content!.startsWith('//bb')) {
      _cat = true;
      _engine.executeBytecode(decodeBbBytecode(content), fileName: '$key.js');
      _evalSpiderRoot('$key.js');
    } else if (_staticImportRe.hasMatch(content)) {
      // 带 import 依赖的源（dr2 的 drpy2.min.js → 依赖树）：两条求值通路
      // - 原生 module：主模块原样 evaluateModule，依赖由 module loader 在
      //   resolve 阶段同步提供——对齐发行版 evaluateModule 语义，改写面
      //   最小；求值根 job 依赖 quickjs-ng 内部调度（_useNativeModule 开关
      //   实验中，卡死由 init 超时兜底）
      // - bundle 拍平：改写成单 script evaluate（同步可靠，已真机验证）
      _cat = isCatSource(content);
      // cat 生态源（import assets:// catLib 依赖树）的依赖不是 drpy2 树，
      // 同样没有 pdfh/pdfa 选择器全局——嗷呜动漫[漫] 真机实锤（2026-10-06）：
      // assets:// 修通后源跑通联网请求，解析时抛 'pdfa' is not defined
      if (_cat) _ensureCatGlobals();
      if (useNativeModuleEval) {
        _installSpiderByNativeModule(content);
      } else {
        _installSpiderByBundle(content);
      }
    } else {
      _cat = isCatSource(content);
      // cat 直连源（单文件、无 import 依赖树）没有 drpy2.min.js 引擎自带
      // 的 pdfh/pdfa 等选择器全局——源联网请求成功却在解析时抛
      // 'pdfa' is not defined，被包装器吞成空列表 → 分类页整页空白
      // （云游[游戏].js 真机实锤 2026-09-26）。
      if (_cat) _ensureCatGlobals();
      _evalSpiderRoot(api);
    }

    _spiderObject ??= _engine.getGlobalProperty(key);
    if (_spiderObject == null) {
      throw StateError('爬虫未在全局对象上导出 $key');
    }
  }

  /// cat 源全局注入（哨兵幂等）：CSS 选择器四件套（pdfh/pdfa/pd/pdfl，
  /// 见 cat_selector_globals.dart）+ drpy-node cat 运行时面（BaseSpider/
  /// fetch/log/print/md5X，见 cat_runtime_globals.dart）+ drpy-node
  /// catvod.js 的 env polyfill 同款（getProxyUrl/getProxy/_ENV，host 的
  /// getProxy 已是函数）。
  /// 单文件直连源与带 import 的 cat 生态源（依赖树是 catLib 非 drpy2）
  /// 都不经 drpy2.min.js，缺这几段——initialize 的三个分支共用。
  void _ensureCatGlobals() {
    if (_engine.getGlobalProperty('__cat_selectors_ready') != null) return;
    _engine.evaluate(kCatSelectorGlobalsScript, fileName: 'cat_globals.js');
    _engine.evaluate(kCatRuntimeGlobalsScript,
        fileName: 'cat_runtime_globals.js');
    _engine.evaluate(
      'if (typeof globalThis.getProxy === \'function\') {'
      ' globalThis.getProxyUrl = globalThis.getProxy; }\n'
      'globalThis._ENV = globalThis._ENV || {};',
      fileName: 'cat_env.js',
    );
  }

  /// cat 源 ext 预处理（对齐 drpy-node `libs/catvod.js` init 的 ext 处理）：
  /// ① drpy-node 生成配置时对 alias 形态 ext 做 gzip+base64（`H4sI` 前缀，
  ///    与 TVBox ext 压缩惯例同源）→ 解压回原文（drpy2.min.js 的
  ///    `if (/^H4sI/.test(ext))` 同款标记判定）；
  /// ② 解压后 `../json/<file>` 是该服务 json 静态目录的相对路径
  ///    （catvod.js `urljoin(env.jsonUrl, ext.slice(8))`，jsonUrl =
  ///    `<服务根>/json/`；drpy-node 的 `/json/` 是公开静态前缀）——api 为
  ///    http 时拼成完整 URL（源内 `ext.startsWith('http')` 直接拉取，
  ///    alist 的 drives 配置即此形态）。
  /// 其余形态（http URL / JSON 文本 / 空串）原样返回。
  static String decodeCatExt(String ext, String api) {
    var e = ext;
    if (e.startsWith('H4sI')) {
      try {
        e = utf8.decode(gzip.decode(base64UrlSafeToBytes(e)));
      } catch (_) {
        // 解压失败按原文（源侧报错可见，不静默吞）
      }
    }
    if (e.startsWith('../json') && api.startsWith('http')) {
      final origin = Uri.tryParse(api)?.origin ?? '';
      if (origin.isNotEmpty) {
        e = '$origin/json/${e.substring('../json/'.length)}';
      }
    }
    return e;
  }

  /// 静态具名 import 语句：`import {a as b, c} from "..."`（min 产物形态）；
  /// group(1)=导入绑定名列表，group(2)=模块说明符
  static final _staticImportRe =
      RegExp(r'''import\s*\{([^}]*)\}\s*from\s*['"]([^'"]+)['"];?''');
  /// default import：`import X from "spec"`；group(1)=绑定名
  static final _defaultImportRe =
      RegExp(r'''import\s+([^\s'{]+)\s+from\s*['"]([^'"]+)['"];?''');
  /// side-effect import：`import "spec"`；group(1)=模块说明符。
  /// 必须最后替换，避免吃掉前两者的前缀。
  static final _sideImportRe = RegExp(r'''import\s*['"]([^'"]+)['"];?''');

  /// 已处理依赖（resolved url 集合，防重复内联与循环求值）
  final _evaluatedDeps = <String>{};

  /// 解析 import 说明符到确定的模块地址（http 用 Uri 相对解析；
  /// 本地路径按同目录拼接，与 _CacheModuleSource._resolve 同语义）。
  String _resolveDep(String spec) {
    final asset = resolveAssetModule(spec, assetLibDirs);
    if (asset != null) return asset;
    if (spec.startsWith('http://') || spec.startsWith('https://')) return spec;
    // 协议说明符禁止拼 base（同 TvBoxModuleLoader.normalizeName）
    if (isProtocolModuleSpec(spec)) {
      hintMissingAssetModule(spec, logger, assetLibDirs);
      return spec;
    }
    if (spec.startsWith('/')) return spec;
    final dir = File(api).parent.path;
    final clean = spec.replaceAll('./', '/');
    return '$dir${clean.startsWith('/') ? '' : '/'}$clean';
  }

  /// 生成依赖加载表达式 `globalThis.__sp_load(key, factory)`。
  ///
  /// factory 惰性执行：依赖源码（递归拍平其自身 import）包进函数体隔离
  /// 顶层作用域——多模块直拼会撞名并无限递归（真机实锤 urljoin 重复
  /// 定义 / Stack Overflow）；`export default X` → `__sp_default = X`，
  /// named 导出收进返回的导出对象；key 相同的模块只求值一次。
  String _depLoadExpr(String spec) {
    final resolved = _resolveDep(spec);
    // pako/JSON5：worker 预置全局的桩（bundle 通路不经 module loader）。
    // 包装出 default 键以兼容 `import X from 'pako'` 展开。
    if (resolved.contains('pako') || resolved.contains('json5')) {
      final g = resolved.contains('json5') ? 'JSON5' : 'pako';
      return '(function(m){return m && typeof m === "object" ? '
          'Object.assign({"default": m}, m) : m})(globalThis.$g)';
    }
    final key = jsonEncode(resolved);
    if (_evaluatedDeps.contains(resolved)) {
      return 'globalThis.__sp_load($key)';
    }
    _evaluatedDeps.add(resolved);
    final src = _modules.loadSync(resolved);
    if (isInvalidModuleContent(src)) {
      throw StateError('[qjs] 依赖模块加载失败: $resolved');
    }
    var s = src!.contains('__JS_SPIDER__')
        ? src.replaceAll('__JS_SPIDER__', 'globalThis.__JS_SPIDER__')
        : src;
    // 递归拍平依赖自身的 import
    s = s.replaceAllMapped(_defaultImportRe, (m) {
      return 'const ${m.group(1)!} = ${_depLoadExpr(m.group(2)!)}["default"];';
    });
    s = s.replaceAllMapped(_staticImportRe, (m) {
      return 'const {${m.group(1)!}} = ${_depLoadExpr(m.group(2)!)};';
    });
    s = s.replaceAllMapped(_sideImportRe, (m) {
      return '${_depLoadExpr(m.group(1)!)};';
    });
    // 收集 named 导出对（导出名, 局部名）并剥 export 前缀
    final exports = <List<String>>[];
    s = s.replaceAllMapped(
        RegExp(r'export\s+(const|let|var)\s+([A-Za-z_$][\w$]*)'), (m) {
      exports.add([m.group(2)!, m.group(2)!]);
      return '${m.group(1)} ${m.group(2)}';
    });
    final named = RegExp(r'export\s*\{([^}]*)\}').firstMatch(s);
    if (named != null) {
      for (final p in named.group(1)!.split(',')) {
        final parts = p.split(RegExp(r'\s+as\s+'));
        final local = parts[0].trim();
        final exported = (parts.length == 2 ? parts[1] : parts[0]).trim();
        exports.add([exported, local]);
      }
      s = s.replaceFirst(named.group(0)!, ';');
    }
    s = s.replaceFirst(
        RegExp(r'export\s+default\s*'), 'var __sp_default =');
    final ret = StringBuffer('var __sp_exp = {};\n');
    for (final e in exports) {
      ret.writeln('__sp_exp[${jsonEncode(e[0])}] = ${e[1]};');
    }
    ret.writeln(
        'if (typeof __sp_default !== "undefined") __sp_exp["default"] = __sp_default;');
    ret.writeln('return __sp_exp;');
    return 'globalThis.__sp_load($key, function(){\n$s\n$ret\n})';
  }

  /// 原生 module 求值通路开关（实验）：true = 主模块原样 evaluateModule
  /// （对齐发行版 evaluateModule 语义）；false = bundle 拍平（已真机验证）。
  static bool useNativeModuleEval = true;




  /// 原生 module 通路：主模块源码原样（import 交给 module loader 在
  /// resolve 阶段同步提供），仅把 `export default X` 改写为全局赋值
  /// （namespace 导出绑定不可枚举，Dart 侧无法枚举读取），末尾统一把
  /// cat 工厂/default 收集到 __sp_export。
  void _installSpiderByNativeModule(String content) {
    var src = content.contains('__JS_SPIDER__')
        ? content.replaceAll('__JS_SPIDER__', 'globalThis.__JS_SPIDER__')
        : content;
    src = src.replaceFirst(
        RegExp(r'export\s+default\s*'), 'globalThis.__sp_export =');
    src += "\n;globalThis.__sp_export = "
        "(typeof __jsEvalReturn === 'function') ? __jsEvalReturn() : "
        "(typeof globalThis.__sp_export !== 'undefined' "
        "? globalThis.__sp_export : null);\n";
    _engine.evaluateModule(src, fileName: api);
    _engine.executePendingJobs();
    final spiderObj = _engine.getGlobalProperty('__sp_export');
    if (spiderObj == null) {
      throw StateError('[qjs] 主模块无可用导出（__sp_export 未挂载）');
    }
    _engine.setGlobalProperty(key, spiderObj);
    _spiderObject = spiderObj;
    _engine.evaluate(_wrapperScript(), fileName: 'spider_wrap.js');
  }

  /// 把 import 依赖树拍平成 script 并求值（本注释即设计说明）。
  ///
  /// 动机：quickjs-ng 对「含 import 依赖的 module 求值」不可靠——依赖
  /// 顶层执行完成而求值根 job 被静默丢弃，或直接求值主模块时引擎永久
  /// 等待（dr2 在线源两台真机实锤）；单文件 module（央视频）正常，故
  /// 仅对含 import 的源走本路径，且全程用 script evaluate（同步可靠）。
  ///
  /// 改写规则（drpy 生态产物形态，超出即抛错不硬猜）：
  /// - `import X from "spec"` → `const X = __sp_load(K)["default"]`
  /// - `import {a as b} from "spec"` → `const {a: b} = __sp_load(K)`
  /// - `import "spec"` → `__sp_load(K);`（副作用）
  /// - 主模块 `export default X` → `globalThis.__sp_export = X`
  /// - 老猫源（顶层 `__jsEvalReturn` 工厂）优先于 default，语义对齐原 root 模板
  void _installSpiderByBundle(String content) {
    var main = content.contains('__JS_SPIDER__')
        ? content.replaceAll('__JS_SPIDER__', 'globalThis.__JS_SPIDER__')
        : content;
    main = main.replaceAllMapped(_defaultImportRe, (m) {
      return 'const ${m.group(1)!} = ${_depLoadExpr(m.group(2)!)}["default"];';
    });
    main = main.replaceAllMapped(_staticImportRe, (m) {
      return 'const {${m.group(1)!}} = ${_depLoadExpr(m.group(2)!)};';
    });
    main = main.replaceAllMapped(_sideImportRe, (m) {
      return '${_depLoadExpr(m.group(1)!)};';
    });
    main = main.replaceFirst(
        RegExp(r'export\s+default\s*'), 'globalThis.__sp_export =');
    // cat 工厂源优先（与原 root 模板顺序一致），default 兜底
    main += "\n;globalThis.__sp_export = "
        "(typeof __jsEvalReturn === 'function') ? __jsEvalReturn() : "
        "(typeof globalThis.__sp_export !== 'undefined' "
        "? globalThis.__sp_export : null);\n";
    _engine.evaluate(_spLoaderBootstrap, fileName: 'sp_loader.js');
    _engine.evaluate(main, fileName: '$key.bundle.js');

    final spiderObj = _engine.getGlobalProperty('__sp_export');
    if (spiderObj == null) {
      throw StateError('[qjs] 主模块无可用导出（__sp_export 未挂载）');
    }
    _engine.setGlobalProperty(key, spiderObj);
    _spiderObject = spiderObj;
    _engine.evaluate(_wrapperScript(), fileName: 'spider_wrap.js');
  }

  /// __sp_load 模块注册表：key 相同的 factory 只执行一次（惰性 + 缓存）
  static const String _spLoaderBootstrap = r'''
globalThis.__sp_mods = globalThis.__sp_mods || {};
globalThis.__sp_load = globalThis.__sp_load || function(key, factory) {
    var m = globalThis.__sp_mods;
    if (!(key in m)) m[key] = factory ? factory() : undefined;
    return m[key];
};
''';

  /// __w_ 方法包装器：async 方法返回 Promise，引擎 FFI 拿不到落定值，
  /// 包装器把结果写到全局 `__rd`/`__rv` 供 [_call] 忙等轮询
  /// （与 _spiderStringCode 尾段同语义）。
  String _wrapperScript() => 'var __sp = globalThis.$key;\n'
      'if (!__sp) throw new Error(\'[qjs-wrap] spider 未挂载\');\n'
      'for (const __m of [\'init\', \'home\', \'homeVod\', \'category\', \'detail\', \'detailContent\', '
      '\'search\', \'play\', \'live\', \'action\', \'proxy\', \'proxy2\', \'sniffer\', \'isVideo\']) {\n'
      '    if (typeof __sp[__m] !== \'function\') continue;\n'
      '    globalThis[\'__w_\' + __m] = (...args) => {\n'
      '        globalThis.__rd = 0;\n'
      '        globalThis.__rv = null;\n'
      '        try {\n'
      '            Promise.resolve(__sp[__m](...args)).then(v => {\n'
      '                globalThis.__rv = (typeof v === \'string\') ? v : JSON.stringify(v);\n'
      '                globalThis.__rd = 1;\n'
      '            }).catch(e => {\n'
      '                console.error("[sp-wrap] " + __m + " failed: " + (e && (e.stack || e.message) || e));\n'
      '                globalThis.__rv = null;\n'
      '                globalThis.__rd = 1;\n'
      '            });\n'
      '        } catch (e) {\n'
      '            console.error("[sp-wrap] " + __m + " failed: " + (e && (e.stack || e.message) || e));\n'
      '            globalThis.__rv = null;\n'
      '            globalThis.__rd = 1;\n'
      '        }\n'
      '    };\n'
      '}\n';

  /// 对齐新版 `js/lib/spider.js` 模板：优先命名导出 `__jsEvalReturn`，
  /// 否则取 default。`is_cat` 标记与 `globalThis.req` 注入新版均不再做，
  /// `req`/`http` 由 JsHostApi 注入到全局。
  void _evalSpiderRoot(String moduleName) {
    _engine.evaluateModule(_spiderStringCode(moduleName),
        fileName: 'tv_box_root.js');
  }

  String _spiderStringCode(String moduleName) =>
      "import * as spider from '$moduleName'\n"
      '\n'
      'if (!globalThis.__JS_SPIDER__) {\n'
      '    if (spider.__jsEvalReturn) {\n'
      '        globalThis.__JS_SPIDER__ = spider.__jsEvalReturn()\n'
      '    } else if (spider.default) {\n'
      '        globalThis.__JS_SPIDER__ = typeof spider.default === \'function\' '
      '? spider.default() : spider.default\n'
      '    } else if (typeof spider.init === \'function\' || '
      'typeof spider.home === \'function\') {\n'
      '        globalThis.__JS_SPIDER__ = spider\n'
      '    }\n'
      '}\n'
      'globalThis.$key = globalThis.__JS_SPIDER__;\n'
      // cat 源的 home/detail 等方法多为 async（返回 Promise）——引擎 FFI 拿
      // 不到 Promise 落定值，这里为每个方法生成同步包装：调用原方法，
      // Promise 落定后把结果（字符串原样/对象 JSON 化）写到全局 __rd/__rv，
      // Dart 侧轮询取回（与宿主同步 HTTP 的忙等同思路，so 黑盒无法提供
      // promise API）。ponytail: setTimeout 驱动的源在此模型下不可用（原版
      // 单线程执行器同样限制），后续需要再升级引擎桥。
      'const __sp = globalThis.$key;\n'
      'for (const __m of [\'init\', \'home\', \'homeVod\', \'category\', \'detail\', \'detailContent\', '
      '\'search\', \'play\', \'live\', \'action\', \'proxy\', \'proxy2\', \'sniffer\', \'isVideo\']) {\n'
      '    if (typeof __sp[__m] !== \'function\') continue;\n'
      '    globalThis[\'__w_\' + __m] = (...args) => {\n'
      '        globalThis.__rd = 0;\n'
      '        globalThis.__rv = null;\n'
      '        try {\n'
      '            Promise.resolve(__sp[__m](...args)).then(v => {\n'
      '                globalThis.__rv = (typeof v === \'string\') ? v : JSON.stringify(v);\n'
      '                globalThis.__rd = 1;\n'
      '            }).catch(e => {\n'
      '                console.error("[sp-wrap] " + __m + " failed: " + (e && (e.stack || e.message) || e));\n'
      '                globalThis.__rv = null;\n'
      '                globalThis.__rd = 1;\n'
      '            });\n'
      '        } catch (e) {\n'
      '            console.error("[sp-wrap] " + __m + " failed: " + (e && (e.stack || e.message) || e));\n'
      '            globalThis.__rv = null;\n'
      '            globalThis.__rd = 1;\n'
      '        }\n'
      '    };\n'
      '}\n';

  /// 调用 spider 方法（经 JS 同步包装），返回落定结果。
  ///
  /// async 方法返回 Promise，引擎 FFI 拿不到落定值——包装器把结果写到
  /// 全局 `__rd`/`__rv`，这里循环排空微任务 + 忙等轮询直到落定（超时
  /// [_callTimeout] 放弃）。纯同步返回值的方法包装器同样兼容
  /// （Promise.resolve 直通）。
  Object? _call(String func, List<Object?> args) {
    if (_destroyed || _spiderObject == null) return null;
    var poisoned = false;
    Object? result;
    try {
      // 包装器挂在 globalThis（非 spider 对象上），须从全局取函数句柄
      final wfn = _engine.getGlobalProperty('__w_$func');
      if (wfn != null) {
        _engine.callFunction(wfn, args);
        final deadline = DateTime.now().add(_callTimeout);
        while (_engine.getGlobalProperty('__rd') != 1) {
          _engine.executePendingJobs();
          if (_engine.getGlobalProperty('__rd') == 1) break;
          if (DateTime.now().isAfter(deadline)) {
            logger?.call('调用 $func 等待 Promise 落定超时');
            return null;
          }
          sleep(const Duration(milliseconds: 2));
        }
        result = _engine.getGlobalProperty('__rv');
      } else {
        // 无包装器（原行为）：同步调用
        final fn = _property(func);
        if (fn == null) return null;
        result = _engine.callFunction(fn, args);
      }
    } catch (e) {
      logger?.call('调用 $func 失败: $e');
      // JS 栈溢出后引擎状态不可靠（继续重入会 SIGABRT，真机多源切换闪退
      // 实锤）——标记中毒，让 pool 层强杀重建，不再带病运行
      if (e.toString().contains('stack overflow')) {
        poisoned = true;
      }
      return null;
    }
    // !!! 中毒抛出必须放在 finally 之外：Dart 异常传播（unwind）中执行
    // finally 的 executePendingJobs 会驱动 job 里的 JS 再进宿主回调，
    // 触发 SIGABRT「Cannot invoke native callback while unwind error
    // propagates」（真机 stack overflow 源闪退实锤）
    if (poisoned) {
      throw StateError('$poisonMarker stack overflow');
    }
    _engine.executePendingJobs();
    return result;
  }

  Object? _property(String name) {
    final obj = _spiderObject;
    if (obj is Map) return obj[name];
    return null;
  }

  // ---------- Spider ----------

  @override
  void init(String extend) {
    if (_cat) {
      // ext 预处理见 [decodeCatExt]（gzip 串解压 + `../json` 拼服务地址）
      final catExt = decodeCatExt(extend, api);
      final cfg = <String, Object?>{
        'stype': 3,
        'skey': siteKey,
        // drpy-node catvod.js 同款三键（cat 源 init(cfg) 常读取 sourceKey）
        'sourceKey': siteKey,
        'ext': _looksLikeJson(catExt) ? _engine.parseJson(catExt) : catExt,
      };
      _call('init', [cfg]);
    } else {
      _call('init', [
        _looksLikeJson(extend) ? _engine.parseJson(extend) : extend,
      ]);
    }
  }

  @override
  String homeContent(bool filter) => _asString(_call('home', [filter]));

  @override
  String homeVideoContent() => _asString(_call('homeVod', const []));

  @override
  String categoryContent(
    String tid,
    String pg,
    bool filter,
    Map<String, String> extend,
  ) =>
      _asString(_call('category', [tid, pg, filter, extend]));

  @override
  String detailContent(List<String> ids) {
    // tvbox 形态猫源实现 detailContent(ids 数组)，ds/cat 形态只有
    // detail(单 id)——drpy-node catvod.js 同款分流（2026-09-26 对齐）
    if (_property('detailContent') != null) {
      return _asString(_call('detailContent', [ids]));
    }
    return _asString(_call('detail', [ids.isNotEmpty ? ids.first : '']));
  }

  @override
  String searchContent(String key, bool quick, [String? pg]) =>
      _asString(_call('search', [key, quick, pg ?? 1]));

  @override
  String playerContent(String flag, String id, List<String> vipFlags) =>
      _asString(_call('play', [flag, id, vipFlags]));

  @override
  String liveContent(String url) => _asString(_call('live', [url]));

  @override
  bool isVideoFormat(String url) =>
      _call('isVideo', [url]).toString() == 'true';

  @override
  bool manualVideoCheck() => _call('sniffer', const []).toString() == 'true';

  @override
  String? action(String action) {
    // drpy-node catvod.js 传 action(action, value) 双参；value 恒空串
    final r = _call('action', [action, '']);
    return r?.toString();
  }

  /// 对齐原版 `proxyLocal`：按 `params['from']` 分流。
  ///
  /// - `catvod`（proxy2 协议）：url 按 `/` 切成数组、header 单独解析，
  ///   调 JS `proxy(array, json)`，返回 JSON 字符串按
  ///   `{code, buffer, content, headers}` 解析为
  ///   `[code, contentType, stream]` 三元组；
  /// - 其它（proxy1 协议）：直接把 params 传给 JS `proxy(obj)`，
  ///   结果支持 List（[code, type, content, headers?, base64?]）
  ///   与 List 字节流两种形态。
  @override
  Object? proxyLocal(Map<String, String> params) {
    if (params['from'] == 'catvod') {
      return _proxy2(params);
    }
    return _proxy1(params);
  }

  /// catvod 协议（对应原版 proxy2）。
  Object? _proxy2(Map<String, String> params) {
    final urlParts = (params['url'] ?? '').split('/');
    final headerJson = params['header'] ?? '';
    final header = headerJson.isEmpty
        ? <String, Object?>{}
        : () {
            try {
              return _engine.parseJson(headerJson) ?? <String, Object?>{};
            } catch (_) {
              return <String, Object?>{};
            }
          }();
    final r = _call('proxy2', [
      urlParts,
      {'header': header},
    ]);
    Map<String, Object?> res;
    if (r is Map) {
      res = r.cast<String, Object?>();
    } else if (r is String && r.isNotEmpty) {
      try {
        res =
            (_engine.parseJson(r) as Map?)?.cast<String, Object?>() ?? const {};
      } catch (_) {
        return null;
      }
    } else {
      return null;
    }
    final code = (res['code'] as num?)?.toInt() ?? 200;
    final buffer = (res['buffer'] as num?)?.toInt() ?? 0;
    final content = res['content']?.toString() ?? '';
    final headers = res['headers'];
    String contentType = 'application/octet-stream';
    if (headers is Map) {
      for (final k in const ['Content-Type', 'content-type']) {
        final v = headers[k];
        if (v != null) {
          contentType = v.toString();
          break;
        }
      }
    }
    final body = buffer == 2
        ? base64Decode(content)
        : Uint8List.fromList(content.codeUnits);
    return [code, contentType, body, headers];
  }

  /// 通用协议（对应原版 proxy1）。
  Object? _proxy1(Map<String, String> params) {
    var r = _call('proxy', [params]);
    // 经 JS 包装后结果为 JSON 字符串，还原回结构
    if (r is String && r.isNotEmpty) {
      try {
        r = _engine.parseJson(r);
      } catch (_) {}
    }
    if (r is List) {
      // [status, contentType, stream, headers?, toBytes?]；
      // stream 为 List 时是 JSArray 传来的逐字节数组，转 Uint8List。
      if (r.length > 2 && r[2] is List && r[2] is! Uint8List) {
        final bytes = (r[2] as List)
            .map((e) => (e is num ? e.toInt() : 0) & 0xff)
            .toList(growable: false);
        return [
          r[0],
          r[1],
          Uint8List.fromList(bytes),
          ...r.skip(3),
        ];
      }
      // toBytes=1（drpy-node 语义，docs/infra/LOCAL-PROXY-MCP-DESIGN.md §4.2）：
      // stream 为 base64 文本（可带 dataURL 前缀）→ 解码为字节。
      // 央视频分片即此形态（内容不解码会被当文本写回，播放器拿到乱码）。
      if (r.length > 4 && r[4] == 1 && r[2] is String) {
        final b64 = (r[2] as String).replaceAll(RegExp(r'\s'), '');
        final payload =
            b64.contains('base64,') ? b64.split('base64,').last : b64;
        return [
          r[0],
          r[1],
          base64UrlSafeToBytes(payload),
          ...r.skip(3),
        ];
      }
      return r;
    }
    if (r is Map) {
      return [
        r[0] ?? r['code'],
        r[1] ?? r['type'],
        r[2] ?? r['content'],
        r[3] ?? r['headers'],
      ];
    }
    return null;
  }

  @override
  void destroy() {
    if (_destroyed) return;
    _destroyed = true;
    // 兜底：若 JS 侧还有带 tag 的同步请求阻塞在 execute 的忙等里
    //（极罕见，但销毁时不应等待其超时），按默认 tag 取消使其立即返回。
    _host.http.cancelByTag('js_okhttp_tag');
    _spiderObject = null;
    _engine.dispose();
  }

  static String _asString(Object? v) => v?.toString() ?? '';

  static bool _looksLikeJson(String s) {
    final t = s.trimLeft();
    return t.startsWith('{') || t.startsWith('[');
  }
}

/// 空模块。
///
/// 对应原版 `JsSpider.EMPTY_MODULE_CODE`，导出全部为 undefined，
/// 让依赖缺失的模块仍能完成 import。
const String _emptyModuleCode = 'const empty = null;\n'
    'export default empty;\n'
    'export const JSEncrypt = empty;\n'
    'export const NodeRSA = empty;\n'
    'export const pako = empty;\n'
    'export const JSON5 = empty;\n'
    'export const mb = empty;\n'
    'export const parse = empty;\n'
    'export const stringify = empty;\n'
    'export const inflate = empty;\n'
    'export const deflate = empty;\n'
    'export const gzip = empty;\n'
    'export const ungzip = empty;\n'
    'export const encrypt = empty;\n'
    'export const decrypt = empty;';
