/// 页内查找浮条（设计稿 §九）：覆盖内容区顶部，不挤压布局。
library;

import 'dart:async';

import 'package:ds_player/common/density.dart';
import 'package:ds_player/pages/browser/browser_controller.dart';
import 'package:ds_player/common/widgets/clearable_text_field.dart';
import 'package:ds_player/services/browser/browser_limits.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class FindInPageBar extends StatefulWidget {
  const FindInPageBar({super.key, required this.controller});

  final BrowserController controller;

  @override
  State<FindInPageBar> createState() => _FindInPageBarState();
}

class _FindInPageBarState extends State<FindInPageBar> {
  final TextEditingController _text = TextEditingController();
  final FocusNode _focus = FocusNode(debugLabel: 'homeweb.find');
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    // 打开即聚焦（输入法弹起不影响顶部浮条布局）
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () {
      widget.controller.find(value);
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      elevation: 2,
      color: cs.surface,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
          child: Row(
            children: [
              Expanded(
                child: SizedBox(
                  // 清除钮 28 + 上下 padding 4×2 = 36，高度 40 留余量防压裁
                  height: 40,
                  child: ClearableTextField(
                    controller: _text,
                    focusNode: _focus,
                    onChanged: _onChanged,
                    onSubmitted: widget.controller.find,
                    style: const TextStyle(fontSize: Ds.fsBody),
                    decoration: const InputDecoration(
                      isDense: true,
                      hintText: '页内查找',
                      prefixIcon: Icon(Icons.search, size: 18),
                      border: OutlineInputBorder(),
                      contentPadding:
                          EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: Ds.sp3),
              // 计数（Obx 同步段读两项）
              Obx(() {
                final label = BrowserLimits.findCountLabel(
                  widget.controller.findActive.value,
                  widget.controller.findTotal.value,
                );
                return Text(
                  label,
                  style: TextStyle(fontSize: Ds.fsCaption, color: cs.outline),
                );
              }),
              IconButton(
                tooltip: '上一个',
                visualDensity: VisualDensity.compact,
                iconSize: Ds.ic3,
                onPressed: () => widget.controller.findNext(forward: false),
                icon: const Icon(Icons.keyboard_arrow_up),
              ),
              IconButton(
                tooltip: '下一个',
                visualDensity: VisualDensity.compact,
                iconSize: Ds.ic3,
                onPressed: () => widget.controller.findNext(forward: true),
                icon: const Icon(Icons.keyboard_arrow_down),
              ),
              IconButton(
                tooltip: '关闭',
                visualDensity: VisualDensity.compact,
                iconSize: Ds.ic3,
                onPressed: widget.controller.closeFind,
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
