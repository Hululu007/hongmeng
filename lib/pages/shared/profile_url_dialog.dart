import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'package:ds_player/common/widgets/clearable_text_field.dart';
import 'package:ds_player/services/infra/path_picker.dart';
import 'package:ds_player/utils/wide_layout.dart' show isTvKeyboardSemantics;
import 'package:ds_player/common/widgets/xp_dialog.dart';

/// 名称+地址弹窗（新建/编辑共用；字段顺序统一：地址在上、名称在下）。
/// 原为源管理 tab 的私有方法，2026-12-02 抽为公共函数（与
/// showManualSourceDialog 同例）：选站弹层导入面板的「添加接口」行
/// 同源复用——同一张表单、同一个提交口径，两处不许分叉。
/// [liveFields] = 电视地址场景：加 ua/epg 字段（播放 UA 以配置值
/// 优先，其次设置全局 UA，见 resolvePlayHeaders）。
/// [pickFile] = 地址下方给「从 sdcard 选本地配置」行：PathPicker 选
/// sdcard 上的配置 json → 物理路径写入 file:// 地址。不走
/// file_picker——它返回的是 cache 拷贝路径，系统清缓存后接口刷新
/// 即失效；SAF 解码是真实路径，刷新重读即改即生效。
Future<({String name, String url, String ua, String epg})?> showProfileUrlDialog(
  BuildContext context, {
  required String title,
  String name = '',
  String url = '',
  String ua = '',
  String epg = '',
  bool liveFields = false,
  String urlHint = '',
  String nameLabel = '名称',
  String confirmText = '保存',
  bool pickFile = false,
}) async {
  final nameCtrl = TextEditingController(text: name);
  final urlCtrl = TextEditingController(text: url);
  final uaCtrl = TextEditingController(text: ua);
  final epgCtrl = TextEditingController(text: epg);
  final ok = await showDialog<bool>(
    context: context,
    builder: (_) => XpDialog(
      title: title,
      // 可滚动：电视表单（地址+名称+ua+epg）聚焦弹键盘后内容超屏，
      // 不包会 RenderFlex overflow（2026-09-20 实锤 25px）
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClearableTextField(
              controller: urlCtrl,
              autofocus: url.isEmpty || isTvKeyboardSemantics,
              maxLines: 3,
              minLines: 1,
              decoration: InputDecoration(
                labelText: '地址',
                hintText: urlHint,
              ),
            ),
            if (pickFile)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () async {
                    final phys = await PathPicker.pickFile();
                    if (phys == null) return; // 用户取消静默；解析失败已由封装 toast 引导
                    urlCtrl.text = 'file://$phys';
                    if (nameCtrl.text.trim().isEmpty) {
                      nameCtrl.text = p.basenameWithoutExtension(phys);
                    }
                    SmartDialog.showToast('已选本地配置，点「$confirmText」验证');
                  },
                  icon: const Icon(Icons.folder_open, size: 18),
                  label: const Text(
                    '从 sdcard 选本地配置',
                    style: TextStyle(fontSize: 12.5),
                  ),
                ),
              ),
            const SizedBox(height: 10),
            ClearableTextField(
              controller: nameCtrl,
              decoration: InputDecoration(labelText: nameLabel),
            ),
            if (liveFields) ...[
              const SizedBox(height: 10),
              ClearableTextField(
                controller: uaCtrl,
                decoration: const InputDecoration(
                  labelText: 'User-Agent（选填）',
                  hintText: '如 okhttp/3.12.13；留空用设置里的全局 UA',
                ),
              ),
              const SizedBox(height: 10),
              ClearableTextField(
                controller: epgCtrl,
                decoration: const InputDecoration(
                  labelText: 'EPG 地址（选填）',
                  hintText: 'https://.../epg?ch={name}&date={date}',
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Get.back<bool>(result: false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Get.back<bool>(result: true),
          child: Text(confirmText),
        ),
      ],
    ),
  );
  if (ok != true) return null;
  return (
    name: nameCtrl.text.trim(),
    url: urlCtrl.text.trim(),
    ua: uaCtrl.text.trim(),
    epg: epgCtrl.text.trim(),
  );
}
