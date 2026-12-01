import 'dart:io';

import 'package:ds_player/services/binary_plugin/node_fuse_bypass.dart';
import 'package:flutter_test/flutter_test.dart';

/// NodeFuseBypass 参数改写（docs/plugin/PLAYGROUND-DESIGN.md §十二.5/
/// §十二.9）：ESM 双 flag / CJS files 引导器两分支 + 非 sdcard 原样。
/// 桌面测试机经 platformIsAndroid/appSupportDirOverride 注入点驱动真实
/// 文件系统逻辑（临时目录模拟 sdcard 根）。
void main() {
  late Directory tmp;
  late String sdcardRoot; // 带尾分隔符，与生产 /storage/emulated/0/ 同口径

  setUpAll(() {
    NodeFuseBypass.platformIsAndroid = () => true;
  });

  tearDownAll(() {
    NodeFuseBypass.platformIsAndroid = () => Platform.isAndroid;
    NodeFuseBypass.appSupportDirOverride = null;
  });

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('ds_fuse_test');
    sdcardRoot = tmp.path.endsWith('/') ? tmp.path : '${tmp.path}/';
    NodeFuseBypass.appSupportDirOverride = () async => tmp.path;
  });

  tearDown(() async {
    await tmp.delete(recursive: true);
  });

  Future<String> writeFile(String rel, String content) async {
    final f = File('$sdcardRoot$rel');
    await f.parent.create(recursive: true);
    await f.writeAsString(content);
    return f.path;
  }

  test('非 sdcard 入口原样返回且不改原列表', () async {
    final args = ['/data/local/tmp/app.js', '--port', '8080'];
    final out = await NodeFuseBypass.rewriteArgs(args,
        sdcardRoot: sdcardRoot);
    expect(out, equals(args));
    expect(identical(out, args), isFalse);
  });

  test('非 .js/.mjs 后缀的 sdcard 参数不动', () async {
    final p = await writeFile('plain.txt', 'hi');
    final out = await NodeFuseBypass.rewriteArgs(['node', p],
        sdcardRoot: sdcardRoot);
    expect(out[1], p);
  });

  test('ESM 文件（.mjs）注入双 flag 且入口保持', () async {
    final p = await writeFile('svc/index.mjs', 'export default 1;\n');
    final out = await NodeFuseBypass.rewriteArgs(['node', p],
        sdcardRoot: sdcardRoot);
    expect(out[0], '--preserve-symlinks');
    expect(out[1], '--preserve-symlinks-main');
    expect(out.last, p);
  });

  test('ESM 文件（package.json type:module）注入双 flag', () async {
    await writeFile('esmapp/package.json', '{"type":"module"}');
    final p = await writeFile('esmapp/main.js', 'export const x = 1;\n');
    final out = await NodeFuseBypass.rewriteArgs(['node', p],
        sdcardRoot: sdcardRoot);
    expect(out[0], '--preserve-symlinks');
    expect(out[1], '--preserve-symlinks-main');
    expect(out.last, p);
  });

  test('CJS 文件改走 files 引导器（幂等生成）', () async {
    final p = await writeFile('cjsapp/index.js', 'console.log("hello");\n');
    final out1 =
        await NodeFuseBypass.rewriteArgs(['node', p], sdcardRoot: sdcardRoot);
    final out2 =
        await NodeFuseBypass.rewriteArgs(['node', p], sdcardRoot: sdcardRoot);
    final boot = out1[1];
    expect(boot, endsWith('.js'));
    expect(boot, isNot(p)); // 已换引导器
    expect(boot.contains('services/boot/boot_'), isTrue);
    expect(File(boot).existsSync(), isTrue);
    // ENTRY 经 jsonEncode 写入：Windows 反斜杠路径在文件里是 \\ 转义形态
    expect(File(boot).readAsStringSync(),
        contains(p.replaceAll('\\', '\\\\'))); // ENTRY 指向原入口
    expect(out2[1], boot); // 幂等：二次生成同路径
  });

  test('CJS 目录入口归一 main 后走引导器', () async {
    await writeFile('dapp/package.json', '{"main":"main.cjs"}');
    final mainP = await writeFile('dapp/main.cjs', 'require("./lib.js");');
    await writeFile('dapp/lib.js', 'module.exports = 1;');
    final dir = '${sdcardRoot}dapp';
    final out =
        await NodeFuseBypass.rewriteArgs(['node', dir], sdcardRoot: sdcardRoot);
    final boot = out[1];
    expect(boot.contains('services/boot/boot_'), isTrue);
    expect(File(boot).readAsStringSync(),
        contains(mainP.replaceAll('\\', '\\\\')));
  });

  test('已注入过的 args 不重复补 flag', () {
    final args = <String>['--preserve-symlinks', 'x.js'];
    NodeFuseBypass.injectPreserveSymlinks(args);
    expect(args.where((a) => a == '--preserve-symlinks').length, 1);
    // 只缺 main：main 插在 symlinks 之后
    expect(args, ['--preserve-symlinks', '--preserve-symlinks-main', 'x.js']);
  });
}
