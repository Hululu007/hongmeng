package com.duoyuan.heying.kernel_bridge

import android.app.Activity
import android.os.Handler
import android.os.Looper
import com.duoyuan.heying.PluginTrust
import dalvik.system.PathClassLoader
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.io.File

/**
 * 桥接式内核插件宿主（docs/player/BRIDGE-KERNEL-DESIGN.md）。
 *
 * 与 so-dlopen 型内核插件（MPV/QJS/FJS 走 DynamicLibrary）不同：IJK 等
 * 播放器 API 在 Java 层，这里用 PathClassLoader(插件 sourceDir, 插件
 * nativeLibraryDir, 本体 classloader) 加载插件 APK 内的桥类——parent 指向
 * 本体 classloader，桥类实现的 IKernelBridge 直接可转型；librarySearchPath
 * 让 JVM 能解析插件 dex 里对 so 的绑定。
 *
 * 桥 = 插件粒度单例（同进程一个桥，桥内自管播放器实例与懒重建）；
 * SurfaceProducer 每次内核会话建一个，releaseTexture 时释放。
 */
object KernelBridgeHost {
    private const val CHANNEL = "com.duoyuan.heying/kernel_bridge"

    private val mainHandler = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var engine: FlutterEngine? = null
    private var producer: TextureRegistry.SurfaceProducer? = null
    private var bridge: IKernelBridge? = null

    /** 事件转发：桥回调线程 → 主线程 → Dart（MethodChannel 约定主线程调用） */
    private val sink = IKernelEventSink { event ->
        mainHandler.post { channel?.invokeMethod("event", event) }
    }

    fun register(activity: Activity, messenger: BinaryMessenger, flutterEngine: FlutterEngine) {
        engine = flutterEngine
        channel = MethodChannel(messenger, CHANNEL).also { ch ->
            ch.setMethodCallHandler { call, result ->
                try {
                    handle(activity, call, result)
                } catch (e: Throwable) {
                    result.error("BRIDGE_ERR", e.toString(), null)
                }
            }
        }
    }

    private fun handle(activity: Activity, call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "load" -> {
                val pkg = call.argument<String>("package") ?: ""
                val lib = call.argument<String>("lib") ?: "libijkplayer.so"
                val className = call.argument<String>("className") ?: ""
                // 签名校验（2026-10-22 外部报告 §1）：PathClassLoader 会执行
                // 插件 dex 里任意代码并解析其 so 绑定，同包名冒充包等于在本进程
                // 里跑攻击者的代码。不可信一律拒绝（fail closed）。
                if (!PluginTrust.isTrusted(activity, pkg)) {
                    result.error(
                        "UNTRUSTED_PLUGIN",
                        "插件签名与本项目不一致，已拒绝加载（$pkg）",
                        null,
                    )
                    return
                }
                @Suppress("DEPRECATION")
                val info = activity.packageManager.getPackageInfo(pkg, 0)
                val appInfo = info.applicationInfo
                val libDir = appInfo?.nativeLibraryDir
                if (appInfo == null || libDir.isNullOrEmpty() || !File(libDir, lib).exists()) {
                    result.error("NOT_INSTALLED", "插件未安装或缺少 $lib", null)
                    return
                }
                if (bridge == null) {
                    val cl = PathClassLoader(
                        appInfo.sourceDir, libDir,
                        KernelBridgeHost::class.java.classLoader,
                    )
                    val b = cl.loadClass(className)
                        .getDeclaredConstructor().newInstance() as IKernelBridge
                    b.init(activity.applicationContext, libDir)
                    b.setEventSink(sink)
                    bridge = b
                }
                result.success(mapOf("libDir" to libDir))
            }
            "createTexture" -> {
                producer?.release()
                val p = engine?.renderer?.createSurfaceProducer()
                if (p == null) {
                    result.error("NO_ENGINE", "FlutterEngine 未就绪", null)
                    return
                }
                producer = p
                result.success(mapOf("id" to p.id()))
            }
            "releaseTexture" -> {
                producer?.release()
                producer = null
                result.success(true)
            }
            "attachSurface" -> {
                bridge?.setSurface(producer?.surface)
                result.success(true)
            }
            "setDataSource" -> {
                bridge?.setDataSource(
                    call.argument<String>("url") ?: "",
                    call.argument<Map<String, String>>("headers") ?: emptyMap(),
                    call.argument<Map<String, Any?>>("options") ?: emptyMap(),
                )
                result.success(true)
            }
            "prepareNext" -> {
                bridge?.prepareNext(
                    call.argument<String>("url") ?: "",
                    call.argument<Map<String, String>>("headers") ?: emptyMap(),
                    call.argument<Map<String, Any?>>("options") ?: emptyMap(),
                    producer?.surface,
                )
                result.success(true)
            }
            "commitPrepared" -> {
                bridge?.commitPrepared()
                result.success(true)
            }
            "releasePrepared" -> {
                try {
                    bridge?.releasePrepared()
                } catch (_: Throwable) {}
                result.success(true)
            }
            "play" -> { bridge?.play(); result.success(true) }
            "pause" -> { bridge?.pause(); result.success(true) }
            "seekTo" -> {
                bridge?.seekTo((call.argument<Number>("ms") ?: 0).toLong())
                result.success(true)
            }
            "setSpeed" -> {
                bridge?.setSpeed((call.argument<Number>("speed") ?: 1.0).toFloat())
                result.success(true)
            }
            "release" -> {
                try {
                    bridge?.release()
                } catch (_: Throwable) {}
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }
}
