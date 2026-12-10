package com.duoyuan.heying.qjs

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/// 主进程 ↔ :qjs 引擎进程的 Kotlin 桥
/// （docs/plugin/QJS-PROCESS-ISOLATION-DESIGN.md §3.1）。
///
/// 职责：MethodChannel（Dart）↔ bindService ↔ AIDL（引擎进程）；注册
/// DeathRecipient 感知引擎进程死亡并上报 Dart（自动重绑由 Dart 侧会话管理驱动）。
///
/// 懒启动：首次 ping/bootstrap 才 bind（py 先例）；BIND_NOT_FOREGROUND——
/// py 实锤绑定提升会把进程抬进前台调度类与 UI 平权抢核（§3.4.5）。
class QjsEngineBridge(private val context: Context) {

    companion object {
        private const val TAG = "QjsEngineBridge"
        const val CHANNEL = "com.duoyuan.heying/qjs_engine"
        private const val BIND_TIMEOUT_MS = 8_000L
    }

    private var service: IQjsEngine? = null
    private var binding = false
    private var deathRecipient: IBinder.DeathRecipient? = null
    private var channel: MethodChannel? = null

    /// 引擎进程死亡回调（Dart 侧注册，用于在途调用回收 + 重绑）
    var onEngineDied: (() -> Unit)? = null
    var onEngineReady: (() -> Unit)? = null

    private val mainHandler = Handler(Looper.getMainLooper())

    /// 阻塞式 Binder 调用的工作线程池（调用频率=用户操作级，缓存池足够；
    /// 引擎侧本身按会话串行）
    private val callPool = java.util.concurrent.Executors.newCachedThreadPool()

    /// 上报 Dart：引擎进程死亡（Dart 侧 QjsEngineIpc 的 deathListeners 据此
    /// 回收在途调用并触发重绑）
    private fun notifyDart(method: String, args: Any? = null) {
        mainHandler.post {
            runCatching { channel?.invokeMethod(method, args) }
        }
    }

    fun attach(messenger: io.flutter.plugin.common.BinaryMessenger) {
        channel = MethodChannel(messenger, CHANNEL).also { ch ->
            ch.setMethodCallHandler { call, result ->
                when (call.method) {
                    // 同步 Binder 语义（AIDL 是阻塞式）→ 必须移出宿主主线程，
                    // 否则源执行期间（可达数十秒）宿主 UI 冻结。结果回主线程
                    // 交还 MethodChannel.result。
                    "ping" -> result.success(ping())
                    "bootstrap" -> result.success(bootstrap(call.arguments as? String ?: "{}"))
                    "openSession", "call", "closeSession", "proxy", "eval" -> {
                        val method = call.method
                        val args = call.arguments
                        callPool.execute {
                            val out = invokeAwait(method, args)
                            mainHandler.post { result.success(out) }
                        }
                    }
                    "crashForTest" -> result.success(crashForTest())
                    "shutdown" -> {
                        runCatching { service?.shutdown() }
                        result.success(true)
                    }
                    "isBound" -> result.success(service != null)
                    else -> result.notImplemented()
                }
            }
        }
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
        unbind()
    }

    /// ping：懒 bind + 引擎进程 pid
    fun ping(): String {
        val s = ensureBound() ?: return """{"success":false,"error":"bind failed"}"""
        return runCatching { s.ping() }
            .getOrElse { """{"success":false,"error":"${it.message}"}""" }
    }

    fun bootstrap(configJson: String): String {
        val s = ensureBound() ?: return """{"success":false,"error":"bind failed"}"""
        return runCatching { s.bootstrap(configJson) }
            .getOrElse { """{"success":false,"error":"${it.message}"}""" }
    }

    /// AIDL 是同步接口，但 bind 可能尚未完成——统一在 IO 线程等 bind 后调用
    private fun invokeAwait(method: String, args: Any?): String {
        val s = ensureBound() ?: return """{"success":false,"error":"bind failed"}"""
        return runCatching {
            @Suppress("UNCHECKED_CAST")
            val m = args as? Map<String, Any?>
            when (method) {
                "openSession" -> s.openSession(
                    m?.get("siteKey") as? String, m?.get("api") as? String,
                    m?.get("ext") as? String, m?.get("config") as? String,
                )
                "call" -> s.call(
                    m?.get("siteKey") as? String, m?.get("method") as? String,
                    m?.get("args") as? String,
                )
                "closeSession" -> s.closeSession(m?.get("siteKey") as? String)
                "proxy" -> s.proxy(
                    m?.get("siteKey") as? String, m?.get("request") as? String,
                )
                "eval" -> s.eval(m?.get("code") as? String ?: "")
                else -> """{"success":false,"error":"unknown:$method"}"""
            }
        }.getOrElse { """{"success":false,"error":"${it.message?.replace("\"", "'")}"}""" }
    }

    private fun crashForTest(): String {
        val s = service ?: return """{"success":false,"error":"not bound"}"""
        return runCatching { s.crashForTest() }
            .getOrElse { """{"success":false,"error":"${it.message}"}""" }
    }

    /// 确保已绑定（幂等）。bindService 是异步的，且 Dart 的 MethodChannel
    /// 处理器运行在主线程——**绝不能在主线程阻塞等待**（Binder 回调要主线程
    /// 消息循环才能转起来，阻塞即死锁）。故：发起绑定后立即返回，就绪性由
    /// Dart 侧轮询（QjsEngineIpc.ensureStarted 的 ping 重试）承担。
    private fun ensureBound(): IQjsEngine? {
        service?.let { return it }
        startBind()
        return null
    }

    private fun startBind() {
        if (service != null || binding) return
        binding = true
        val intent = Intent(context, QjsEngineService::class.java)
        val ok = context.bindService(
            intent, connection,
            Context.BIND_AUTO_CREATE or Context.BIND_NOT_FOREGROUND,
        )
        Log.i(TAG, "bindService → $ok")
        if (!ok) binding = false
    }

    private val connection = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName?, binder: IBinder?) {
            Log.i(TAG, "onServiceConnected")
            val svc = IQjsEngine.Stub.asInterface(binder)
            service = svc
            binding = false
            // DeathRecipient：引擎进程死亡即时回调（Binder 框架保证，不轮询）
            try {
                val recipient = IBinder.DeathRecipient {
                    Log.w(TAG, "engine process died (DeathRecipient)")
                    service = null
                    notifyDart("engineDied")
                    mainHandler.post { onEngineDied?.invoke() }
                }
                binder?.linkToDeath(recipient, 0)
                deathRecipient = recipient
            } catch (e: Exception) {
                Log.w(TAG, "linkToDeath failed: $e")
            }
            onEngineReady?.invoke()
        }

        override fun onServiceDisconnected(name: ComponentName?) {
            Log.w(TAG, "onServiceDisconnected")
            service = null
            notifyDart("engineDied")
            mainHandler.post { onEngineDied?.invoke() }
        }
    }

    private fun unbind() {
        runCatching {
            deathRecipient?.let { r -> service?.asBinder()?.unlinkToDeath(r, 0) }
        }
        deathRecipient = null
        if (service != null || binding) {
            runCatching { context.unbindService(connection) }
        }
        service = null
        binding = false
    }
}
