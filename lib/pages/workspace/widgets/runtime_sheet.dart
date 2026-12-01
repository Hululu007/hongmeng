import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/pages/workspace/workspace_controller.dart';
import 'package:ds_player/services/workspace/playground_runtime.dart';
import 'package:ds_player/services/workspace/workspace_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

/// 运行时选择底部弹层（docs/plugin/PLAYGROUND-DESIGN.md §六·四）：
/// 列出当前语言可用档位，不可用置灰 + 原因副标题；.js 与 .py 各按语言
/// 维度记忆（Pref）。js = auto/qjs/node；py = auto/chaquopy/3.12 二进制；
/// php 现仅 auto（置灰展示档位名 + 「仅自动」）。
Future<void> showRuntimeSheet(
  BuildContext context,
  WorkspaceController ctr,
) async {
  final rel = ctr.activeTabRel;
  final lang = rel == null
      ? null
      : WorkspaceService.langOf(rel.split('/').last);
  if (lang == null) {
    Get.back<void>();
    return;
  }
  if (lang == 'php') {
    // php 现仅 auto：弹层提示后直接返回
    await showAppSheet<void>(
      context,
      title: '运行时 · ${rel!.split('/').last}',
      heightFactor: 0.35,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
        child: Text(
          'PHP 文件恒走 PHP 运行时（无需选择）',
          style: Theme.of(context)
              .textTheme
              .bodySmall
              ?.copyWith(fontSize: 12.5),
        ),
      ),
    );
    return;
  }

  final isJs = lang == 'js';
  final qjsOk = isJs ? await PlaygroundAvailability.qjs() : false;
  final nodeOk = isJs ? await PlaygroundAvailability.node() : false;
  final chaOk = isJs ? false : await PlaygroundAvailability.py();
  final binOk = isJs ? false : await PlaygroundAvailability.pybin();
  if (!context.mounted) return;

  await showAppSheet<void>(
    context,
    title: '运行时 · ${rel!.split('/').last}',
    heightFactor: 0.42,
    child: Obx(() {
      final current = isJs ? ctr.runtimeJs.value : ctr.runtimePy.value;
      void select(String v) {
        if (isJs) {
          ctr.setRuntimeJs(v);
        } else {
          ctr.setRuntimePy(v);
        }
        Get.back<void>();
      }

      Widget row(String value, String label, String sub, bool ok,
          {IconData? icon}) {
        final selected = current == value;
        // GestureDetector 而非 InkWell：fork 弹层内 InkWell 的 Material
        // lookup 异常（No Material widget found，AppSheetScaffold 已包
        // Material.transparency 仍触发，K60U 实锤）——选中态底色由下方
        // Container 提供，ink splash 视觉损失可忽略
        return GestureDetector(
          onTap: ok
              ? () {
                  select(value);
                }
              : null,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            margin: const EdgeInsets.only(bottom: 4),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              color: selected
                  ? Theme.of(context).colorScheme.primary.withValues(alpha: .10)
                  : null,
            ),
            child: Row(
              children: [
                Icon(icon ?? Icons.bolt,
                    size: 16,
                    color: ok
                        ? Theme.of(context).colorScheme.primary
                        : Theme.of(context).colorScheme.outline),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(label,
                      style: TextStyle(
                          fontSize: 13.5,
                          fontWeight:
                              selected ? FontWeight.w600 : FontWeight.w400,
                          color: ok
                              ? Theme.of(context).colorScheme.onSurface
                              : Theme.of(context).colorScheme.outline)),
                ),
                Text(
                  !ok
                      ? '未安装'
                      : selected
                          ? '✓'
                          : sub,
                  style: TextStyle(
                      fontSize: 10.5,
                      color: ok
                          ? Theme.of(context).colorScheme.outline
                          : Theme.of(context).colorScheme.error),
                ),
              ],
            ),
          ),
        );
      }

      return Padding(
        padding: const EdgeInsets.fromLTRB(6, 0, 6, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            row('auto', '自动（按后缀）', '', true),
            if (isJs) ...[
              row('qjs', 'QuickJS', 'so 全家桶 + req/local', qjsOk,
                  icon: Icons.flash_on),
              row('node', 'Node.js', '完整 Node 24', nodeOk,
                  icon: Icons.dns_outlined),
            ] else ...[
              row('cha', 'Python 引擎（Chaquopy）', 'base.spider + pip 源生态',
                  chaOk,
                  icon: Icons.science_outlined),
              row('bin', 'Python 3.12 运行时', '独立进程 · 原生 argv', binOk,
                  icon: Icons.dns_outlined),
            ],
          ],
        ),
      );
    }),
  );
}
