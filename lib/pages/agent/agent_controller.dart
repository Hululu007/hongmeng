import 'dart:async';
import 'dart:convert' show jsonEncode;

import 'package:ds_player/services/agent/agent_runtime.dart';
import 'package:ds_player/services/gateway/local_gateway.dart';
import 'package:get/get.dart';

/// AI 助手页控制器：页面 URL 构建 + 打断遥控。
/// 对话状态全在 WebView 内（NextChat 自管），宿主只跟踪 runtime 活跃态。
///
/// 配置注入（LLM 出口/token）已收敛到网关侧：/agent-ui 的 index.html
/// 响应时服务端注入 bootstrap 脚本（agent_gateway.dart，location.origin
/// 动态拼出口），本机 WebView 与局域网浏览器同一段代码覆盖——旧版
/// `injectScript()`（写死 127.0.0.1）已删除。
class AgentController extends GetxController {
  /// runtime 活跃态（500ms 轮询刷新 AppBar 停止按钮；runtime 非 Rx 对象）
  final busy = false.obs;
  Timer? _timer;

  @override
  void onInit() {
    super.onInit();
    _timer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      busy.value = AgentRuntime.current != null;
    });
  }

  @override
  void onClose() {
    _timer?.cancel();
    super.onClose();
  }

  /// NextChat 托管页地址；网关未启动返回 null
  String? pageUrl() {
    final port = LocalGateway.instance.port;
    return port == null ? null : 'http://127.0.0.1:$port/agent-ui/';
  }

  /// 打断当前 Agent 循环（幂等；无活跃 runtime 时无害）
  void interrupt() => AgentRuntime.current?.interrupt();

  /// 自动化注入文本（agent_send）：填 NextChat 输入框并派发 Enter 发送。
  /// 返回结果说明（'ok' / 'no-textarea'）。
  static String sendScript(String text) {
    final encoded = jsonEncode(text);
    return '''
(function(){
  try {
    var ta=document.querySelector('textarea');
    if(!ta) return 'no-textarea';
    var setter=Object.getOwnPropertyDescriptor(window.HTMLTextAreaElement.prototype,'value').set;
    setter.call(ta,$encoded);
    ta.dispatchEvent(new Event('input',{bubbles:true}));
    setTimeout(function(){
      ta.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',code:'Enter',keyCode:13,which:13,bubbles:true,cancelable:true}));
    },120);
    return 'ok';
  } catch(e) { return 'err:'+e; }
})()
''';
  }
}
