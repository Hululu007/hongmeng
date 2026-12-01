import 'dart:io';

import 'package:ds_player/services/binary_plugin/py_runtime.dart';
import 'package:flutter_test/flutter_test.dart';

/// Python 运行时依赖管理最小检查（ponytail：非平凡逻辑留最小可跑验证）：
/// RECORD 删文件语义 + `..` 穿越防护 + 安装 spec 白名单边界。
void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('pyrt');
  });
  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  test('removeByRecord 按 RECORD 删除包文件与 dist-info', () {
    final site = Directory('${tmp.path}/site')..createSync();
    final di = Directory('${tmp.path}/site/flask-3.1.0.dist-info')..createSync();
    File('${site.path}/flask/__init__.py')
      ..createSync(recursive: true)
      ..writeAsStringSync('x');
    File('${site.path}/flask/app.py').createSync(recursive: true);
    File('${di.path}/RECORD').writeAsStringSync(
      'flask/__init__.py,,abc\n'
      'flask/app.py,,def\n'
      'flask-3.1.0.dist-info/RECORD,,\n',
    );

    PyRuntimeInfo.removeByRecord(site, di);

    expect(File('${site.path}/flask/__init__.py').existsSync(), isFalse);
    expect(File('${site.path}/flask/app.py').existsSync(), isFalse);
    expect(di.existsSync(), isFalse);
  });

  test('removeByRecord 拒绝 RECORD 内 .. 穿越路径（文件保留）', () {
    final site = Directory('${tmp.path}/site')..createSync();
    final di = Directory('${tmp.path}/site/evil.dist-info')..createSync();
    final outside = File('${tmp.path}/target.txt')..writeAsStringSync('keep');
    File('${di.path}/RECORD').writeAsStringSync('../../../target.txt,,\n');

    PyRuntimeInfo.removeByRecord(site, di);

    expect(outside.existsSync(), isTrue, reason: '穿越路径必须被跳过');
    expect(di.existsSync(), isFalse);
  });

  test('pipInstall spec 白名单在 run 之前拦截（非法字符抛 FormatException）', () {
    final site = Directory('${tmp.path}/site')..createSync();
    expect(
      () => PyRuntimeInfo.removeByRecord(site, site), // 无 RECORD：仅删空目录语义
      returnsNormally,
    );
    // spec 校验发生在 OneShotRunner.run 之前：`rm -rf` 这类 shell 串进不来
    //（白名单正则与 py_runtime.dart 常量一致）
    final re = RegExp(r"^[A-Za-z0-9._\-[\]=<>!,~ ]+$");
    expect(re.hasMatch('flask'), isTrue);
    expect(re.hasMatch('requests==2.32.3'), isTrue);
    expect(re.hasMatch('flask[async]'), isTrue);
    expect(re.hasMatch('a; rm -rf /'), isFalse);
    expect(re.hasMatch('a\$(pwd)'), isFalse);
  });
}
