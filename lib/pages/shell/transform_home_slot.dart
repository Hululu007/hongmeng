import 'package:ds_player/pages/ds_home/ds_home_page.dart';
import 'package:ds_player/pages/fanqie/fanqie_home_page.dart';
import 'package:ds_player/services/transform/transform_ui_runtime.dart';
import 'package:material_ui/material_ui.dart';

/// 壳子首页槽位（DS 内核对齐第四段，清单 I2/K2）：首页 tab 的
/// 实际脸由变身界面段决定——homeLayoutKey='ds'（DS 包）时是
/// DS 形态首页，其余（含内置包）是番茄首页。切换走
/// TransformUiRuntime 通知器，变身/恢复内置/账本恢复三路都经
/// 界面网关落到这里；脸自身的构成与数据见 DsHomePage。
class TransformHomeSlot extends StatelessWidget {
  const TransformHomeSlot({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: TransformUiRuntime.homeLayoutKey,
      builder: (context, layout, _) => layout == TransformUiRuntime.homeLayoutDs
          ? const DsHomePage()
          : const FanqieHomePage(),
    );
  }
}
