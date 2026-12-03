// 小程序宿主门面（J8 S1）：全壳共享一份 store＋runtime。
//
// 不走 main.dart 的 Get.put 装配链（避免动装配文件）：进程内
// 单例惰性持有，页面经 MiniAppHost.shared 取用。宿主本体是
// 壳内新子系统（立项书 §二.1 裁定：不用 FXPK module 承接），
// 随壳版本走；变身子生态挂接（subEcosystems 'miniapp' 消费）
// 在 S4 段经本门面启用/收起露出面。
import 'mini_app_runtime.dart';
import 'mini_app_store.dart';

class MiniAppHost {
  MiniAppHost._();

  static final MiniAppHost shared = MiniAppHost._();

  final MiniAppStore store = MiniAppStore();

  late final MiniAppRuntime runtime = MiniAppRuntime(store: store);
}
