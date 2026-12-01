import 'package:ds_player/common/widgets/markdown_style.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/app_background.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 免责声明条款版本：条款实质修订时 +1，已确认用户的已读态自动失效
/// （Pref.disclaimerAckVersion 与本值不等即视为未确认）。
/// v2（2026-10-15）：§9.1 增加匿名使用统计披露（services/media/traffic_stat.dart）。
const int kDisclaimerVersion = 2;

/// 免责声明阅读页（docs/ui/DISCLAIMER-DESIGN.md）。
/// 正文渲染仓库根 [DISCLAIMER.md]（pubspec assets 单一来源，与 GitHub 展示同文件）；
/// 底部「我已阅读并理解」描边胶囊按钮，确认按条款版本记忆（升版自动回到待确认）。
class DisclaimerPage extends StatefulWidget {
  const DisclaimerPage({super.key});

  @override
  State<DisclaimerPage> createState() => _DisclaimerPageState();
}

class _DisclaimerPageState extends State<DisclaimerPage> {
  late bool _acked = Pref.disclaimerAckVersion >= kDisclaimerVersion;
  late final Future<String> _doc = rootBundle.loadString('DISCLAIMER.md');

  @override
  void initState() {
    super.initState();
    UiActions.bindScope('disclaimer', {
      'disclaimer.ack': _ack,
    });
  }

  @override
  void dispose() {
    UiActions.unbindOwner('disclaimer');
    super.dispose();
  }

  void _ack() {
    if (_acked) return;
    Pref.setDisclaimerAckVersion(kDisclaimerVersion);
    if (mounted) setState(() => _acked = true);
    SmartDialog.showToast('感谢确认');
    Get.back();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final mdStyle = dsMarkdownStyle(context);

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: const Text('免责声明'),
      ),
      // 正文是整版裸文本，背景图开启时会直接压图（可读性差）——垫一层
      // 与 profile 菜单卡同款的表面底（玻璃填充 / 普通浅灰），保持可读
      body: ColoredBox(
        color: AppBackground.glassSurface(cs.brightness) ??
            cs.surfaceContainerLow,
        child: Column(
        children: [
          Expanded(
            child: FutureBuilder<String>(
              future: _doc,
              builder: (context, snap) {
                if (!snap.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                return SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                  child: MarkdownBody(data: snap.data!, styleSheet: mdStyle),
                );
              },
            ),
          ),
          // 底部确认区：说明灰字 + 描边胶囊按钮（已确认转主色填充禁用态）
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Text(
              _acked
                  ? '您已确认阅读《DsPlayer 免责声明》'
                  : '使用即表示您已理解并同意受其约束',
              style: TextStyle(fontSize: 11.5, color: cs.outline),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: _confirmButton(context),
            ),
          ),
        ],
        ),
      ),
    );
  }

  Widget _confirmButton(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return Material(
      color: _acked ? primary.withValues(alpha: .85) : Colors.transparent,
      shape: StadiumBorder(side: BorderSide(color: primary)),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: _acked ? null : _ack,
        child: SizedBox(
          height: 44,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.check_rounded,
                  size: 17, color: _acked ? Colors.white : primary),
              const SizedBox(width: 6),
              Text(
                _acked ? '已确认' : '我已阅读并理解',
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                  color: _acked ? Colors.white : primary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
