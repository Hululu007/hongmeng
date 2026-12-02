package com.hongmeng.player.kernel_bridge

import android.content.Context
import android.os.Build
import com.hongmeng.player.PluginTrust

/**
 * ByteVC2 软解 so 跨包加载器（bytevc2 插件 APK，com.dsplayer.plugin.bytevc2）。
 *
 * 与官方 1.2.7 的 ByteVc2DecoderLoader 同款（逆向档案
 * REPORT_DS_OFFICIAL_RE §3.4）：插件只出原生库——libbyteVC2dec.so（解码
 * 本体）＋libbytevc2exo.so（Exo 扩展 JNI，符号与 com.bytevc2.exoplayer
 * .ByteVc2Decoder 配对），由本加载器在签名校验后按序 System.load 进宿主
 * 进程。加载成功只代表「库已就位」：MPV/IJK 内核的解码走各自插件内嵌的
 * 同名库（不经本加载器）；Exo 侧真正消费这两库还需要宿主内的
 * com.bytevc2.exoplayer 渲染器类（官方宿主内置、本树尚无，见修复报告）。
 *
 * 仅 arm64-v8a：插件包只带 arm64 库，官方同门（首选 ABI 非 arm64 直接
 * 返回 false，不尝试加载）。
 *
 * 签名校验与 [FfmpegDecoderLoader] 同口径（[PluginTrust]）：官方签名或
 * 经本应用安装链记录的证书（TOFU）才放行；不通过返回 false（等同没装
 * 插件），不抛异常打断播放。
 */
object ByteVc2DecoderLoader {
    private const val PLUGIN_PKG = "com.dsplayer.plugin.bytevc2"

    /** 加载顺序：解码本体在前（libbytevc2exo 的 DT_NEEDED 依赖它）。 */
    private val LIBS = listOf(
        "libbyteVC2dec.so",
        "libbytevc2exo.so",
    )

    @Volatile
    private var loaded = false

    /** 幂等；失败不缓存（插件后装场景下次调用即可重试）。 */
    @Synchronized
    fun ensureLoaded(context: Context): Boolean {
        if (loaded) return true
        // 官方门：插件只有 arm64-v8a 库，非 arm64 进程加载必失败，直接回绝。
        if (Build.SUPPORTED_ABIS.firstOrNull() != "arm64-v8a") return false
        val dir = try {
            @Suppress("DEPRECATION")
            context.packageManager.getPackageInfo(PLUGIN_PKG, 0)
                .applicationInfo?.nativeLibraryDir
        } catch (_: Exception) {
            null
        } ?: return false
        if (!PluginTrust.isTrusted(context, PLUGIN_PKG)) {
            android.util.Log.w(
                "DSDEBUG-NATIVE",
                "bytevc2 decoder 插件签名不可信，拒绝加载（$PLUGIN_PKG）",
            )
            return false
        }
        return try {
            for (name in LIBS) System.load("$dir/$name")
            loaded = true
            android.util.Log.i("DSDEBUG-NATIVE", "bytevc2 decoder so loaded from $dir")
            true
        } catch (e: Throwable) {
            // UnsatisfiedLinkError 是 Error 不是 Exception，必须 Throwable 兜
            android.util.Log.w("DSDEBUG-NATIVE", "bytevc2 decoder load failed: $e")
            false
        }
    }
}
