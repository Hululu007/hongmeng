package com.hongmeng.player

import android.annotation.SuppressLint
import android.app.Activity
import android.app.ActivityManager
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.View
import android.view.WindowManager
import android.webkit.JavascriptInterface
import android.webkit.WebChromeClient
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.ImageButton
import android.widget.PopupMenu
import android.widget.Toast
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

/**
 * Web 源多开挂机窗口 v2（docs/web/WEB-WINDOW-DESIGN.md）：纯原生 WebView +
 * 独立 taskAffinity（${applicationId}.webwin）——最近任务独立卡片，
 * FLAG_ACTIVITY_MULTIPLE_TASK 连开多张。形态对齐主窗全屏页：黑底沉浸 +
 * `#fs=1` 锚点（页面自行进全屏布局）+ 右上浮钮菜单（刷新/复制/关闭）+
 * BACK 三层（dsback 征求 → 网页历史 → 关窗）。
 *
 * **ds 桥全能力保留**：ds.js 完整随窗注入（开窗时主引擎按 env 快照生成，
 * 静态表传入）；页面信封 `__dsNative.call` → 本类 JS interface →
 * MethodChannel（WebWinHost）转发**主引擎** DsBridge 处理（req/store/
 * openVod/播放），结果回程 `__dsResolve` resolve 页面 Promise；
 * webresolve 哨兵的 resolver 回查经 `__dsEval`（Promise-aware）借道窗口
 * 页面执行。Cookie/localStorage 与主窗共用 android.webkit 全局存储
 * （登录态互通）。
 */
class WebWindowActivity : Activity() {

    companion object {
        /** 同时多开上限（用户拍板 2026-10-14：每 WebView 约 40-60MB） */
        const val MAX_WINDOWS = 3

        const val EXTRA_URL = "url"
        const val EXTRA_NAME = "name"
        const val EXTRA_EXT_ID = "extId"
        const val EXTRA_DS_ID = "dsId"
        const val EXTRA_WIN_ID = "winId"

        /** 活窗口计数（onCreate++ / onDestroy--）。毫秒级连点的竞态窗实际
         *  打不进（菜单→sheet 关闭→Toast 都比它慢），不另做预登记 */
        @Volatile
        var aliveCount = 0
            private set

        /** 大文本静态表（Intent extra 有 1MB Binder 上限）：id → 脚本。
         *  **onDestroy 不清**（2026-10-14 用户实锤）：finish 后最近任务卡片
         *  可能残留（MIUI），点空卡片会复活窗口重走 onCreate——清了脚本
         *  复活即无桥空壳。进程级会话缓存，每窗 KB 级 × 上限 3，泄漏可忽略
         *  （ponytail: 真要治理就给表加 LRU，现阶段过度设计） */
        private val payloadStore = ConcurrentHashMap<Int, String>()
        private val nextPayloadId = AtomicInteger(0)

        fun putPayload(src: String): Int {
            val id = nextPayloadId.incrementAndGet()
            payloadStore[id] = src
            return id
        }

        /** winId → 活窗口（MainActivity 通道路由回程：bridgeResult/evalJs/
         *  winBack/winToast/winExit）；系统回收重建时 onCreate 重注册 */
        private val live = ConcurrentHashMap<Int, WebWindowActivity>()
        private val nextWinId = AtomicInteger(0)

        fun allocWinId(): Int = nextWinId.incrementAndGet()
        fun byWinId(id: Int): WebWindowActivity? = live[id]

        /** 主任务 id（MainActivity onCreate 注册；关窗显式拉主任务前台——
         *  finish 落到「栈下方任务」，用户中途回过桌面就落桌面，2026-10-14
         *  用户实锤） */
        @Volatile
        var mainTaskId = -1

        // ============ 原生 → Dart（主引擎）回程 ============

        @Volatile
        private var channel: MethodChannel? = null

        /** MainActivity configureFlutterEngine 挂载（通道与 Activity 生命周期解耦） */
        fun attachChannel(ch: MethodChannel) {
            channel = ch
        }

        fun sendBridgeCall(winId: Int, callId: Int, name: String, argsJson: String) {
            channel?.invokeMethod(
                "onBridgeCall",
                mapOf("winId" to winId, "callId" to callId, "name" to name, "args" to argsJson),
            )
        }

        fun sendEvalResult(evalId: Int, json: String) {
            channel?.invokeMethod("evalJsResult", mapOf("evalId" to evalId, "result" to json))
        }

        fun sendWindowGone(winId: Int) {
            channel?.invokeMethod("onWindowGone", mapOf("winId" to winId))
        }
    }

    /// JS 桥 shim（原生窗口没有 iaw 的 JavaScriptBridgeJS）：包装
    /// flutter_inappwebview.callHandler（信封 Promise resolve）+ __dsEval
    /// （evaluateJavascript 不等待 Promise——远端求值经 native 异步回传，
    /// resolver 回查专用）。ds.js 自带桥就绪 100ms 轮询 flush（3s 上限），
    /// shim 晚于 ds.js 注入亦自愈。
    private val shimJs = """
        (function(){
        if (window.__dsWinShim) return;
        window.__dsWinShim = true;
        var seq = 0, pending = {};
        window.flutter_inappwebview = window.flutter_inappwebview || {};
        window.flutter_inappwebview.callHandler = function(name) {
          var args = Array.prototype.slice.call(arguments, 1);
          var id = ++seq;
          return new Promise(function(resolve, reject) {
            pending[id] = resolve;
            try { __dsNative.call(id, name, JSON.stringify(args)); }
            catch (e) { delete pending[id]; reject(e); }
          });
        };
        window.__dsResolve = function(id, json) {
          var r = pending[id]; if (!r) return; delete pending[id];
          try { r(JSON.parse(json)); } catch (e) { r(null); }
        };
        window.__dsEval = function(evalId, expr) {
          Promise.resolve().then(function(){ return eval('(' + expr + ')'); })
            .then(function(v){ __dsNative.evalResult(evalId,
                JSON.stringify(v === undefined ? null : v)); },
              function(e){ __dsNative.evalResult(evalId,
                JSON.stringify({__dsError: String(e)})); });
        };
        })();
    """.trimIndent()

    private var web: WebView? = null
    private var extSource: String? = null
    private var dsSource: String? = null
    private var sourceName: String = "Web"
    private var extId = 0
    private var dsId = 0
    private var winId = 0
    private val mainHandler = Handler(Looper.getMainLooper())

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        aliveCount++
        // 挖孔区绘制双保险（MainActivity 同款）
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            window.attributes.layoutInDisplayCutoutMode =
                WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
        }
        val url = intent?.getStringExtra(EXTRA_URL)
        if (url.isNullOrEmpty()) {
            finish()
            return
        }
        sourceName = intent.getStringExtra(EXTRA_NAME) ?: "Web"
        extId = intent.getIntExtra(EXTRA_EXT_ID, 0)
        dsId = intent.getIntExtra(EXTRA_DS_ID, 0)
        winId = intent.getIntExtra(EXTRA_WIN_ID, 0)
        extSource = if (extId > 0) payloadStore[extId] else null
        dsSource = if (dsId > 0) payloadStore[dsId] else null
        if (winId > 0) live[winId] = this

        setContentView(R.layout.activity_web_window)
        applyImmersive()
        setupFab()

        val w = findViewById<WebView>(R.id.webwin_view)
        web = w
        // UA 不设置（与主窗 WebPane 一致）
        w.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            setSupportZoom(false)
        }
        // 页面信封 → 主引擎（JS 线程回调，MethodChannel 须主线程）
        w.addJavascriptInterface(JsIface(), "__dsNative")
        // 不拦 URL（纯浏览定位）；不支持多窗（默认）——target=_blank 当前窗打开
        w.webViewClient = object : WebViewClient() {
            override fun onPageStarted(view: WebView?, url: String?, favicon: android.graphics.Bitmap?) {
                // shim/ds.js 赶早注入（页面 head polyfill 探测 window.fm）；
                // ds.js/shim/ext 全幂等，后续时机补注无害
                injectAll(view)
            }

            override fun onPageFinished(view: WebView?, url: String?) {
                injectAll(view)
            }

            // SPA 路由/JS cookie 挑战跳转补注（WebBooster 同款契约）
            override fun doUpdateVisitedHistory(view: WebView?, url: String?, isReload: Boolean) {
                injectAll(view)
            }
        }
        w.webChromeClient = object : WebChromeClient() {
            override fun onProgressChanged(view: WebView?, newProgress: Int) {
                // onPageStarted 的 evaluateJavascript 可能落旧文档——
                // 早期进度再补一脚（幂等）；挑战站 onLoadStop 可能永不来
                if (newProgress >= 10) injectAll(view)
            }
        }
        // 最近任务卡片区分（同 affinity 多卡片默认同名）
        setTaskDescription(
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P)
                ActivityManager.TaskDescription.Builder()
                    .setLabel("$sourceName · DsPlayer").build()
            else
                @Suppress("DEPRECATION")
                ActivityManager.TaskDescription("$sourceName · DsPlayer")
        )
        w.loadUrl(url)
    }

    /// 沉浸全屏（IMMERSIVE_STICKY：划出系统栏短暂显示后自动隐藏）
    private fun applyImmersive() {
        @Suppress("DEPRECATION")
        window.decorView.systemUiVisibility =
            (View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
                or View.SYSTEM_UI_FLAG_FULLSCREEN
                or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION
                or View.SYSTEM_UI_FLAG_LAYOUT_STABLE
                or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
                or View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION)
    }

    private fun setupFab() {
        findViewById<ImageButton>(R.id.webwin_fab).setOnClickListener { fab ->
            val pm = PopupMenu(this, fab)
            pm.menu.add(0, 1, 0, "刷新")
            pm.menu.add(0, 2, 1, "复制链接")
            pm.menu.add(0, 3, 2, "关闭窗口")
            pm.setOnMenuItemClickListener { mi ->
                when (mi.itemId) {
                    1 -> web?.reload()
                    2 -> copyCurrentUrl()
                    3 -> closeToMain()
                }
                true
            }
            pm.show()
        }
    }

    /// 关窗统一出口：先拉主任务前台再 finishAndRemoveTask（卡片一并移除
    /// 防残留卡片复活空壳窗口）——裸 finish 落到「栈下方任务」（中途回过
    /// 桌面就落桌面，用户实锤）
    fun closeToMain() {
        try {
            if (mainTaskId >= 0) {
                val am = getSystemService(ACTIVITY_SERVICE) as ActivityManager
                am.moveTaskToFront(mainTaskId, ActivityManager.MOVE_TASK_WITH_HOME)
            }
        } catch (_: Exception) {
        }
        finishAndRemoveTask()
    }

    private fun copyCurrentUrl() {
        val url = web?.url ?: return
        val cm = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        cm.setPrimaryClip(ClipData.newPlainText("url", url))
        Toast.makeText(applicationContext, "已复制链接", Toast.LENGTH_SHORT).show()
    }

    /// shim + ds.js + ext 三件注入（全幂等：__dsWinShim/__dsInjected/
    /// __dsBooster 各自守卫——与主窗 WebBooster 契约一致）
    private fun injectAll(view: WebView?) {
        view ?: return
        view.evaluateJavascript(shimJs, null)
        dsSource?.let { view.evaluateJavascript(it, null) }
        extSource?.let { view.evaluateJavascript(it, null) }
    }

    // ============ MainActivity 回程入口（主线程调用） ============

    /// 信封处理结果 → 页面 Promise resolve。resultJson 是 JSON 文本，
    /// 再转义为 JS 字符串字面量（__dsResolve 内部 JSON.parse）
    fun bridgeResult(callId: Int, resultJson: String) {
        val w = web ?: return
        val literal = resultJson
            .replace("\\", "\\\\")
            .replace("\"", "\\\"")
            .replace("\n", "\\n")
            .replace("\r", "\\r")
        w.evaluateJavascript("__dsResolve($callId, \"$literal\")", null)
    }

    /// 远端求值（resolver 回查）：__dsEval Promise-aware，结果经
    /// __dsNative.evalResult → sendEvalResult 回主引擎
    fun evalJs(evalId: Int, js: String) {
        val w = web ?: return
        val expr = js
            .replace("\\", "\\\\")
            .replace("\"", "\\\"")
            .replace("\n", "\\n")
            .replace("\r", "\\r")
        w.evaluateJavascript("window.__dsEval && __dsEval($evalId, \"$expr\")", null)
    }

    fun goBack() {
        val w = web
        if (w != null && w.canGoBack()) w.goBack() else closeToMain()
    }

    fun toast(msg: String) {
        Toast.makeText(applicationContext, msg, Toast.LENGTH_SHORT).show()
    }

    // ============ BACK 三层（全屏页同款） ============

    /// ①window.__dsBack() 征求（页面自消化，250ms 超时兜底防 JS 卡死）
    /// ②WebView 历史 goBack ③finish 关窗
    @Suppress("DEPRECATION")
    override fun onBackPressed() {
        val w = web
        if (w == null) {
            super.onBackPressed()
            return
        }
        val settled = AtomicBoolean(false)
        val navChain = {
            if (settled.compareAndSet(false, true)) {
                if (w.canGoBack()) w.goBack() else closeToMain()
            }
        }
        w.evaluateJavascript("window.__dsBack && window.__dsBack()") { result ->
            if ("true" == result) {
                // 页面自消化（TV 页关弹层等）——只占位防 navChain
                settled.compareAndSet(false, true)
            } else {
                navChain()
            }
        }
        mainHandler.postDelayed(navChain, 250)
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        // 退出沉浸（弹窗/划系统栏）后重挂
        if (hasFocus) applyImmersive()
    }

    override fun onResume() {
        super.onResume()
        dispatchLifecycle("dsforeground")
    }

    override fun onStop() {
        super.onStop()
        dispatchLifecycle("dsbackground")
    }

    /// 前后台事件直发页面（与主窗 dsforeground/dsbackground 同语义；
    /// 窗口自身生命周期自查，不经主引擎）
    private fun dispatchLifecycle(name: String) {
        web?.evaluateJavascript("__dsDispatch && __dsDispatch(\"$name\", {})", null)
    }

    override fun onDestroy() {
        aliveCount--
        // 静态表脚本不清（companion 注释：残留卡片复活窗口仍需 ds.js/ext）
        if (winId > 0) {
            live.remove(winId)
            // 仅用户主动关窗才摘 Dart 桥条目/哨兵（isFinishing=true）；
            // 系统回收（isFinishing=false）条目保留——重建 onCreate 后桥
            // 立即恢复可用，不报 'window gone'
            if (isFinishing) sendWindowGone(winId)
        }
        web?.destroy()
        web = null
        super.onDestroy()
    }

    /// JS interface（页面 → 原生）：信封转发主引擎 + 远端求值结果回程
    private inner class JsIface {
        @JavascriptInterface
        fun call(callId: Int, name: String, argsJson: String) {
            mainHandler.post { sendBridgeCall(winId, callId, name, argsJson) }
        }

        @JavascriptInterface
        fun evalResult(evalId: Int, json: String) {
            mainHandler.post { sendEvalResult(evalId, json) }
        }
    }
}
