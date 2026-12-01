/// 首页浏览器 L1 共享状态模型（controller 与各 mixin 共用）。
library;

import 'package:ds_player/services/browser/browser_download.dart';
import 'package:ds_player/services/browser/browser_url.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart' as iaw;
import 'package:get/get.dart';

/// 覆盖层枚举：返回键分层与「同一时刻只有一层」的唯一依据
enum BrowserOverlay {
  none,
  tabPanel,
  menu,
  enginePicker,
  bookmarks,
  history,
  find,
  linkMenu,
  clearData,
}

/// 单个标签的运行态（L1 内部 + L2 只读）
class BrowserTabRuntime {
  BrowserTabRuntime({
    required this.id,
    String url = '',
    String title = '',
    this.windowId,
    DateTime? createdAt,
  })  : url = RxString(url),
        title = RxString(title),
        faviconUrl = RxString(''),
        progress = 0.obs,
        isLoading = false.obs,
        failed = false.obs,
        errorText = ''.obs,
        canGoBack = false.obs,
        canGoForward = false.obs,
        hasWebView = url.trim().isNotEmpty.obs,
        createdAt = createdAt ?? DateTime.now() {
    initialUrl = url;
    lastActiveAt = this.createdAt;
  }

  final int id;
  final RxString url;
  final RxString title;
  final RxString faviconUrl;
  final int? windowId;
  final DateTime createdAt;
  late DateTime lastActiveAt;

  /// WebView 创建时的初始地址（挂载/重建时用；导航后同步更新）
  late String initialUrl;

  final RxInt progress;
  final RxBool isLoading;
  final RxBool failed;
  final RxString errorText;
  final RxBool canGoBack;
  final RxBool canGoForward;

  /// 是否已需要创建 WebView（空白标签 = 起始页，不建空 WebView）
  final RxBool hasWebView;

  iaw.InAppWebViewController? controller;
  iaw.FindInteractionController? find;

  String get displayTitle => browserTitleFallback(title.value, url.value);
  bool get isBlank => url.value.trim().isEmpty;
}

/// 下载确认框的数据（不落盘；落盘的是 BrowserDownloadRecord）
class BrowserDownloadRequest {
  const BrowserDownloadRequest({
    required this.url,
    required this.fileName,
    required this.fileSize,
    required this.mimeType,
    required this.userAgent,
    required this.contentDisposition,
  });

  final String url;
  final String fileName;
  final int fileSize;
  final String? mimeType;
  final String? userAgent;
  final String? contentDisposition;

  String get sizeLabel => formatBrowserBytes(fileSize);
  String get typeLabel => (mimeType ?? '').trim().isEmpty ? '未知类型' : mimeType!;
}
