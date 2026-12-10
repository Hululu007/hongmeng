package com.duoyuan.heying

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.widget.Toast

/** 后台播放前台服务：锁屏/切后台保活（听歌场景）。
 *  网关在跑时通知显示「网关运行中 + LAN 地址」并带复制按钮（2026-10-13
 *  用户要求）；地址由 Dart 侧 start 时快照传入（gw extra），端口漂移
 *  不做动态刷新，下次 stop/start 自然重建。复制按钮经 PendingIntent.
 *  getService 回到本 service 的 onStartCommand（显式广播到动态 receiver
 *  在 O+ 不可靠，且省掉注册/注销生命周期） */
class BackgroundPlayService : Service() {

    private var gatewayUrl: String? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // 复制地址 action（通知按钮；service 与通知共存亡，此时必在前台）
        if (intent?.action == ACTION_COPY) {
            intent.getStringExtra("url")?.let { copyToClipboard(it) }
            return START_STICKY
        }
        gatewayUrl = intent?.getStringExtra("gw")?.takeIf { it.isNotEmpty() }
        val notification = buildNotification()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(1, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
        } else {
            startForeground(1, notification)
        }
        return START_STICKY
    }

    private fun copyToClipboard(url: String) {
        val cm = getSystemService(CLIPBOARD_SERVICE) as ClipboardManager
        cm.setPrimaryClip(ClipData.newPlainText("gateway", url))
        Toast.makeText(applicationContext, "已复制 $url", Toast.LENGTH_SHORT).show()
    }

    private fun buildNotification(): Notification {
        val channelId = "background_play"
        val manager = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(
                NotificationChannel(
                    channelId, "后台播放", NotificationManager.IMPORTANCE_LOW,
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
        val gw = gatewayUrl
        if (gw != null) {
            // 网关形态：地址全文展示（BigText 展开态完整可见）+ 复制按钮
            builder
                .setContentTitle("网关运行中")
                .setContentText(gw)
                .setStyle(Notification.BigTextStyle().bigText(gw))
                .addAction(copyAction(gw))
        } else {
            builder
                .setContentTitle("DsPlayer")
                .setContentText("正在后台播放")
        }
        return builder
            .setSmallIcon(R.drawable.ic_notification)
            .setOngoing(true)
            .build()
    }

    /** 复制地址 action：startService 回到自身（服务已在跑，幂等重发 onStartCommand） */
    private fun copyAction(url: String): Notification.Action {
        val pi = PendingIntent.getService(
            this, 0,
            Intent(this, BackgroundPlayService::class.java)
                .setAction(ACTION_COPY)
                .putExtra("url", url),
            // FLAG_IMMUTABLE：S+ 强制，低位版本传了无害
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return Notification.Action.Builder(
            R.drawable.ic_copy, "复制地址", pi,
        ).build()
    }

    private companion object {
        const val ACTION_COPY = "com.duoyuan.heying.COPY_GW"
    }
}
