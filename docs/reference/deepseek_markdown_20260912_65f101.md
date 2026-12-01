# Flutter 小说阅读器沉浸式全屏阅读落地方案

## 结论先行

实现“全屏阅读时隐藏系统状态栏，下拉可临时唤出，随后自动隐藏”的效果，**无法仅靠 Dart 层完成**。核心在于 Android 原生层必须允许应用内容绘制到状态栏区域，否则会出现黑条或内容被顶下去的问题。完整方案需要 Flutter 端（`immersiveSticky` + 透明样式 + `extendBodyBehindAppBar`）与 Android 原生端（`setDecorFitsSystemWindows(false)` + 刘海屏适配）协同配置。


## 一、前置条件与版本注意事项

### 1.1 目标 SDK 版本

如果你的应用 `targetSdkVersion` 为 **Android 15（API 35）** 或更高，`SystemUiMode.immersiveSticky` 可能**直接失效**。Flutter 官方文档明确说明：

> 如果应用目标为 Android SDK 15，则 Flutter 应用在 Android 上默认使用 `SystemUiMode.edgeToEdge`，**设置其他任何 `SystemUiMode` 都将无效**，除非完成迁移。

**解决方案**：在 `AndroidManifest.xml` 中为对应的 Activity 添加样式属性以退出 edge-to-edge 默认行为：

```xml
<!-- your_app/android/app/src/main/res/values/styles.xml -->
<style name="NormalTheme" parent="@android:style/Theme.Light.NoTitleBar">
    <item name="android:windowOptOutEdgeToEdgeEnforcement">true</item>
</style>