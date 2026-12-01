import 'dart:async';

// material_ui fork 的 Theme 是独立 InheritedWidget：flutter/material 的
// Theme.of 拿不到主题会回落 M3 默认紫（深色下面板仍白底），主题相关组件必须走 material_ui
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart' show Obx;

import 'package:ds_player/models/t4/t4.dart' show PlayType;
import 'package:ds_player/pages/common/focus/ds_focusable.dart';
import 'package:ds_player/pages/detail/detail_controller.dart';
import 'package:ds_player/plugin/player_kernel/play_headers.dart'
    show resolvePlayHeaders;
import 'package:ds_player/services/player/fast_play_service.dart'
    show FastPlayService, FastPlaySkip;
import 'package:ds_player/utils/app_colors.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/storage_pref.dart' show Pref;

export 'package:ds_player/plugin/player_kernel/player_sheet_callbacks.dart';

/// 播放链接信息弹窗（原 player_settings_sheet 拆分，P3-1）。
Future<void> showPlayLinkDialog(BuildContext context, DetailController c) {
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text(
        '播放链接信息',
        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360, maxHeight: 460),
        child: SingleChildScrollView(
          child: Obx(() {
            // Rx 全部在 builder 同步段读取（铁律）
            final resolving = c.resolving.value;
            final result = c.currentPlayResult.value;
            final lines = c.lines.toList();
            final li = c.lineIndex.value;
            final ei = c.episodeIndex.value;

            final line = lines.isEmpty
                ? null
                : lines[li.clamp(0, lines.length - 1)];
            final eps = line?.episodes ?? const [];
            final ep = eps.isEmpty ? null : eps[ei.clamp(0, eps.length - 1)];

            // 直链与实际播放一致：多画质源取当前画质 URL
            String directUrl = '';
            if (result != null && result.type == PlayType.direct) {
              directUrl = c.qualityUrlOf(result);
            }
            final headers = directUrl.isEmpty
                ? const <String, String>{}
                : resolvePlayHeaders(result!.headers, url: directUrl);

            // 解析两行数据源（Rx 同步段读取，铁律）
            final activeParse = c.activeParse.value;
            final trying = c.tryingParse.value;
            final parseUrl = c.currentParseUrl.value;
            // 解析链接展示优先级（2026-09-13 诊断增强）：命中解析器 > 尝试中/
            // 最后尝试的解析器（完整请求串，可复制出来手动复测嗅探地址）>
            // 待解析 url
            final parseLinkText = activeParse == null
                ? trying != null
                      ? trying.buildRequestUrl(parseUrl)
                      : parseUrl // 解析中/未命中：展示待解析 url
                : activeParse.parserUrl.isEmpty
                ? '兜底直连（嗅探原页命中，未走解析器）'
                : activeParse.buildRequestUrl(parseUrl);

            final directText = directUrl.isNotEmpty
                ? directUrl
                : resolving
                ? '解析中…'
                : result == null
                ? '尚未开始播放'
                : (result.type == PlayType.novel ||
                      result.type == PlayType.pics)
                ? '阅读内容，无视频直链'
                : '暂无';
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                playLinkSection(
                  context,
                  label: ep == null ? '选集链接' : '选集链接（${ep.name}）',
                  text: ep?.url ?? '选集未加载',
                  copyText: ep?.url,
                ),
                // 解析两行（2026-09-13）：仅 jx 解析链路的集显示
                //（currentParseUrl 非空）；直链/嗅探集不显示
                if (parseUrl.isNotEmpty) ...[
                  playLinkSection(
                    context,
                    label: _parseLabelOf(activeParse ?? trying),
                    text: parseLinkText,
                    copyText:
                        parseLinkText.isEmpty ||
                            activeParse?.parserUrl.isEmpty == true
                        ? null
                        : parseLinkText,
                  ),
                  playLinkSection(
                    context,
                    label: '当前在用的解析',
                    text:
                        activeParse?.name ??
                        (trying != null
                            ? resolving
                                  ? '${trying.name}，解析中'
                                  : '${trying.name}（未命中）'
                            : resolving
                            ? '解析中…'
                            : '未命中'),
                  ),
                ],
                playLinkSection(
                  context,
                  label: '视频直链',
                  text: directText,
                  copyText: directUrl.isEmpty ? null : directUrl,
                ),
                _FastPlayStatusSection(directUrl: directUrl),
                playLinkSection(
                  context,
                  label: '视频请求头',
                  text: headers.isEmpty
                      ? '暂无'
                      : headers.entries
                            .map((e) => '${e.key}: ${e.value}')
                            .join('\n'),
                  copyText: headers.isEmpty ? null : JsonUtils.encode(headers),
                ),
              ],
            );
          }),
        ),
      ),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
    ),
  );
}

/// 弹窗信息块：底色卡片内 label + 复制钮（无内容不渲染）+ 文本，
/// 复制贴近对应块（比底部按钮堆叠更直观）。
/// [child] 非空时替代 [text] 渲染（cr 富文本等自定义内容），
/// 影片信息弹窗（detail_dialogs）复用同款布局
Widget playLinkSection(
  BuildContext context, {
  required String label,
  String? text,
  String? copyText,
  Widget? child,
}) {
  final cs = Theme.of(context).colorScheme;
  return Container(
    width: double.infinity,
    margin: const EdgeInsets.only(bottom: 10),
    padding: const EdgeInsets.fromLTRB(10, 8, 10, 9),
    decoration: BoxDecoration(
      color: AppColors.bgSurface,
      borderRadius: BorderRadius.circular(8),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (copyText != null)
              // TV：复制钮（DsFocusable 补焦点，showDialog 弹窗内裸 GD
              // 遥控不可达，2026-10-07 审计）
              DsFocusable(
                showBadge: false,
                onActivate: () {
                  Clipboard.setData(ClipboardData(text: copyText));
                  SmartDialog.showToast('已复制$label');
                },
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: copyText));
                    SmartDialog.showToast('已复制$label');
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: Icon(Icons.copy, size: 15, color: cs.primary),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        if (child != null)
          child
        else
          Text(
            text ?? '',
            style: TextStyle(
              fontSize: 12,
              height: 1.5,
              color: cs.onSurfaceVariant,
            ),
          ),
      ],
    ),
  );
}

/// 解析链接行标签（2026-09-13）：按在用解析类型区分 JSON/WEB 嗅探；
/// 未命中或兜底直连用中性标签
String _parseLabelOf(ActiveParse? p) {
  if (p == null || p.parserUrl.isEmpty) return '当前解析链接';
  return p.isJson ? '当前解析JSON链接' : '当前解析WEB嗅探链接';
}

/// 极速播放状态行（2026-10-17 用户需求）：弹窗打开时探活（TTL 内复用缓存，/// 8s 不重复探测）并显示——未开启 / 本片豁免（m3u8 走直链）/ 已代理 /
/// 直连（代理服务不可用）/ 检测中。口径 = 「开关 + 豁免判定 + 代理服务
/// 可用性」（下次起播是否走代理），不是当前流的逐包来源：代理只改喂给内核
/// 的地址（detail `_startPlay` 的 `wrapIfNeeded`），本弹窗其余各链保持源
/// 原始直链。
class _FastPlayStatusSection extends StatefulWidget {
  const _FastPlayStatusSection({required this.directUrl});

  /// 当前集直链：用于 m3u8 豁免判定（让「为什么没走代理」可见）
  final String directUrl;

  @override
  State<_FastPlayStatusSection> createState() => _FastPlayStatusSectionState();
}

class _FastPlayStatusSectionState extends State<_FastPlayStatusSection> {
  String _text = '检测中…';

  @override
  void initState() {
    super.initState();
    unawaited(_probe());
  }

  Future<void> _probe() async {
    if (!Pref.fastPlay) {
      // initState 同步段：紧随的首帧 build 即读到，无需 setState
      _text = '未开启';
      return;
    }
    // 豁免（2026-10-17 用户需求）：状态行直接点明原因，避免用户误以为
    // 极速播放没生效。分类文案见 FastPlaySkip。
    if (widget.directUrl.isEmpty) {
      _text = '待起播';
      return;
    }
    switch (FastPlayService.skipReason(widget.directUrl)) {
      case FastPlaySkip.localFile:
        _text = '已豁免（本地文件走原路径）';
        return;
      case FastPlaySkip.hls:
        _text = '已豁免（m3u8/HLS 走源直链）';
        return;
      case FastPlaySkip.loopback:
        _text = '已豁免（本机地址无需代理）';
        return;
      case null:
        break;
    }
    final port = FastPlayService.portOf();
    final ok = await FastPlayService.refresh();
    if (!mounted) return;
    setState(
      () => _text = ok ? '已代理 127.0.0.1:$port' : '直连（代理服务不可用）',
    );
  }

  @override
  Widget build(BuildContext context) =>
      playLinkSection(context, label: '极速播放', text: _text);
}
