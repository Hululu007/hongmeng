import 'dart:convert' show base64Url, jsonEncode, utf8;
import 'dart:io';

import 'package:ds_player/services/binary_plugin/service_model.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:path_provider/path_provider.dart';

/// node 主入口 FUSE 绕行（2026-09-17 实锤，2026-09-30 自 ServiceManager
/// 提取为共享层，行为零变化）：node 主模块解析对 /storage 路径逐段
/// realpathSync（cjs/loader 的 toRealPath），FUSE 视图 /storage/emulated
/// 中间段 lstat = ENOENT → sdcard 上的入口必「静默 exit 1」（stat/open
/// 本身正常，仅 realpath 逐段解析踩坑）。支持文件与目录两种入口形态：
/// 非 ESM 入口自动改走 files 引导器（Module._load hook 直读文件编译，
/// 绕过解析，材料原地不动）；ESM 入口（drpy-node 等纯 ESM 仓库）解析
/// 在 node 内部非公开 fs 通道，无法 hook，改注入 --preserve-symlinks
/// (+ -main) 关闭 symlink 真实化（主入口与依赖图均不再 realpath），
/// 真机实证全链可启。ESM 判定见 [isEsmEntry]（node 语义对齐）。
/// /sdcard 路径形态无效——libuv realpath 解 symlink 后仍回
/// /storage/emulated/0 逐段解析。
///
/// 消费方：ServiceManager（常驻服务，[rewritePlan]）与编程调试的
/// OneShotRunner（按次执行，[rewriteArgs]），行为零差异。
abstract final class NodeFuseBypass {
  /// 平台判定注入点（单测覆盖用；生产恒 Platform.isAndroid，QjsRunnerPool
  /// .injectPluginEnabled 同款模式）
  static bool Function() platformIsAndroid = () => Platform.isAndroid;

  /// appSupport 目录解析注入点（单测覆盖用；null = 生产走 path_provider）
  static Future<String> Function()? appSupportDirOverride;

  /// ServiceLaunchPlan 入口（ServiceManager.start 原调用点签名）：
  /// 就地改写 plan.args。
  static Future<void> rewritePlan(
      ServiceLaunchPlan plan, PlaceholderRoots roots) async {
    if (!platformIsAndroid()) return;
    await _rewriteArgsInPlace(plan.args, roots.sdcard);
  }

  /// 对「参数列表里指向 sdcard 的 .js/.mjs 入口」做绕行改写，返回改写后的
  /// 参数列表（ESM 注双 flag / CJS 生成 files 引导器）。非 sdcard 入口
  /// 原样返回（复制传入列表，不改原列表）。
  static Future<List<String>> rewriteArgs(List<String> args,
      {required String sdcardRoot}) async {
    final out = List.of(args);
    if (!platformIsAndroid()) return out;
    await _rewriteArgsInPlace(out, sdcardRoot);
    return out;
  }

  /// 共享核心：定位 args 中的 sdcard 入口参数并就地改写
  ///（文件 .js/.mjs 与目录两种形态）。
  static Future<void> _rewriteArgsInPlace(
      List<String> args, String sdcardRoot) async {
    var idx = args.indexWhere((t) =>
        t.startsWith(sdcardRoot) &&
        (t.endsWith('.js') || t.endsWith('.mjs')));
    if (idx < 0) {
      // 目录形态入口（node <dir>，drpyS 旧配置即此形态）同样踩 FUSE
      // realpath：ESM 直接注入 flag（入口解析交给 node，不依赖 main 键）；
      // CJS 归一成实际入口文件后走引导器
      idx = args.indexWhere(
          (t) => t.startsWith(sdcardRoot) && Directory(t).existsSync());
      if (idx < 0) return;
      if (await isEsmEntry(args[idx], sdcardRoot)) {
        injectPreserveSymlinks(args);
        return;
      }
      final main = resolveCjsDirEntry(args[idx]);
      if (main == null) return;
      args[idx] = main;
    }
    final entry = args[idx];
    if (await isEsmEntry(entry, sdcardRoot)) {
      injectPreserveSymlinks(args);
      return;
    }
    args[idx] = await ensureBootstrap(entry);
  }

  /// 逐 flag 精确查重后补缺：用户手动填过哪个就不再补哪个（布尔 flag
  /// 重复 node 不报错，但配置双份难排查）；只填其一则只补缺的那个
  static void injectPreserveSymlinks(List<String> args) {
    if (!args.contains('--preserve-symlinks')) {
      args.insert(0, '--preserve-symlinks');
    }
    if (!args.contains('--preserve-symlinks-main')) {
      final i = args.indexOf('--preserve-symlinks');
      args.insert(i < 0 ? 0 : i + 1, '--preserve-symlinks-main');
    }
  }

  /// 入口模块类型判定（node 语义对齐）：.mjs=ESM、.cjs=CJS，其余按入口
  /// 所在包（向上最近 package.json）的 type 字段，无 package.json 时兜底
  /// 脚本头粗判
  static Future<bool> isEsmEntry(String path, String sdcardRoot) async {
    if (path.endsWith('.mjs')) return true;
    if (path.endsWith('.cjs')) return false;
    var dir =
        Directory(path).existsSync() ? path : File(path).parent.path;
    while (dir.startsWith(sdcardRoot)) {
      try {
        final pkg = JsonUtils.parseStrict(
            File('$dir/package.json').readAsStringSync());
        if (pkg is Map) return pkg['type']?.toString() == 'module';
      } catch (_) {
        // package.json 不存在/解析失败：继续向上层目录找，探不到按粗判兜底
      }
      final parent = Directory(dir).parent.path;
      if (parent == dir) break;
      dir = parent;
    }
    return looksLikeEsm(path);
  }

  /// CJS 目录入口 → 实际主模块文件（package.json main 优先，node 缺省
  /// 链 index.js/index.json 兜底；main 键不一定存在）
  static String? resolveCjsDirEntry(String dir) {
    String? main;
    try {
      final pkg = JsonUtils.parseStrict(
          File('$dir/package.json').readAsStringSync());
      if (pkg is Map) main = pkg['main']?.toString();
    } catch (_) {
      // 无 package.json 或解析失败：main 保持 null，落 index.js/index.json 缺省链
    }
    for (final cand in [main, 'index.js', 'index.json']) {
      if (cand == null || cand.isEmpty) continue;
      final f = File('$dir/$cand');
      if (f.existsSync()) return f.path;
    }
    return null;
  }

  /// 脚本头 512 字节是否以 import/export 开头（粗判 ESM，如 drpy-node）
  static Future<bool> looksLikeEsm(String path) async {
    try {
      final bytes = await File(path).readAsBytes();
      final head =
          utf8.decode(bytes.take(512).toList(), allowMalformed: true).trimLeft();
      return head.startsWith('import ') ||
          head.startsWith('import{') ||
          head.startsWith('export ') ||
          head.startsWith('export{');
    } catch (_) {
      return false;
    }
  }

  /// 生成（幂等）FUSE 绕行引导器，返回其路径
  static Future<String> ensureBootstrap(String entryPath) async {
    final support = await (appSupportDirOverride?.call() ??
        getApplicationSupportDirectory().then((d) => d.path));
    final dir = Directory('$support/services/boot')
      ..createSync(recursive: true);
    final key = base64Url.encode(utf8.encode(entryPath)).replaceAll('=', '');
    final f = File('${dir.path}/boot_$key.js');
    if (!f.existsSync()) {
      await f.writeAsString(bootstrapScript(entryPath), flush: true);
    }
    return f.path;
  }

  static String bootstrapScript(String entry) => '''
// auto-generated by DsPlayer ServiceManager (node FUSE stat bypass) -- do not edit
const Module = require('module');
const path = require('path');
const origLoad = Module._load;
const ENTRY = ${jsonEncode(entry)};
process.argv[1] = ENTRY;
Module._load = function (request, parent, isMain) {
  if (typeof request === 'string' && request.startsWith('/storage/') && request.endsWith('.js')) {
    const cached = Module._cache[request];
    if (cached) return cached.exports;
    const m = new Module(request, parent);
    m.filename = request;
    m.paths = Module._nodeModulePaths(path.dirname(request));
    Module._cache[request] = m;
    m.load(request);
    return m.exports;
  }
  return origLoad.apply(this, arguments);
};
require(ENTRY);
''';
}
