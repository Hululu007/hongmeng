package com.dsplayer.plugin.bundle

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.Gravity
import android.view.View
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast
import java.io.File

/**
 * 插件整合包安装器（docs/plugin/PLUGIN-BUNDLE-DESIGN.md）。
 *
 * 固定全家桶：assets/plugins/ 下 5 个子插件 APK + 2 个资源 zip（构建脚本从各插件工程产物复制）。
 * 状态纯派生（不持安装状态机）：每行按「设备已装版本 vs 内置版本 + 签名」实时推导，
 * 版本共存规则 = 设备版更高/相同一律跳过（用户拍板「哪个版本高用哪个」）。
 */
class MainActivity : Activity() {

    private class BundleItem(val file: String, val pkg: String, val name: String)

    private class Row(val item: BundleItem) {
        var apkCache: File? = null        // assets 拷出到 cacheDir 的内置 APK（null = 缺失/损坏）
        var archiveVersion: String? = null
        var signatureMismatch = false
        var failMsg: String? = null       // 最近一次安装失败文案（成功后清除）
        // 本进程内显式完成标记：SUCCESS 回调时刻 PM 数据库可见性有延迟（MIUI 实锤，
        // 症状=串联永远重装第一个），推进队列禁走 getPackageInfo 即时重查
        var done = false
        var pendingSent = false           // PENDING_USER_ACTION 防重：部分 ROM 双发该回调
        lateinit var titleView: TextView
        lateinit var statusView: TextView
        lateinit var button: Button
    }

    private companion object {
        // 固定清单（构建期决定，新增插件 = 此处 + 打包脚本各加一行）
        val ITEMS = listOf(
            BundleItem("mpv.apk", "com.dsplayer.plugin.mpv", "MPV 内核"),
            BundleItem("python.apk", "com.dsplayer.plugin.python", "Python 引擎"),
            BundleItem("qjs.apk", "com.dsplayer.plugin.qjs", "QJS 引擎"),
            BundleItem("ijk.apk", "com.dsplayer.plugin.ijk", "IJK 内核"),
            BundleItem("agent.apk", "com.dsplayer.plugin.agent", "Agent UI"),
        )
        const val ACTION_INSTALL_CALLBACK = "com.dsplayer.plugin.bundle.INSTALL_CALLBACK"
    }

    private val rows = ITEMS.map { Row(it) }
    private lateinit var listColumn: LinearLayout
    private lateinit var installAllBtn: Button
    private lateinit var uninstallBtn: Button
    private var chainRunning = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(buildUi())
        registerReceiver(
            callbackReceiver,
            IntentFilter(ACTION_INSTALL_CALLBACK),
            if (Build.VERSION.SDK_INT >= 33) Context.RECEIVER_NOT_EXPORTED else 0,
        )
    }

    override fun onResume() {
        super.onResume()
        refresh()
    }

    override fun onDestroy() {
        super.onDestroy()
        // targetSdk 34+ 动态 receiver 必须显式注销，否则 LeakDetector 崩
        unregisterReceiver(callbackReceiver)
    }

    // ---- 状态派生 ----

    private fun installedInfo(pkg: String): PackageInfo? = try {
        @Suppress("DEPRECATION")
        packageManager.getPackageInfo(pkg, PackageManager.GET_SIGNATURES)
    } catch (e: Exception) {
        null
    }

    /** assets → cacheDir 拷贝（大小一致跳过）。STORED asset 才有 openFd；损坏抛异常返回 null。 */
    private fun ensureCacheApk(row: Row): File? {
        row.apkCache?.let { return it.takeIf { f -> f.exists() } }
        val dst = File(cacheDir, "plugins/${row.item.file}")
        return try {
            dst.parentFile?.mkdirs()
            assets.openFd("plugins/${row.item.file}").use { afd ->
                if (!dst.exists() || dst.length() != afd.length) {
                    afd.createInputStream().use { input ->
                        dst.outputStream().use { input.copyTo(it) }
                    }
                }
            }
            dst.also { row.apkCache = it }
        } catch (e: Exception) {
            android.util.Log.e("BundleInstall", "内置包缺失/损坏: ${row.item.file}", e)
            null
        }
    }

    private fun isPending(row: Row): Boolean {
        if (row.done || row.apkCache == null) return false
        val installed = installedInfo(row.item.pkg) ?: return true
        if (compareVersions(installed.versionName, row.archiveVersion) >= 0) return false
        return !row.signatureMismatch
    }

    private fun statusText(row: Row): String {
        if (row.apkCache == null) return "内置包损坏"
        val installed = installedInfo(row.item.pkg)
        // done 但 PM 可见性未跟上（回调刚到）：按已就位显示，避免闪「未安装」
        if (row.done && installed == null) return "✓ 已就位 ${row.archiveVersion}"
        row.failMsg?.let { return it }
        if (installed == null) return "未安装 · 内置 ${row.archiveVersion}"
        return when (compareVersions(installed.versionName, row.archiveVersion)) {
            0 -> "✓ 已就位 ${installed.versionName}"
            in 1..Int.MAX_VALUE -> "设备版本更新（${installed.versionName}），跳过内置 ${row.archiveVersion}"
            else ->
                if (row.signatureMismatch) "签名不一致，请先卸载旧版 ${installed.versionName}"
                else "可升级 ${installed.versionName} → ${row.archiveVersion}"
        }
    }

    private fun refresh() {
        val pm = packageManager
        var pendingCount = 0
        var settledCount = 0
        for (row in rows) {
            val apk = ensureCacheApk(row)
            val archive = apk?.let {
                @Suppress("DEPRECATION")
                pm.getPackageArchiveInfo(it.absolutePath, PackageManager.GET_SIGNATURES)
            }
            row.apkCache = apk
            row.archiveVersion = archive?.versionName
            val installed = installedInfo(row.item.pkg)
            row.signatureMismatch = installed != null && archive != null &&
                compareVersions(installed.versionName, row.archiveVersion) < 0 &&
                !sameSignature(installed, archive)
            if (isPending(row)) pendingCount++ else settledCount++
            if (::listColumn.isInitialized) {
                row.titleView.text = "${row.item.name}  v${row.archiveVersion ?: "?"}"
                row.statusView.text = statusText(row)
                row.button.visibility = if (row.apkCache == null || row.done) View.GONE else View.VISIBLE
                row.button.isEnabled = isPending(row) && !chainRunning
                row.button.text = if (row.failMsg != null) "重试" else "安装"
            }
        }
        if (!::installAllBtn.isInitialized) return
        installAllBtn.isEnabled = pendingCount > 0 && !chainRunning
        installAllBtn.text = if (chainRunning) "安装中…" else "全部安装"
        uninstallBtn.visibility = if (settledCount == rows.size && !chainRunning) View.VISIBLE else View.GONE
    }

    // ---- 安装链路 ----

    private fun startInstallAll() {
        if (!ensureInstallPermission()) return
        rows.forEach {
            it.failMsg = null
            it.pendingSent = false
            // done 不清：装完的项不因重开串联而重装（与 PM 延迟可见性无关的确定性状态）
        }
        chainRunning = true
        refresh()
        installNext()
    }

    private fun installSingle(row: Row) {
        if (!ensureInstallPermission()) return
        row.failMsg = null
        chainRunning = false // 单装不串联
        installOne(row)
        refresh()
    }

    private fun installNext() {
        if (!chainRunning) return
        val next = rows.firstOrNull { isPending(it) }
        if (next == null) {
            chainRunning = false
            refresh()
            return
        }
        installOne(next)
        refresh()
    }

    private fun installOne(row: Row) {
        val apk = row.apkCache ?: run { row.failMsg = "内置包损坏"; return }
        try {
            val installer = packageManager.packageInstaller
            val sessionId = installer.createSession(
                PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
            )
            val session = installer.openSession(sessionId)
            try {
                // write → flush → close → session.fsync()：close 不保证落盘，弱存储上
                // 偶发安装失败，官方要求显式 fsync（docs/plugin/PLUGIN-BUNDLE-DESIGN.md §七）
                val out = session.openWrite(row.item.file, 0, apk.length())
                try {
                    apk.inputStream().use { it.copyTo(out) }
                    out.flush()
                    session.fsync(out)
                } finally {
                    out.close()
                }
                // 显式 setPackage：API 36 上隐式 intent 的 PendingIntent 直接抛异常
                val cb = Intent(ACTION_INSTALL_CALLBACK)
                    .setPackage(packageName)
                    .putExtra("pkg", row.item.pkg)
                val pi = PendingIntent.getBroadcast(
                    this, row.item.pkg.hashCode(), cb, PendingIntent.FLAG_MUTABLE
                )
                session.commit(pi.intentSender)
            } catch (e: Exception) {
                session.abandon()
                throw e
            } finally {
                session.close()
            }
        } catch (e: Exception) {
            chainRunning = false
            row.failMsg = "发起安装失败：${e.message}"
        }
    }

    private val callbackReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val pkg = intent.getStringExtra("pkg") ?: return
            val row = rows.firstOrNull { it.item.pkg == pkg } ?: return
            when (intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
                PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                    // 系统确认页 intent 必须由我们 startActivity 才会弹出；
                    // 部分 ROM 对同一 session 双发 PENDING，防重避免确认页叠加
                    if (row.pendingSent) return
                    extraIntent(intent)?.let {
                        row.pendingSent = true
                        it.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(it)
                    }
                }
                PackageInstaller.STATUS_SUCCESS -> {
                    // 显式标记完成：此刻 getPackageInfo 可能还查不到（MIUI PM
                    // 可见性延迟实锤），靠重查推进会死循环重装第一项
                    row.done = true
                    row.pendingSent = false
                    installNext() // chainRunning=false 时内部直接返回（单装不串联）
                    refresh()
                }
                PackageInstaller.STATUS_FAILURE_ABORTED -> {
                    // 用户在确认页取消：该项回待装，串联停止（尊重意图）
                    chainRunning = false
                    row.pendingSent = false
                    refresh()
                }
                else -> {
                    chainRunning = false
                    row.pendingSent = false
                    row.failMsg = failText(
                        intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
                    )
                    refresh()
                }
            }
        }
    }

    private fun extraIntent(intent: Intent): Intent? =
        @Suppress("DEPRECATION")
        if (Build.VERSION.SDK_INT >= 33) {
            intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
        } else {
            intent.getParcelableExtra(Intent.EXTRA_INTENT)
        }

    private fun failText(status: Int): String = when (status) {
        PackageInstaller.STATUS_FAILURE_BLOCKED -> "被系统拦截"
        PackageInstaller.STATUS_FAILURE_INVALID -> "内置包损坏"
        PackageInstaller.STATUS_FAILURE_CONFLICT -> "与已装版本冲突"
        PackageInstaller.STATUS_FAILURE_STORAGE -> "存储空间不足"
        else -> "安装失败（code=$status）"
    }

    /** API 26+ 逐包授权；24/25 还是全局「未知来源」时代，视为已授权。 */
    private fun ensureInstallPermission(): Boolean {
        if (Build.VERSION.SDK_INT < 26) return true
        if (packageManager.canRequestPackageInstalls()) return true
        startActivity(
            Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:$packageName")
            )
        )
        Toast.makeText(this, "请先允许本应用安装未知应用，返回后重试", Toast.LENGTH_LONG).show()
        return false
    }

    private fun uninstallSelf() {
        startActivity(Intent(Intent.ACTION_DELETE, Uri.parse("package:$packageName")))
    }

    // ---- 工具 ----

    private fun compareVersions(a: String?, b: String?): Int {
        val pa = (a ?: "0").split('.').map { it.trim().toIntOrNull() ?: 0 }
        val pb = (b ?: "0").split('.').map { it.trim().toIntOrNull() ?: 0 }
        for (i in 0 until maxOf(pa.size, pb.size)) {
            val cmp = pa.getOrElse(i) { 0 }.compareTo(pb.getOrElse(i) { 0 })
            if (cmp != 0) return cmp
        }
        return 0
    }

    @Suppress("DEPRECATION")
    private fun sameSignature(installed: PackageInfo, archive: PackageInfo): Boolean {
        val s1 = installed.signatures?.firstOrNull() ?: return true // 拿不到签名不拦，交给系统装时判
        val s2 = archive.signatures?.firstOrNull() ?: return true
        return s1.toCharsString() == s2.toCharsString()
    }

    // ---- UI（代码构建，零布局文件） ----

    private fun dp(v: Int): Int = (v * resources.displayMetrics.density).toInt()

    private fun buildUi(): View {
        val root = ScrollView(this)
        val col = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(20), dp(16), dp(20), dp(24))
        }
        root.addView(col)

        fun text(s: String, size: Float, dim: Boolean = false): TextView =
            TextView(this).apply {
                text = s; textSize = size
                setPadding(0, dp(8), 0, dp(8))
                if (dim) alpha = 0.65f
            }

        col.addView(text("一键安装全部插件", 20f))
        col.addView(text("点击「全部安装」后，请在系统弹出的确认页逐个点「安装」。设备上已装且不落后的项会自动跳过。", 13f, dim = true))

        installAllBtn = Button(this).apply {
            text = "全部安装"
            setOnClickListener { startInstallAll() }
        }
        col.addView(
            installAllBtn,
            LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT)
                .apply { setMargins(0, dp(8), 0, dp(8)) }
        )

        listColumn = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        col.addView(listColumn)
        for (row in rows) {
            val card = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(0, dp(12), 0, dp(12))
            }
            row.titleView = text("", 16f).also { card.addView(it) }
            row.statusView = text("", 13f, dim = true).also { card.addView(it) }
            row.button = Button(this).apply { text = "安装" }
            row.button.setOnClickListener { installSingle(row) }
            card.addView(row.button)
            listColumn.addView(card)
        }

        uninstallBtn = Button(this).apply {
            text = "全部就位 · 卸载本安装器"
            visibility = View.GONE
            setOnClickListener { uninstallSelf() }
        }
        col.addView(
            uninstallBtn,
            LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT)
                .apply { setMargins(0, dp(16), 0, 0) }
        )
        col.addView(text("卸载整合包不影响已安装的插件。", 12f, dim = true).apply { gravity = Gravity.CENTER })
        return root
    }
}
