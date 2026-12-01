import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/pages/search/search_controller.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:material_ui/material_ui.dart' hide SearchController;
import 'package:get/get.dart';
import 'package:ds_player/common/widgets/clearable_text_field.dart';

/// 指定搜索源底部弹层：全选/全不选 + 源名过滤 + 开关列表 + 只搜默认源。
/// 拖动条/圆角/底色/标题行由外层 showAppSheet 骨架提供（容器归一 AUDIT
/// §N1——透明 modal 下必须由入口供底，面板自画 bgApp 容器已随归一删除）
class SearchSourceSheet extends StatefulWidget {
  const SearchSourceSheet({super.key});

  @override
  State<SearchSourceSheet> createState() => _SearchSourceSheetState();
}

class _SearchSourceSheetState extends State<SearchSourceSheet> {
  final SearchController controller = Get.find<SearchController>();
  String _query = '';
  final _filterFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    // 语义 id（真机禁坐标盲点）：自动化聚焦过滤框（弹键盘验证避让）
    UiActions.bindScope('search_source', {
      'search.source_filter': _filterFocus.requestFocus,
    });
  }

  @override
  void dispose() {
    UiActions.unbindOwner('search_source');
    _filterFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AppSheetScaffold(
      title: '指定搜索源',
      titlePadding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      footer: _onlyDefaultFooter(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 2, 14, 0),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: controller.selectAllSites,
                    style: OutlinedButton.styleFrom(
                      shape: const StadiumBorder(),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      minimumSize: const Size(0, 32),
                      padding: EdgeInsets.zero,
                      textStyle: const TextStyle(fontSize: 13),
                    ),
                    child: const Text('全选'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton(
                    onPressed: controller.deselectAllSites,
                    style: OutlinedButton.styleFrom(
                      shape: const StadiumBorder(),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      minimumSize: const Size(0, 32),
                      padding: EdgeInsets.zero,
                      textStyle: const TextStyle(fontSize: 13),
                    ),
                    child: const Text('全不选'),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
            child: ClearableTextField(
              focusNode: _filterFocus,
              initialValue: _query,
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                hintText: '搜索源名称',
                hintStyle: TextStyle(fontSize: 13, color: cs.outline),
                prefixIcon: const Icon(Icons.search, size: 18),
                prefixIconConstraints: const BoxConstraints(minWidth: 36),
                isDense: true,
                filled: true,
                fillColor: AppColors.bgSurface,
                contentPadding:
                    const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: AppColors.border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: AppColors.border),
                ),
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          Flexible(
            child: Obx(() {
              // 无条件先读：空列表分支也要订阅勾选变化
              controller.selectedKeys.length;
              final q = _query.toLowerCase();
              final sites = controller.searchable
                  .where((s) => s.name.toLowerCase().contains(q))
                  .toList();
              if (sites.isEmpty) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      '没有匹配的源',
                      style:
                          TextStyle(fontSize: 14, color: AppColors.text3),
                    ),
                  ),
                );
              }
              return GridView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
                gridDelegate:
                    const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 6,
                  crossAxisSpacing: 8,
                  childAspectRatio: 5.6,
                ),
                itemCount: sites.length,
                itemBuilder: (context, i) {
                  final site = sites[i];
                  final selected =
                      controller.selectedKeys.contains(site.key);
                  return InkWell(
                    onTap: () =>
                        controller.setSiteSelected(site, !selected),
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      decoration: BoxDecoration(
                        color: AppColors.bgSurface,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          Transform.scale(
                            scale: 0.68,
                            child: Switch(
                              value: selected,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              onChanged: (v) =>
                                  controller.setSiteSelected(site, v),
                            ),
                          ),
                          Expanded(
                            child: Text(
                              site.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 13, color: AppColors.text1),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              );
            }),
          ),
          Divider(height: 1, thickness: 1, color: AppColors.border),
        ],
      ),
    );
  }

  Widget _onlyDefaultFooter() {
    return SafeArea(
      top: false,
      child: Obx(() {
        final cur = SiteController.to.current.value;
        return SwitchListTile(
          dense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 14),
          title: Text(
            '只搜默认源',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.bold,
              color: AppColors.text1,
            ),
          ),
          subtitle: Text(
            cur == null ? '未选择默认源' : '当前只搜索: ${cur.name}',
            style: TextStyle(fontSize: 11, color: AppColors.text2),
          ),
          value: controller.onlyDefault.value,
          onChanged: controller.setOnlyDefault,
        );
      }),
    );
  }
}
