package com.hongmeng.player.widget

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.widget.RemoteViews
import com.hongmeng.player.MainActivity
import com.hongmeng.player.R

/**
 * 鸿蒙桌面小部件「八卦胶片卷」（用户 2026-12-01 批准的动态方案之三）：
 * 桌面图标本体是静态定稿（系统不给第三方桌面图标动画通道），小部件是
 * 唯一能在桌面真动的形态——胶片环以 12 帧步进旋转（每帧 30°、约
 * 0.7 秒一帧，整圈约 8.4 秒），点按打开 App。
 *
 * 实际形态与限制（如实登记，勿当连续动画宣传）：
 * - 帧是预合成整图（底层＋环层旋转合成，tools/gen_bagua_reel_source.py
 *   的 frames 产物 reel_frame_00..11），RemoteViews 无图层合成，只能整图换帧；
 * - 步进帧动画不是 60fps 连续旋转：每帧跳变 30°，观感是「一格一格转」；
 * - 帧推进靠本 Provider 进程内的 Handler 自驱（updatePeriodMillis 的
 *   系统下限 30 分钟，撑不起动画）。进程被系统回收后停转，停在当前帧
 *   （仍是完整图标图，不黑不缺）；下次 onUpdate/onEnabled（桌面重绘、
 *   重新添加小部件、重启）自动续转；
 * - 帧序号落 SharedPreferences，进程重启后从断点续帧不回零。
 */
class ReelWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        for (id in appWidgetIds) render(context, appWidgetManager, id)
        startTicker(context)
    }

    override fun onEnabled(context: Context) {
        startTicker(context)
    }

    override fun onDisabled(context: Context) {
        stopTicker()
    }

    companion object {
        private const val PREFS = "reel_widget"
        private const val KEY_FRAME = "frame"
        private const val TICK_MS = 700L

        /** 12 帧整图（每帧环层转 30°），直引 R.drawable 防 R8/资源裁剪误伤。 */
        private val FRAMES = intArrayOf(
            R.drawable.reel_frame_00, R.drawable.reel_frame_01,
            R.drawable.reel_frame_02, R.drawable.reel_frame_03,
            R.drawable.reel_frame_04, R.drawable.reel_frame_05,
            R.drawable.reel_frame_06, R.drawable.reel_frame_07,
            R.drawable.reel_frame_08, R.drawable.reel_frame_09,
            R.drawable.reel_frame_10, R.drawable.reel_frame_11,
        )

        private val handler = Handler(Looper.getMainLooper())
        private var ticking = false

        private fun frameOf(context: Context): Int =
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .getInt(KEY_FRAME, 0) % FRAMES.size

        private fun render(
            context: Context,
            appWidgetManager: AppWidgetManager,
            appWidgetId: Int,
        ) {
            val views = RemoteViews(context.packageName, R.layout.widget_reel)
            views.setImageViewResource(
                R.id.reel_image, FRAMES[frameOf(context)],
            )
            val launch = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            val pending = PendingIntent.getActivity(
                context, 0, launch,
                PendingIntent.FLAG_UPDATE_CURRENT or
                    PendingIntent.FLAG_IMMUTABLE,
            )
            views.setOnClickPendingIntent(R.id.reel_image, pending)
            appWidgetManager.updateAppWidget(appWidgetId, views)
        }

        private fun startTicker(context: Context) {
            if (ticking) return
            ticking = true
            val appContext = context.applicationContext
            val runnable = object : Runnable {
                override fun run() {
                    if (!ticking) return
                    val prefs = appContext.getSharedPreferences(
                        PREFS, Context.MODE_PRIVATE,
                    )
                    val next = (prefs.getInt(KEY_FRAME, 0) + 1) % FRAMES.size
                    prefs.edit().putInt(KEY_FRAME, next).apply()
                    val mgr = AppWidgetManager.getInstance(appContext)
                    val ids = mgr.getAppWidgetIds(
                        ComponentName(appContext, ReelWidgetProvider::class.java),
                    )
                    if (ids.isEmpty()) {
                        ticking = false
                        return
                    }
                    for (id in ids) render(appContext, mgr, id)
                    handler.postDelayed(this, TICK_MS)
                }
            }
            handler.postDelayed(runnable, TICK_MS)
        }

        private fun stopTicker() {
            ticking = false
            handler.removeCallbacksAndMessages(null)
        }
    }
}
