import 'package:ds_player/utils/ds_skin_store.dart';
import 'package:ds_player/utils/theme_utils.dart';

import 'transform_pack.dart';
import 'transform_ui_runtime.dart';

/// 界面段切换失败（中文原因；编排层据此整单回滚）。
class TransformUiException implements Exception {
  TransformUiException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 变身界面段消费口（DS 内核对齐第四段接通，清单 K2/I19/I2）：
/// 把清单界面段的两键落成真运行时状态——homeLayoutKey 选首页
/// 脸（TransformUiRuntime 通知壳子换脸）、themeKey 选皮肤
/// （'builtin'＝不带包驱动皮肤；'skin:<id>'＝应用该 .dsskin）。
/// 未登记的键一律中文拒绝且零副作用（先全量校验、后落字）。
abstract class TransformUiGateway {
  Future<void> applyUi(TransformPackManifest pack);
}

/// 皮肤端口：网关只认这四件事，生产实现走 DsSkinStore，
/// 契约测试可注入假实现。
abstract class TransformSkinPort {
  bool skinExists(String id);
  void applySkin(String id);
  void restoreDefaultSkin();
  String? get packDrivenSkinId;
  set packDrivenSkinId(String? id);
}

/// 皮肤端口的本壳实现（DsSkinStore 静态账）。
class DsSkinPort implements TransformSkinPort {
  @override
  bool skinExists(String id) => DsSkinStore.skinById(id) != null;

  @override
  void applySkin(String id) => DsSkinStore.applySkin(id);

  @override
  void restoreDefaultSkin() => DsSkinStore.restoreDefault();

  @override
  String? get packDrivenSkinId => DsSkinStore.packDrivenSkinId;

  @override
  set packDrivenSkinId(String? id) => DsSkinStore.packDrivenSkinId = id;
}

/// 本壳界面网关：校验两键 → 落皮肤（含包驱动账）→ 落首页脸；
/// 皮肤真变更后 bumpRevision 驱动整树重取色。
class ShellTransformUiGateway implements TransformUiGateway {
  ShellTransformUiGateway({TransformSkinPort? skinPort})
      : _skinPort = skinPort ?? DsSkinPort();

  final TransformSkinPort _skinPort;

  @override
  Future<void> applyUi(TransformPackManifest pack) async {
    final layout = pack.ui.homeLayoutKey;
    if (!TransformUiRuntime.knownHomeLayoutKeys.contains(layout)) {
      throw TransformUiException(
        '变身包「${pack.name}」的界面布局键「$layout」未登记，无法切换界面',
      );
    }
    final themeKey = pack.ui.themeKey;
    String? wantSkinId;
    if (themeKey == TransformUiRuntime.themeBuiltin) {
      wantSkinId = null;
    } else if (themeKey.startsWith(TransformUiRuntime.themeSkinPrefix)) {
      wantSkinId =
          themeKey.substring(TransformUiRuntime.themeSkinPrefix.length);
      if (wantSkinId.isEmpty || !_skinPort.skinExists(wantSkinId)) {
        throw TransformUiException(
          '变身包「${pack.name}」引用的皮肤「$wantSkinId」未导入，无法切换界面',
        );
      }
    } else {
      throw TransformUiException(
        '变身包「${pack.name}」的主题键「$themeKey」未登记，无法切换界面',
      );
    }
    // 落字（校验已全过）：先皮肤后脸——脸的画布与令牌消费皮肤态。
    if (wantSkinId != null) {
      _skinPort.applySkin(wantSkinId);
      _skinPort.packDrivenSkinId = wantSkinId;
      ThemeUtils.bumpRevision();
    } else if (_skinPort.packDrivenSkinId != null) {
      // 只恢复包带来的皮肤；用户手动选的皮肤（标记为空）不动——
      // restoreDefaultSkin 内部同时清标记
      _skinPort.restoreDefaultSkin();
      ThemeUtils.bumpRevision();
    }
    TransformUiRuntime.homeLayoutKey.value = layout;
  }
}
