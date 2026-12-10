// 多源合映全部文件权限主动提醒批契约测试（规格单四之三 21:25 令）：
// 会话抑制门决策（已授予永不弹、未授予只弹一次、重启可再弹）→
// 权限被拒错误识别（FileSystemException 的 Permission denied /
// errno 13 形态）→ 外路挂载路径判定（私有副本不触发、外路触发、
// 前缀陷阱不误判）。三组均为纯逻辑，弹窗与原生跳转不在本机验
// （无工具链，见 REPORT_ALLFILES.md 未验清单）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/actress/all_files_access_gate.dart';

void main() {
  group('AllFilesAccessGate 会话抑制门', () {
    test('已授予恒 proceed 且不置位', () {
      final gate = AllFilesAccessGate();
      expect(
        gate.decide(granted: true),
        AllFilesAccessAction.proceed,
      );
      expect(
        gate.decide(granted: true),
        AllFilesAccessAction.proceed,
      );
      expect(gate.shownThisSession, isFalse);
    });

    test('未授予首次 showPrompt 并置位', () {
      final gate = AllFilesAccessGate();
      expect(
        gate.decide(granted: false),
        AllFilesAccessAction.showPrompt,
      );
      expect(gate.shownThisSession, isTrue);
    });

    test('未授予第二次起 proceedSuppressed（同一次使用不反复弹）', () {
      final gate = AllFilesAccessGate();
      gate.decide(granted: false);
      expect(
        gate.decide(granted: false),
        AllFilesAccessAction.proceedSuppressed,
      );
      expect(
        gate.decide(granted: false),
        AllFilesAccessAction.proceedSuppressed,
      );
    });

    test('弹过之后授予再查恒 proceed（已授予永不弹）', () {
      final gate = AllFilesAccessGate();
      gate.decide(granted: false);
      expect(
        gate.decide(granted: true),
        AllFilesAccessAction.proceed,
      );
    });

    test('reset 后可再弹（对应重启后可再提醒）', () {
      final gate = AllFilesAccessGate();
      gate.decide(granted: false);
      gate.reset();
      expect(gate.shownThisSession, isFalse);
      expect(
        gate.decide(granted: false),
        AllFilesAccessAction.showPrompt,
      );
    });
  });

  group('isPermissionDeniedError 权限被拒识别', () {
    test('FileSystemException(OS Error: Permission denied, errno 13) 命中', () {
      final e = FileSystemException(
        'Cannot open file',
        '/storage/emulated/0/Download/a.db',
        const OSError('Permission denied', 13),
      );
      expect(isPermissionDeniedError(e), isTrue);
    });

    test('文案含 Permission denied 命中', () {
      expect(isPermissionDeniedError('open failed: Permission denied'), isTrue);
    });

    test('文案含 errno = 13 命中', () {
      expect(isPermissionDeniedError('read failed (errno = 13)'), isTrue);
    });

    test('普通失败不误判', () {
      expect(isPermissionDeniedError(Exception('文件已损坏')), isFalse);
      expect(isPermissionDeniedError('找不到文件'), isFalse);
    });

    test('null 不命中', () {
      expect(isPermissionDeniedError(null), isFalse);
    });
  });

  group('isExternalMountPath 外路挂载判定', () {
    const docs = '/data/user/0/com.duoyuan.heying/app_docs';

    test('私有副本（文档目录内）不是外路', () {
      expect(
        isExternalMountPath('$docs/mounted_dbs/a.db', [docs]),
        isFalse,
      );
    });

    test('共享存储路径是外路', () {
      expect(
        isExternalMountPath('/storage/emulated/0/Download/a.db', [docs]),
        isTrue,
      );
    });

    test('前缀陷阱：/a/bc 不算 /a/b 之内', () {
      expect(isExternalMountPath('/a/bc/x.db', ['/a/b']), isTrue);
      expect(isExternalMountPath('/a/b/x.db', ['/a/b']), isFalse);
    });

    test('多私有根任一命中即非外路', () {
      expect(
        isExternalMountPath('/data/support/lib.db', [docs, '/data/support']),
        isFalse,
      );
      expect(
        isExternalMountPath('/sdcard/lib.db', [docs, '/data/support']),
        isTrue,
      );
    });

    test('Windows 分隔符归一后判定一致', () {
      expect(
        isExternalMountPath(r'C:\docs\mounted\a.db', [r'C:\docs']),
        isFalse,
      );
      expect(
        isExternalMountPath(r'D:\库\a.db', [r'C:\docs']),
        isTrue,
      );
    });
  });
}
