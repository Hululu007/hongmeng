import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:ds_player/models/t4/action_config.dart';
import 'package:ds_player/common/widgets/markdown_style.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:ds_player/utils/text_file_loader.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';

/// 纯展示动作 · Markdown 预览（TEXT-PREVIEW-ACTION-DESIGN §3.4）：
/// 复用「我的-更新日志」渲染范式（MarkdownBody + dsMarkdownStyle，
/// fork ThemeData 兼容已踩平）；>1MB 截断提示（MD 全量渲染内存重）。
class ActionMarkdownView extends StatefulWidget {
  const ActionMarkdownView({super.key, required this.config});

  final ActionConfig config;

  @override
  State<ActionMarkdownView> createState() => _ActionMarkdownViewState();
}

class _ActionMarkdownViewState extends State<ActionMarkdownView> {
  bool _loading = true;
  String? _error;
  String _text = '';
  String? _truncHint;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final path = filePathFromActionUrl(widget.config.url);
    if (path == null || path.isEmpty) {
      setState(() {
        _loading = false;
        _error = '无效的文件地址：${widget.config.url}';
      });
      return;
    }
    try {
      final f = File(path);
      final total = await f.length();
      final builder = BytesBuilder(copy: false);
      await for (final chunk in f.openRead(
          0, total > kMarkdownMaxBytes ? kMarkdownMaxBytes : total)) {
        builder.add(chunk);
      }
      final r = decodeTextBytes(builder.takeBytes(),
          maxBytes: kMarkdownMaxBytes, total: total);
      if (!mounted) return;
      setState(() {
        _text = r.text;
        _truncHint = r.truncationHint;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '读取失败：$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(_error!,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: AppColors.text2)),
        ),
      );
    }
    // 横屏矮视口滚动规范：长内容必须可滚（外层宿主在预览分叉里是
    // Expanded 直挂，本层自带 SingleChildScrollView）；
    // SelectionArea：md 正文自由复制（与 text 预览同语义）
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
      child: SelectionArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_truncHint != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(_truncHint!,
                    style: TextStyle(
                        fontSize: 11,
                        color: Theme.of(context).colorScheme.primary)),
              ),
            MarkdownBody(data: _text, styleSheet: dsMarkdownStyle(context)),
          ],
        ),
      ),
    );
  }
}
