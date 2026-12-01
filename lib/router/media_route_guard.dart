import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart' show RouteSettings;

/// 影视类路由的守卫（open 版：`ProCatalog.mediaVisible` 恒 true，直接放行）。
/// 早期版本未授权时会拦截并提示激活，open 版无授权态，全部放行。
class MediaRouteGuard extends GetMiddleware {
  MediaRouteGuard();

  @override
  RouteSettings? redirect(String? route) {
    // open 版影视功能对所有人可见，恒放行
    return null;
  }
}
