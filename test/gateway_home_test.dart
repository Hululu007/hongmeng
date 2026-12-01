// 网关首页单测（docs/infra/GATEWAY-HOME-DESIGN.md §六）
//
// render() 为服务端渲染纯函数：断言关键锚点/容错降级/Claude JSON 开关
// 两态。dispatchKey 在 VM（非 Android）恒 false，Android 行为留真机。
import 'dart:io';

import 'package:ds_player/common/constants.dart';
import 'package:ds_player/services/gateway/gateway_home.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

void main() {
  late Directory temp;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized(); // rootBundle 资产加载需要
    temp = await Directory.systemTemp.createTemp('dsplayer_gwhome_test');
    await GStorage.init(dir: temp.path);
  });

  tearDownAll(() async {
    await Hive.close();
    await temp.delete(recursive: true).catchError((_) => temp);
  });

  test('render：关键锚点齐全（入口/遥控端点/版本/复制按钮）', () async {
    final html = await GatewayHome.render();
    expect(html, contains('/aichat'));
    expect(html, contains('/remote/key/'));
    expect(html, contains('function rc('));
    expect(html, contains('复制 Claude 配置 JSON'));
    expect(html, contains('虚拟遥控器'));
    // 数字键覆盖 0-9（KeyEvent 7-16）与语音键 84
    expect(html, contains('rc(84)'));
    expect(html, contains('rc(7)'));
    expect(html, contains('rc(16)'));
  });

  test('容错：无任何 controller 环境 render 不抛，播放卡降级「设备空闲」', () async {
    final html = await GatewayHome.render();
    expect(html, contains('设备空闲'));
    // 版本号仍要渲染
    expect(html, contains(Constants.appVersion));
  });

  test('Claude JSON 两态：autoToken 开带 Bearer 头，关则省略', () async {
    Pref.aiChatAutoToken = true;
    final on = await GatewayHome.render();
    // JSON 以转义字符串字面量嵌入 JS（\" 引号），断言用不受转义影响的词
    expect(on, contains('Bearer mcp_'));
    Pref.aiChatAutoToken = false;
    final off = await GatewayHome.render();
    expect(off.contains('Bearer mcp_'), isFalse); // 关：token 不进 JSON（提示文案的 Bearer 无妨）
    expect(off, contains('LOCATION/mcp')); // URL 仍在，由页面 JS 补 origin
  });

  test('dispatchKey：VM 环境恒 false（仅 Android 通道可达）', () async {
    expect(await GatewayHome.dispatchKey(24), isFalse);
  });
}
