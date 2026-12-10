package com.duoyuan.heying

import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * 变身包桌面图标切换桥（DS 内核对齐第三段，清单 K10）。
 *
 * 通道 com.duoyuan.heying/transform_icon，单法 setLauncherIcon：
 * 入参 {alias: 目标别名短名, knownAliases: 全部已登记别名短名}；
 * 对每个别名按「是目标则启用、否则禁用」调
 * setComponentEnabledSetting（DONT_KILL_APP，不杀进程），随后回读
 * 目标别名的启用态核验，成功回 true、任何异常回 false——Dart 侧
 * 据此决定编排是否回滚（绝不谎报已切换）。做法与鸿蒙影视线 S1
 * 的图标桥同构。
 */
object TransformIconPlugin {
    private const val CHANNEL = "com.duoyuan.heying/transform_icon"

    fun register(context: Context, flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setLauncherIcon" -> {
                        val alias = call.argument<String>("alias")
                        val known = call.argument<List<String>>("knownAliases")
                        if (alias == null || known.isNullOrEmpty()) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        result.success(applyAlias(context, alias, known))
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun applyAlias(
        context: Context,
        targetAlias: String,
        knownAliases: List<String>,
    ): Boolean {
        return try {
            val pm = context.packageManager
            val pkg = context.packageName
            for (name in knownAliases) {
                val state = if (name == targetAlias) {
                    PackageManager.COMPONENT_ENABLED_STATE_ENABLED
                } else {
                    PackageManager.COMPONENT_ENABLED_STATE_DISABLED
                }
                pm.setComponentEnabledSetting(
                    ComponentName(pkg, "$pkg.$name"),
                    state,
                    PackageManager.DONT_KILL_APP,
                )
            }
            // 回读核验：目标别名确实处于启用态才算切换成功
            pm.getComponentEnabledSetting(
                ComponentName(pkg, "$pkg.$targetAlias"),
            ) == PackageManager.COMPONENT_ENABLED_STATE_ENABLED
        } catch (e: Exception) {
            false
        }
    }
}
