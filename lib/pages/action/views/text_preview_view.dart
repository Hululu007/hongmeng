import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:ds_player/models/t4/action_config.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:ds_player/utils/text_file_loader.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

/// 纯展示动作 · 长文本预览（TEXT-PREVIEW-ACTION-DESIGN §3.3）：
/// 按行虚拟化 ListView（百 MB 文件只渲染视口内行）、编码探测
/// UTF-8 → GB18030 → latin1、>2MB 截断提示；工具行复制/软换行切换
/// 注册 UiActions `text.copy` / `text.wrap`（真机自动化铁律）。
class TextPreviewView extends StatefulWidget {
  const TextPreviewView({super.key, required this.config});

  final ActionConfig config;

  @override
  State<TextPreviewView> createState() => _TextPreviewViewState();
}

class _TextPreviewViewState extends State<TextPreviewView> {
  static const _owner = 'text';

  bool _loading = true;
  String? _error;
  List<String> _lines = const [];
  String? _truncHint;
  bool _wrap = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    UiActions.unbindOwner(_owner);
    super.dispose();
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
      // 区间读前 2MB（大文件不整载进内存）
      final builder = BytesBuilder(copy: false);
      await for (final chunk in f.openRead(
          0, total > kTextPreviewMaxBytes ? kTextPreviewMaxBytes : total)) {
        builder.add(chunk);
      }
      final r = decodeTextBytes(builder.takeBytes(), total: total);
      if (!mounted) return;
      setState(() {
        _lines = r.text.split('\n');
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

  Future<void> _copy() async {
    if (_lines.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: _lines.join('\n')));
    SmartDialog.showToast('已复制全文（${_lines.length} 行）');
  }

  void _toggleWrap() {
    setState(() => _wrap = !_wrap);
    SmartDialog.showToast(_wrap ? '已切换软换行' : '已切换单行（行内横滑）');
  }

  @override
  Widget build(BuildContext context) {
    UiActions.bindScope(_owner, {
      'text.copy': _copy,
      'text.wrap': _toggleWrap,
    });
    final cs = Theme.of(context).colorScheme;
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
    if (_lines.isEmpty || (_lines.length == 1 && _lines.first.isEmpty)) {
      return Center(
        child: Text('空文件', style: TextStyle(fontSize: 13, color: AppColors.text3)),
      );
    }
    final lineStyle = TextStyle(
        fontSize: 12.5,
        height: 1.55,
        fontFamily: 'monospace',
        color: AppColors.text1);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 工具行：复制 / 换行切换
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
          child: Row(
            children: [
              if (_truncHint != null)
                Expanded(
                  child: Text(_truncHint!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: cs.primary)),
                )
              else
                Text('${_lines.length} 行',
                    style:
                        TextStyle(fontSize: 11, color: AppColors.text3)),
              const Spacer(),
              IconButton(
                tooltip: '复制全文',
                icon: const Icon(Icons.copy, size: 20),
                onPressed: _copy,
              ),
              IconButton(
                tooltip: _wrap ? '切换单行' : '切换软换行',
                icon: Icon(_wrap ? Icons.wrap_text : Icons.remove,
                    size: 20),
                onPressed: _toggleWrap,
              ),
            ],
          ),
        ),
        Expanded(
          // 自由复制（2026-09-29 用户需求）：SelectionArea 内行 Text 自动
          // 可选中——长按选词、拖动跨行、系统选择菜单复制；虚拟化下仅
          // 视口内行参与选择（滚出即销毁，跨屏选区不保留，够用）
          child: SelectionArea(
            child: ColoredBox(
              color: cs.surfaceContainerHighest.withValues(alpha: 0.35),
              child: ListView.builder(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                itemCount: _lines.length,
                itemExtent: _wrap ? null : 20,
                itemBuilder: (context, i) {
                  final line = _lines[i];
                  if (_wrap) {
                    return Text(line, style: lineStyle);
                  }
                  // 单行模式：行内横滑看长行（虚拟化下视口内仅数十个 scroller）
                  return SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Text(line, style: lineStyle, softWrap: false),
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }
}
