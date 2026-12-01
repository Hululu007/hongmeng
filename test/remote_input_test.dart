// 远程输入（/action do=input）最小检查：焦点判定逻辑。
// 有焦点输入框的插入链路（EditableTextState.userUpdateTextEditingValue）
// 依赖真实 widget 树，留真机 curl 验证；VM 侧验证「无焦点立即 false」
// 与空文本短路——这是 /action 409 引导与 202 语义分流的基础。
import 'package:ds_player/services/gateway/push_inbox.dart';
import 'package:flutter/widgets.dart' show FocusManager;
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('input：VM 无 widget 树焦点 → false（409 引导）', () {
    expect(FocusManager.instance.primaryFocus, isNull);
    expect(PushInbox.instance.input('庆余年'), isFalse);
  });

  test('input：空文本短路返回 false', () {
    expect(PushInbox.instance.input(''), isFalse);
  });
}
