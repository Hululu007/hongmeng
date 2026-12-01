package com.hongmeng.player

import android.content.Context
import android.content.pm.PackageManager

/**
 * 插件元数据读取（docs/plugin/PY-PLUGIN-DESIGN.md 插件版本双概念）：
 * 跨包读取插件 APK 内 assets/plugin.json（getResourcesForApplication
 * 可访问其他 app 的 resources/assets，无需插件配合）。
 *
 * 版本双概念：pluginVersion=插件包自身迭代版本；componentVersion=
 * 插件承载的底层组件版本（mpv=1.2.5 / python=3.12.12）。
 */
object PluginMetaReader {
    /** 返回 map(pluginVersion, component, componentVersion, name)；读取失败返回空 map */
    fun read(context: Context, packageName: String): Map<String, String> {
        return try {
            val res = context.packageManager.getResourcesForApplication(packageName)
            val raw = res.assets.open("plugin.json").bufferedReader().use { it.readText() }
            // 轻量解析（避免引入 org.json 依赖差异——手写字段提取，元数据格式自控）
            fun field(key: String): String {
                val m = Regex("\"$key\"\\s*:\\s*\"([^\"]*)\"").find(raw) ?: return ""
                return m.groupValues[1]
            }
            mapOf(
                "pluginVersion" to field("pluginVersion"),
                "component" to field("component"),
                "componentVersion" to field("componentVersion"),
                "name" to field("name"),
                // 注入模板版本（agent-ui 类插件声明；评审 P2-1 固化透传链）：
                // 缺失 = 空串，消费方按缺省 1 处理
                "injectCompat" to field("injectCompat"),
            )
        } catch (e: PackageManager.NameNotFoundException) {
            emptyMap()
        } catch (e: Exception) {
            emptyMap()
        }
    }
}
