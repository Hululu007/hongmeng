package com.dsplayer.convention

import org.gradle.api.model.ObjectFactory
import org.gradle.api.provider.ListProperty
import javax.inject.Inject

/**
 * dsplayer 插件工程的 per-project 配置面（app/build.gradle.kts 里 `dsplayerPlugin { }`）。
 *
 * ABI 基线约束（2026-09-14 拍板）：插件体系仅保 arm64-v8a，唯一例外 plugin_mpv 追加
 * x86_64（模拟器播放测试，jniLibs 已有现成 x86_64 so）。其余插件不做多 ABI 出包，
 * 非支持 ABI 设备走 Dart 侧声明式降级（PluginDescriptor.supportedAbis），不补 so。
 */
abstract class DsPlayerPluginExtension @Inject constructor(objects: ObjectFactory) {
    /**
     * APK 的 ndk.abiFilters。默认 [arm64-v8a]（插件基线）；
     * 设为空列表 = 不声明 ABI 过滤（无原生代码的插件，如 agent/bundle，全 ABI 可装）。
     */
    val abiFilters: ListProperty<String> =
        objects.listProperty(String::class.java).convention(listOf("arm64-v8a"))

    /**
     * 是否执行 versionName ↔ assets/plugin.json 的 pluginVersion 一致性校验。
     * plugin.json 不存在时自动跳过（如 bundle 安装器壳）。默认 true。
     */
    val checkPluginJson: org.gradle.api.provider.Property<Boolean> =
        objects.property(Boolean::class.java).convention(true)
}
