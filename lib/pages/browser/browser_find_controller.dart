/// 首页浏览器 L1：页内查找状态（从 BrowserController 拆出，保持单文件可维护）。
library;

import 'package:ds_player/pages/browser/browser_state.dart';
import 'package:get/get.dart';

mixin BrowserFindController on GetxController {
  BrowserTabRuntime? get activeTab;
  Rx<BrowserOverlay> get overlay;

  final findVisible = false.obs;
  final findQuery = ''.obs;
  final findActive = 0.obs;
  final findTotal = 0.obs;

  void startFind() {
    overlay.value = BrowserOverlay.find;
    findVisible.value = true;
    findQuery.value = '';
    findActive.value = 0;
    findTotal.value = 0;
  }

  void find(String keyword) {
    findQuery.value = keyword;
    final f = activeTab?.find;
    if (keyword.trim().isEmpty) {
      f?.clearMatches();
      findActive.value = 0;
      findTotal.value = 0;
      return;
    }
    f?.findAll(find: keyword);
  }

  void findNext({required bool forward}) {
    if (findQuery.value.trim().isEmpty) return;
    activeTab?.find?.findNext(forward: forward);
  }

  void onFindResult(int active, int total) {
    findActive.value = active;
    findTotal.value = total;
  }

  void closeFind() {
    closeFindInternal();
    overlay.value = BrowserOverlay.none;
  }

  /// 清高亮与计数（切标签/返回键分层/关闭覆盖层共用）
  void closeFindInternal() {
    if (!findVisible.value) return;
    activeTab?.find?.clearMatches();
    findVisible.value = false;
    findQuery.value = '';
    findActive.value = 0;
    findTotal.value = 0;
  }
}
