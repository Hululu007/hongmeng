import 'package:ds_player/pages/common/focus/ds_focusable.dart';
import 'package:ds_player/pages/vod/widgets/push_sheet.dart';
import 'package:ds_player/services/gateway/push_router.dart';
import 'package:ds_player/services/qjs_plugin/qjs_plugin_manager.dart'
    show LocalGatewayPort;
import 'package:ds_player/utils/app_background.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:flutter/services.dart'
    show Clipboard, SystemUiOverlayStyle;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

/// 推送引导页（docs/ui/TV-KEYBOARD-PUSH-DESIGN.md §5.4，原型 20 · 屏 C）：
/// 二维码 + 地址 + 「推剪贴板」捷径。入口：搜索页键盘「推送」键、
/// 我的页宫格「手机推送」。遥控器全可达（DsFocusable），进页焦点落
/// 推剪贴板按钮。
class PushPage extends StatefulWidget {
  const PushPage({super.key});

  @override
  State<PushPage> createState() => _PushPageState();
}

class _PushPageState extends State<PushPage> {
  String? _addr;

  /// 按钮不参与 D-pad 焦点（外层 DsFocusable 持焦点，OK 经其 Shortcuts
  /// 触发 onActivate）——嵌套双 Focus 会让几何遍历随机落内层、tv 焦点
  /// 视觉失亮
  final _noFocus = FocusNode(canRequestFocus: false, skipTraversal: true);

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void dispose() {
    _noFocus.dispose();
    super.dispose();
  }

  Future<void> _resolve() async {
    final ip = await PushRouter.lanAddress();
    final port = LocalGatewayPort.value;
    if (!mounted) return;
    setState(() {
      _addr = (ip == null || port == null)
          ? null
          : 'http://$ip:$port/push';
    });
  }

  Future<void> _pushClipboard() async {
    try {
      final clip = await Clipboard.getData(Clipboard.kTextPlain);
      final text = clip?.text?.trim() ?? '';
      if (text.isEmpty) {
        SmartDialog.showToast('剪贴板为空');
        return;
      }
      if (pushContentViaAgent(text)) Get.back<void>();
    } catch (_) {
      SmartDialog.showToast('读取剪贴板失败');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final brightness = cs.brightness;
    return Scaffold(
      backgroundColor: AppBackground.scaffoldColor,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        systemOverlayStyle: brightness == Brightness.dark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark,
        title: const Text('手机推送',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        centerTitle: true,
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // 二维码 220dp（白底保证扫码对比度，与主题无关）
                Container(
                  width: 220,
                  height: 220,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFFFF),
                    borderRadius: BorderRadius.circular(18),
                    boxShadow: AppColors.cardShadow,
                  ),
                  child: _addr == null
                      ? const Center(child: CircularProgressIndicator())
                      : QrImageView(
                          data: _addr!,
                          version: QrVersions.auto,
                          backgroundColor: const Color(0xFFFFFFFF),
                        ),
                ),
                const SizedBox(height: 16),
                SelectableText(
                  _addr ?? '网关未就绪，请稍后点「刷新地址」',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color:
                        _addr == null ? AppColors.text3 : AppColors.text1,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '手机浏览器扫码或输入地址，即可：打字搜索（中文直达）· '
                  '推链接（本机直接播放）· 填接口（远程预填接口配置）',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 12.5,
                      height: 1.7,
                      color: AppColors.text2),
                ),
                const SizedBox(height: 22),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DsFocusable(
                      borderRadius: 999,
                      autofocus: true,
                      onActivate: _pushClipboard,
                      child: FilledButton.icon(
                        focusNode: _noFocus,
                        onPressed: _pushClipboard,
                        icon: const Icon(Icons.link_rounded, size: 18),
                        label: const Text('推剪贴板链接'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    DsFocusable(
                      borderRadius: 999,
                      showBadge: false,
                      onActivate: _resolve,
                      child: OutlinedButton.icon(
                        focusNode: _noFocus,
                        onPressed: _resolve,
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        label: const Text('刷新地址'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
