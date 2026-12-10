package com.duoyuan.heying.qjs

import android.app.Service
import android.content.Intent
import android.os.IBinder
import android.util.Log
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/// :qjs 引擎进程 Service（docs/plugin/QJS-PROCESS-ISOLATION-DESIGN.md §二方案 B）。
///
/// 宿主 AndroidManifest 以 android:process=":qjs" 声明本 Service；进程内用
/// headless FlutterEngine 引导 Dart 运行时（entrypoint "qjsMain"），由 qjsMain
/// 起 MethodChannel 指令监听并内部 spawn 现有 qjsWorkerMain——执行层
/// （tvbox_core/tvbox_native/qjs_worker + 全部实锤 workaround）零改动。
///
/// 崩溃隔离的关键：so（libquickjs_bridge.so）只在本进程映射；段错误终止本进程，
/// 主进程存活并由 Kotlin 桥的 DeathRecipient 感知 → 重绑 → 会话重建。
class QjsEngineService : Service() {

    companion object {
        private const val TAG = "QjsEngine"
        const val CHANNEL = "com.duoyuan.heying/qjs_engine"
        /// headless engine 的 Dart 入口（qjs_worker.dart 的 @pragma vm:entry-point）
        const val ENTRYPOINT = "qjsMain"
    }

    private var engine: FlutterEngine? = null
    private var channel: MethodChannel? = null
    private var booting = false

    private val mainHandler = android.os.Handler(android.os.Looper.getMainLooper())

    /// 在主线程执行 [block] 并同步等结果（Binder 线程调用安全：block 内部不
    /// 反向等待 Binder 线程）。已在主线程时直接执行，避免自等死锁。
    private fun <T> runOnMainSync(block: () -> T): T {
        if (android.os.Looper.myLooper() == android.os.Looper.getMainLooper()) {
            return block()
        }
        val latch = java.util.concurrent.CountDownLatch(1)
        var result: T? = null
        var error: Throwable? = null
        mainHandler.post {
            try {
                result = block()
            } catch (t: Throwable) {
                error = t
            } finally {
                latch.countDown()
            }
        }
        // 引导可能耗时（首次数百 ms），给足等待窗口
        latch.await(30, java.util.concurrent.TimeUnit.SECONDS)
        error?.let { throw it }
        @Suppress("UNCHECKED_CAST")
        return result as T
    }

    /// 引擎进程内的 Dart 侧是否已就绪（bootstrap 完成）
    @Volatile
    private var dartReady = false
    private var pendingBootstrap: String? = null

    override fun onBind(intent: Intent?): IBinder = binder

    override fun onCreate() {
        super.onCreate()
        Log.i(TAG, "onCreate pid=${android.os.Process.myPid()}")
    }

    override fun onDestroy() {
        Log.i(TAG, "onDestroy pid=${android.os.Process.myPid()}")
        runCatching { channel?.setMethodCallHandler(null) }
        runCatching { engine?.destroy() }
        engine = null
        channel = null
        dartReady = false
        super.onDestroy()
    }

    /// 引导 headless FlutterEngine（幂等）。不注册任何插件：所有路径（cacheDir/
    /// libPath/workerLog）由宿主经 IPC 注入——引擎进程不调 path_provider。
    @Synchronized
    private fun ensureEngine(): FlutterEngine? {
        engine?.let { return it }
        if (booting) return null
        booting = true
        try {
            Log.i(TAG, "bootstrapping headless engine")
            // FlutterEngine 构造函数内部会完成 FlutterLoader 初始化
            // （loader.startInitialization → ensureInitializationComplete），
            // 不再手工调 loader（手工调在 :qjs 进程里 ensureInitializationComplete
            // 不可用/抛异常，实测 2026-09-20）
            val e = FlutterEngine(applicationContext)
            Log.i(TAG, "engine constructed")
            val bundlePath = FlutterInjector.instance().flutterLoader().findAppBundlePath()
            Log.i(TAG, "appBundlePath=$bundlePath entrypoint=$ENTRYPOINT")
            e.dartExecutor.executeDartEntrypoint(
                DartExecutor.DartEntrypoint(bundlePath, ENTRYPOINT),
            )
            Log.i(TAG, "engine created, registering channel")
            val ch = MethodChannel(e.dartExecutor.binaryMessenger, CHANNEL)
            ch.setMethodCallHandler { call, result ->
                when (call.method) {
                    "ready" -> {
                        // Dart 侧 qjsMain 完成通道注册并宣告就绪
                        dartReady = true
                        Log.i(TAG, "dart ready: ${call.arguments}")
                        pendingBootstrap?.let { cfg ->
                            pendingBootstrap = null
                            ch.invokeMethod("bootstrap", cfg, null)
                        }
                        result.success(true)
                    }
                    "log" -> {
                        Log.i(TAG, call.arguments?.toString() ?: "")
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
            engine = e
            channel = ch
            return e
        } finally {
            booting = false
        }
    }

    /// Binder 线程 → MethodChannel 调用。
    ///
    /// **必须在主线程调 invokeMethod**（@UiThread 断言，Binder 线程直调抛
    /// RuntimeException，2026-09-20 实锤）；而结果回调也回主线程，所以
    /// 「主线程发调用 + Binder 线程等结果」——两边都不阻塞主线程。
    private fun invoke(command: String, args: Any?): String {
        return try {
            val ch = channel
            if (ch == null || !dartReady) {
                """{"success":false,"error":"engine not ready"}"""
            } else {
                var out = """{"success":false,"error":"no result"}"""
                val latch = java.util.concurrent.CountDownLatch(1)
                val posted = mainHandler.post {
                    try {
                        ch.invokeMethod(command, args, object : MethodChannel.Result {
                            override fun success(result: Any?) {
                                out = result?.toString() ?: """{"success":true}"""
                                latch.countDown()
                            }

                            override fun error(code: String, msg: String?, details: Any?) {
                                out = """{"success":false,"error":"$code:${msg ?: ""}"}"""
                                latch.countDown()
                            }

                            override fun notImplemented() {
                                out = """{"success":false,"error":"notImplemented:$command"}"""
                                latch.countDown()
                            }
                        })
                    } catch (t: Throwable) {
                        Log.w(TAG, "invokeMethod($command) threw: $t")
                        out = """{"success":false,"error":"${t.message?.replace("\"", "'")}"}"""
                        latch.countDown()
                    }
                }
                if (!posted) {
                    return """{"success":false,"error":"main thread unreachable"}"""
                }
                // 上限 120s（源执行 callTimeout 60s + 余量）；超时让上层拿到
                // 明确错误而不是无限挂起 Binder 线程
                if (!latch.await(120, java.util.concurrent.TimeUnit.SECONDS)) {
                    return """{"success":false,"error":"engine response timeout (120s)"}"""
                }
                out
            }
        } catch (e: Exception) {
            Log.w(TAG, "invoke $command failed: $e")
            """{"success":false,"error":"${e.message?.replace("\"", "'")}"}"""
        }
    }

    private val binder = object : IQjsEngine.Stub() {
        override fun ping(): String {
            return try {
                // FlutterEngine 必须建在主线程（@UiThread 断言；Binder 线程直建抛
                // RuntimeException，2026-09-20 实测）。投递主线程后同步等结果——
                // Binder 线程等待是安全的（引导在主线程完成，不反向依赖本线程）
                val e = runOnMainSync { ensureEngine() }
                if (e == null) """{"success":false,"error":"booting"}"""
                else """{"success":true,"pid":${android.os.Process.myPid()},"ready":$dartReady}"""
            } catch (t: Throwable) {
                // 引导异常必须可见（否则 Binder 吞掉后只表现为反复重试）
                Log.e(TAG, "ensureEngine failed", t)
                """{"success":false,"error":"boot:${t.javaClass.simpleName}:${t.message?.replace("\"", "'")}"}"""
            }
        }

        override fun bootstrap(configJson: String): String {
            runOnMainSync { ensureEngine() }
            if (dartReady) {
                runOnMainSync { channel?.invokeMethod("bootstrap", configJson, null) }
                return """{"success":true,"pid":${android.os.Process.myPid()}}"""
            }
            // Dart 侧尚未宣告 ready：暂存配置，ready 回调时投递
            pendingBootstrap = configJson
            return """{"success":true,"queued":true,"pid":${android.os.Process.myPid()}}"""
        }

        override fun openSession(siteKey: String?, api: String?, ext: String?, configJson: String?): String =
            invoke("openSession", mapOf(
                "siteKey" to siteKey, "api" to api, "ext" to ext, "config" to configJson,
            ))

        override fun call(sessionKey: String?, method: String?, argsJson: String?): String =
            invoke("call", mapOf(
                "siteKey" to sessionKey, "method" to method, "args" to argsJson,
            ))

        override fun closeSession(sessionKey: String?): String =
            invoke("closeSession", mapOf("siteKey" to sessionKey))

        override fun proxy(sessionKey: String?, requestJson: String?): String =
            invoke("proxy", mapOf("siteKey" to sessionKey, "request" to requestJson))

        override fun eval(code: String?): String =
            invoke("eval", mapOf("code" to (code ?: "")))

        override fun crashForTest(): String {
            Log.w(TAG, "crashForTest: killing process ${android.os.Process.myPid()}")
            android.os.Process.killProcess(android.os.Process.myPid())
            return """{"success":true}"""
        }

        override fun shutdown() {
            Log.i(TAG, "shutdown requested")
            android.os.Process.killProcess(android.os.Process.myPid())
        }
    }
}
