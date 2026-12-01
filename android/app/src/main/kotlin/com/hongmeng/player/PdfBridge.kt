package com.hongmeng.player

import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors

/// PDF 渲染桥（TEXT-PREVIEW-ACTION-DESIGN §五，channel dsplayer/pdf）：
/// Android 系统 PdfRenderer 按页渲 PNG，零外部依赖（API 21+）。
/// PdfRenderer 非线程安全 → 单线程 executor 串行化全部调用；
/// MethodChannel result 必须主线程回调 → 统一 main.post。
object PdfBridge {
    private val exec = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    private var pfd: ParcelFileDescriptor? = null
    private var renderer: PdfRenderer? = null

    /// 单页位图任一边上限（防超大页 OOM；Dart 侧 scale 已按视口算，此为硬闸）
    private const val MAX_DIM = 4096

    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, "dsplayer/pdf").setMethodCallHandler { call, result ->
            when (call.method) {
                "open" -> {
                    val path = call.argument<String>("path") ?: ""
                    exec.execute {
                        try {
                            closeLocked()
                            val d = ParcelFileDescriptor.open(
                                File(path), ParcelFileDescriptor.MODE_READ_ONLY
                            )
                            val r = PdfRenderer(d)
                            synchronized(this) { pfd = d; renderer = r }
                            main.post { result.success(r.pageCount) }
                        } catch (e: Exception) {
                            main.post { result.error("OPEN_FAIL", e.message, null) }
                        }
                    }
                }
                "render" -> {
                    val index = call.argument<Int>("index") ?: 0
                    val scale = (call.argument<Double>("scale") ?: 2.0).toFloat()
                    exec.execute {
                        try {
                            val r = synchronized(this) { renderer }
                                ?: throw IllegalStateException("not opened")
                            if (index < 0 || index >= r.pageCount) {
                                throw IndexOutOfBoundsException("page $index/${r.pageCount}")
                            }
                            var s = scale
                            val page = r.openPage(index)
                            // 超上限按比例降 scale（保持宽高比）
                            if (page.width * s > MAX_DIM) s = MAX_DIM.toFloat() / page.width
                            if (page.height * s > MAX_DIM) s = MAX_DIM.toFloat() / page.height
                            val w = (page.width * s).toInt().coerceAtLeast(1)
                            val h = (page.height * s).toInt().coerceAtLeast(1)
                            val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
                            bmp.eraseColor(Color.WHITE)
                            page.render(bmp, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                            page.close()
                            val out = ByteArrayOutputStream()
                            bmp.compress(Bitmap.CompressFormat.PNG, 0, out)
                            bmp.recycle()
                            main.post { result.success(out.toByteArray()) }
                        } catch (e: Exception) {
                            main.post { result.error("RENDER_FAIL", e.message, null) }
                        }
                    }
                }
                "close" -> {
                    exec.execute {
                        closeLocked()
                        main.post { result.success(true) }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun closeLocked() {
        try {
            synchronized(this) {
                try { renderer?.close() } catch (_: Exception) {}
                try { pfd?.close() } catch (_: Exception) {}
                renderer = null
                pfd = null
            }
        } catch (_: Exception) {}
    }
}
