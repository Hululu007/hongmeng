package com.duoyuan.heying

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.os.Build
import android.os.IBinder
import android.widget.Toast

/**
 * 用户自定义服务前台承载（docs/plugin/SERVICES-DESIGN.md §四）：keepAlive 服务
 * 的进程句柄挂到常驻通知，app 划掉后台/Activity 销毁后子进程随本前台服务
 * 存活，下次打开 app 由 Dart 侧 PID 复验收养。
 *
 * 通知形态（2026-10-13 用户要求升级）：标题「DsPlayer 运行中 · 插件 N ·
 * 服务 M」；网关在跑时正文显网关 LAN 地址并带复制按钮（PendingIntent.
 * getService 回 onStartCommand 处理——显式广播到动态 receiver 在 O+
 * 不可靠，且省掉注册/注销生命周期），网关未跑回落原文案。
 *
 * 「全部停止」action 在本服务内原生执行（SIGTERM 杀 Dart 侧登记的 pid 列表）：
 * 此时 Flutter engine 可能已销毁（后台被杀、engine 回收），走 Dart 通道不可靠；
 * pid 列表随每次 start/update 调用刷新（companion 静态字段）。engine 若仍存活
 * 会同时收到 DEBUG 广播同步 UI；engine 已死则下次冷启动 PID 复验自愈。
 */
class ServiceHostService : Service() {

    private var gatewayUrl: String? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP_ALL) {
            for (pid in latestPids) {
                try {
                    android.os.Process.killProcess(pid)
                } catch (_: Exception) {
                }
            }
            latestPids = emptyArray()
            // engine 存活时同步 Dart 侧状态（receiver 未注册则广播静默丢弃）
            try {
                sendBroadcast(Intent("com.duoyuan.heying.DEBUG")
                    .setPackage(packageName)
                    .putExtra("action", "services")
                    .putExtra("arg", "stopall"))
            } catch (_: Exception) {
            }
            stopForeground(true)
            stopSelf()
            return START_NOT_STICKY
        }
        if (intent?.action == ACTION_COPY_GW) {
            // 复制网关地址（通知按钮；服务与通知共存亡，此时必在前台）
            intent.getStringExtra("url")?.let { url ->
                val cm = getSystemService(CLIPBOARD_SERVICE) as ClipboardManager
                cm.setPrimaryClip(ClipData.newPlainText("gateway", url))
                Toast.makeText(applicationContext, "已复制 $url", Toast.LENGTH_SHORT).show()
            }
            return START_STICKY
        }
        val count = intent?.getIntExtra("count", 0) ?: 0
        // 占端口统计（Dart 侧口径：运行中且声明端口的服务数 + 引用插件数）
        val services = intent?.getIntExtra("services", -1) ?: -1
        val plugins = intent?.getIntExtra("plugins", -1) ?: -1
        gatewayUrl = intent?.getStringExtra("gw")?.takeIf { it.isNotEmpty() }
        val pids = intent?.getIntegerArrayListExtra("pids")?.toTypedArray()
            ?: emptyArray()
        latestPids = pids
        startForeground(1, buildNotification(count, services, plugins))
        return START_STICKY
    }

    private fun buildNotification(count: Int, services: Int, plugins: Int): Notification {
        val channelId = "service_host"
        val manager = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(
                NotificationChannel(
                    channelId, "DsPlayer 服务", NotificationManager.IMPORTANCE_LOW,
                ),
            )
        }
        val builder =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(this, channelId)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(this)
            }
        // 点击通知回插件中心服务页（落 app 主任务；主壳会恢复用户所在位置）
        val contentIntent = PendingIntent.getActivity(
            this, 0,
            Intent(this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val stopIntent = PendingIntent.getService(
            this, 1,
            Intent(this, ServiceHostService::class.java).setAction(ACTION_STOP_ALL),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val title = if (services >= 0 && plugins >= 0) {
            "DsPlayer 运行中 · 插件 $plugins · 服务 $services"
        } else {
            "DsPlayer 服务运行中 · $count 个"
        }
        val gw = gatewayUrl
        builder
            .setContentTitle(title)
            // 网关在跑：正文直显「网关运行中 + 地址」（BigText 展开态完整
            // 可见，长地址折叠态截断但展开即全文）；未跑回落原文案
            .setContentText(gw?.let { "网关运行中：$it" } ?: "服务在后台持续运行，点按管理")
            .setSmallIcon(R.drawable.ic_notification)
            .setOngoing(true)
            .setContentIntent(contentIntent)
            .addAction(0, "全部停止", stopIntent)
        if (gw != null) {
            builder
                .setStyle(Notification.BigTextStyle().bigText("网关运行中：$gw"))
                .addAction(copyAction(gw))
        }
        return builder.build()
    }

    /** 复制地址 action：startService 回到自身（服务已在跑，幂等重发 onStartCommand） */
    private fun copyAction(url: String): Notification.Action {
        val pi = PendingIntent.getService(
            this, 2,
            Intent(this, ServiceHostService::class.java)
                .setAction(ACTION_COPY_GW)
                .putExtra("url", url),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return Notification.Action.Builder(
            R.drawable.ic_copy, "复制地址", pi,
        ).build()
    }

    companion object {
        const val ACTION_STOP_ALL = "com.duoyuan.heying.services.STOP_ALL"
        const val ACTION_COPY_GW = "com.duoyuan.heying.services.COPY_GW"

        /// 最近一次 Dart 侧登记的 keepAlive 存活 pid（随 start/update 刷新）
        var latestPids: Array<Int> = emptyArray()
    }
}
