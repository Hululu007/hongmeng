import 'dart:typed_data';

import 'package:ds_player/models/t4/action_config.dart';
import 'package:ds_player/services/infra/pdf_bridge.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:ds_player/utils/platform_utils.dart';
import 'package:ds_player/utils/text_file_loader.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

/// 纯展示动作 · PDF 预览（TEXT-PREVIEW-ACTION-DESIGN §五）：
/// Android PdfRenderer 桥按页懒渲染（渲染请求只打当前页，最近若干页
/// 位图缓存）；页码指示 + UiActions `pdf.prev` / `pdf.next`。
/// 桌面不做（桌面冻结条款）：toast 降级占位。
class ActionPdfView extends StatefulWidget {
  const ActionPdfView({super.key, required this.config});

  final ActionConfig config;

  @override
  State<ActionPdfView> createState() => _ActionPdfViewState();
}

class _ActionPdfViewState extends State<ActionPdfView> {
  static const _owner = 'pdf';

  /// 位图缓存上限（当前页 + 预取邻页；超出按插入序淘汰最旧）
  static const _cacheLimit = 6;

  bool _loading = true;
  String? _error;
  int _pageCount = 0;
  int _index = 0;
  final Map<int, Uint8List> _cache = {};
  final Set<int> _pending = {};
  final PageController _controller = PageController();

  @override
  void initState() {
    super.initState();
    UiActions.bindScope(_owner, {
      'pdf.prev': _prev,
      'pdf.next': _next,
    });
    if (!PlatformUtils.isAndroid) {
      // 桌面降级（PDF 桥只做 Android；不为此扩原生）
      SmartDialog.showToast('PDF 预览仅 Android 支持');
      setState(() {
        _loading = false;
        _error = 'PDF 预览仅 Android 支持';
      });
      return;
    }
    _open();
  }

  @override
  void dispose() {
    UiActions.unbindOwner(_owner);
    _controller.dispose();
    // 页面生命周期终点：释放原生 fd/渲染器
    if (PlatformUtils.isAndroid) PdfBridge.close();
    super.dispose();
  }

  Future<void> _open() async {
    final path = filePathFromActionUrl(widget.config.url);
    if (path == null || path.isEmpty) {
      setState(() {
        _loading = false;
        _error = '无效的文件地址：${widget.config.url}';
      });
      return;
    }
    try {
      final count = await PdfBridge.open(path);
      if (!mounted) return;
      setState(() {
        _pageCount = count;
        _loading = false;
      });
      if (count > 0) _renderIfNeeded(0);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '打开 PDF 失败：$e';
      });
    }
  }

  /// 渲染当前页并预取相邻一页（懒加载泵；缓存/在途命中直接跳过）
  Future<void> _renderIfNeeded(int index) async {
    if (_cache.containsKey(index) || _pending.contains(index)) return;
    _pending.add(index);
    try {
      final png = await PdfBridge.render(index, 2.0);
      if (!mounted) return;
      setState(() {
        _cache[index] = png;
        while (_cache.length > _cacheLimit) {
          _cache.remove(_cache.keys.first);
        }
      });
      final next = index + 1;
      if (!_cache.containsKey(next) && next < _pageCount) {
        final png2 = await PdfBridge.render(next, 2.0);
        if (!mounted) return;
        setState(() {
          _cache[next] = png2;
          while (_cache.length > _cacheLimit) {
            _cache.remove(_cache.keys.first);
          }
        });
      }
    } catch (e) {
      debugPrint('[pdf] render page $index failed: $e');
    } finally {
      _pending.remove(index);
    }
  }

  void _prev() {
    if (_index <= 0) return;
    _controller.previousPage(
        duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
  }

  void _next() {
    if (_index >= _pageCount - 1) return;
    _controller.nextPage(
        duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
  }

  @override
  Widget build(BuildContext context) {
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
    return Column(
      children: [
        Expanded(
          child: ColoredBox(
            color: cs.surfaceContainerHighest.withValues(alpha: 0.35),
            child: PageView.builder(
              controller: _controller,
              itemCount: _pageCount,
              onPageChanged: (i) {
                setState(() => _index = i);
                _renderIfNeeded(i);
              },
              itemBuilder: (context, i) {
                final png = _cache[i];
                if (png == null) {
                  _renderIfNeeded(i);
                  return const Center(
                      child: CircularProgressIndicator(strokeWidth: 2));
                }
                return InteractiveViewer(
                  maxScale: 4,
                  child: Center(
                    child: Image.memory(png, fit: BoxFit.fitWidth),
                  ),
                );
              },
            ),
          ),
        ),
        // 页码指示 + 翻页（TV 焦点可达按钮）
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: '上一页',
                  icon: const Icon(Icons.chevron_left, size: 22),
                  onPressed: _index > 0 ? _prev : null,
                ),
                Text('${_index + 1} / $_pageCount',
                    style: TextStyle(fontSize: 12, color: AppColors.text2)),
                IconButton(
                  tooltip: '下一页',
                  icon: const Icon(Icons.chevron_right, size: 22),
                  onPressed: _index < _pageCount - 1 ? _next : null,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
