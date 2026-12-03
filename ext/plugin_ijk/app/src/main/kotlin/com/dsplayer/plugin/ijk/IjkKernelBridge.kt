package com.dsplayer.plugin.ijk

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.view.Surface
import com.hongmeng.player.kernel_bridge.IKernelBridge
import com.hongmeng.player.kernel_bridge.IKernelEventSink
import tv.danmaku.ijk.media.player.IMediaPlayer
import tv.danmaku.ijk.media.player.IjkLibLoader
import tv.danmaku.ijk.media.player.IjkMediaPlayer

/**
 * IJK 内核桥实现（docs/player/BRIDGE-KERNEL-DESIGN.md）。
 *
 * 一个桥实例 = 主槽一个 IjkMediaPlayer（setDataSource 前 reset 复用；
 * release 后置 null，下次 setDataSource 懒重建）；预加载三法接入后
 * 另有预备槽一个（prepareNext 建、commitPrepared 整槽升主、
 * releasePrepared/直调 setDataSource 时丢弃）。native 三件套（libijkffmpeg/
 * libijksdl/libijkplayer）在插件解压目录，System.loadLibrary 搜不到——
 * 经 IjkLibLoader 绝对路径 System.load（loadLibrariesOnce 全局幂等，
 * 带 loader 构造保证 initNative 同源）。
 *
 * 所有 listener 回调在 IJK 自有线程；KernelBridgeHost 的 sink 实现负责
 * post 主线程，桥内不切线程。options 约定（Dart 侧下发）：
 * {hwDecode: bool, isLive: bool}。
 */
class IjkKernelBridge : IKernelBridge {
    private var sink: IKernelEventSink? = null
    private var surface: Surface? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private var nativeLibDir = ""
    private var speed = 1.0f

    // 播放槽（主/预备各一）：预加载三法（prepareNext/commitPrepared/
    // releasePrepared）后桥内可同时持两个 IjkMediaPlayer——主槽在播、
    // 预备槽只 prepare 不出声不发事件，commit 时整槽升主。状态标志
    // 必须随槽走：桥级单份标志会被预备实例的回调污染主实例状态机。
    //
    // IJK 状态机守卫（ijkmp_start_l/pause_l 对非 prepared 态的 start/pause
    // 直接忽略并打 W 日志——Dart 侧 play() 在 prepareAsync 返回后立即调，
    // 彼时仍在 PREPARING，start 必被吞 → prepared 后无人补放，无声无画
    // 实锤。三标志跟踪真实状态：preparing 期间的 play 记 pendingStart，
    // onPrepared 补 start；COMPLETED 态的 start 须先 seekTo(0)（重播语义）
    private class Slot {
        var player: IjkMediaPlayer? = null
        var prepared = false
        var pendingStart = false
        var completed = false
    }

    private var mainSlot = Slot()
    private var nextSlot: Slot? = null

    /** 500ms 位置上报（只跑主槽；prepared 起跑、release/completed 停止） */
    private val positionTick = object : Runnable {
        override fun run() {
            val p = mainSlot.player ?: return
            try {
                sink?.onEvent(
                    mapOf(
                        "type" to "position",
                        "ms" to p.currentPosition,
                        "duration" to p.duration,
                    ),
                )
            } catch (_: Throwable) {}
            mainHandler.postDelayed(this, 500)
        }
    }

    private val libLoader = IjkLibLoader { moduleName ->
        // 模块名 → 插件解压目录绝对路径（nativeLibDir 由 init 注入，
        // init 必须先于任何加载触发——本体 load 流程已保证）
        System.load("$nativeLibDir/lib$moduleName.so")
    }

    override fun init(context: Context, nativeLibDir: String) {
        this.nativeLibDir = nativeLibDir
        IjkMediaPlayer.loadLibrariesOnce(libLoader)
    }

    override fun setEventSink(sink: IKernelEventSink?) {
        this.sink = sink
    }

    /** 按槽建播放器并挂全套 listener。事件转发以「事件发生时该槽是否
     *  主槽」为门（回调内现判）：预备槽在后台只记自己的 prepared 态、
     *  不发一字事件（position/completed 混进主流会污染在播状态机）；
     *  commit 升主后同一 listener 自然开始转发，prepared 由 commit
     *  补发。预备槽 prepare 出错静默自弃（不许毒到在播的主槽）。 */
    private fun createPlayer(slot: Slot): IjkMediaPlayer {
        val p = IjkMediaPlayer(libLoader)
        p.setOnPreparedListener { mp ->
            slot.prepared = true
            try {
                (mp as? IjkMediaPlayer)?.setSpeed(speed)
            } catch (_: Throwable) {}
            if (slot === mainSlot) {
                sink?.onEvent(
                    mapOf(
                        "type" to "prepared",
                        "duration" to (try {
                            mp.duration
                        } catch (_: Throwable) {
                            0L
                        }),
                    ),
                )
                // preparing 期间收到的 play：此处补 start（ijkmp_start_l 在
                // PREPARING 态会忽略调用）
                if (slot.pendingStart) {
                    slot.pendingStart = false
                    try {
                        mp.start()
                        sink?.onEvent(mapOf("type" to "state", "value" to "started"))
                    } catch (e: Throwable) {
                        sink?.onEvent(mapOf("type" to "error", "msg" to "start: $e"))
                    }
                }
                mainHandler.post(positionTick)
            }
        }
        p.setOnCompletionListener {
            slot.completed = true
            if (slot === mainSlot) {
                mainHandler.removeCallbacks(positionTick)
                sink?.onEvent(mapOf("type" to "completed"))
            }
        }
        p.setOnErrorListener { _, what, extra ->
            if (slot === mainSlot) {
                mainHandler.removeCallbacks(positionTick)
                sink?.onEvent(
                    mapOf("type" to "error", "msg" to "what=$what extra=$extra"),
                )
            } else if (nextSlot === slot) {
                // 预备失败：静默丢弃预备项（延迟到主线程释放，避免在
                // ijk 回调线程内 release 自身），并以专用事件知会宿主
                // 清掉预备记账——宿主据此在切集时回落冷起播，而不是
                // 对一个已不存在的预备项发 commit（那会静默无源）。
                // 该事件类型不进宿主播放状态机（无对应处理分支）
                mainHandler.post {
                    if (nextSlot === slot) {
                        releasePrepared()
                        sink?.onEvent(mapOf("type" to "preparedFailed"))
                    }
                }
            }
            true
        }
        p.setOnInfoListener { _, what, _ ->
            if (slot === mainSlot) {
                when (what) {
                    IMediaPlayer.MEDIA_INFO_VIDEO_RENDERING_START ->
                        sink?.onEvent(mapOf("type" to "firstFrame"))
                    IMediaPlayer.MEDIA_INFO_BUFFERING_START ->
                        sink?.onEvent(mapOf("type" to "state", "value" to "bufferingStart"))
                    IMediaPlayer.MEDIA_INFO_BUFFERING_END ->
                        sink?.onEvent(mapOf("type" to "state", "value" to "bufferingEnd"))
                }
            }
            false
        }
        p.setOnVideoSizeChangedListener { _, w, h, _, _ ->
            if (slot === mainSlot) {
                sink?.onEvent(mapOf("type" to "videoSize", "w" to w, "h" to h))
            }
        }
        p.setOnBufferingUpdateListener { _, percent ->
            if (slot === mainSlot) {
                sink?.onEvent(mapOf("type" to "buffering", "percent" to percent))
            }
        }
        p.setOnSeekCompleteListener {
            if (slot === mainSlot) {
                sink?.onEvent(mapOf("type" to "seekComplete"))
            }
        }
        slot.player = p
        return p
    }

    private fun ensureMainPlayer(): IjkMediaPlayer =
        mainSlot.player ?: createPlayer(mainSlot)

    /** 释放一个槽的播放器并复位其状态标志（主/预备同口径）。 */
    private fun releaseSlot(slot: Slot) {
        slot.prepared = false
        slot.pendingStart = false
        slot.completed = false
        slot.player?.let { p ->
            try {
                p.setSurface(null)
                p.release()
            } catch (_: Throwable) {}
        }
        slot.player = null
    }

    override fun setSurface(surface: Surface?) {
        this.surface = surface
        mainSlot.player?.setSurface(surface)
    }

    override fun setDataSource(
        url: String,
        headers: Map<String, String>,
        options: Map<String, Any?>,
    ) {
        // 直调 setDataSource = 宿主没有走预备提交：未提交的预备项
        // 即刻作废（防陈旧的下一集在后续 commit 时被误升主）
        releasePrepared()
        val p = ensureMainPlayer()
        // reset 是 shutdown+重建级别且清 surface——三标志与 pendingStart
        // 一并归零，surface 在 startSource 内重绑
        mainSlot.prepared = false
        mainSlot.pendingStart = false
        mainSlot.completed = false
        p.reset()
        startSource(p, url, headers, options, surface)
    }

    /** 起源序列（主/预备共用，两槽不许分叉）：options → user_agent →
     *  setDataSource → whitelist 覆盖 → 绑 surface → prepareAsync。
     *  顺序是逐项实锤出来的（见各步注释）。 */
    private fun startSource(
        p: IjkMediaPlayer,
        url: String,
        headers: Map<String, String>,
        options: Map<String, Any?>,
        surf: Surface?,
    ) {
        applyOptions(p, options)
        // headers 里的 UA 走 ffmpeg http 协议的独立 AVOption "user_agent"：
        // IJK n4.3 实测 headers 字典项未生效到 http 请求头（format-opts 里
        // 可见 headers=User-Agent:xxx 但服务器仍收默认 UA——mgtv CDN 400
        // 复现实锤），user_agent 作为 URLContext 级 option 直达协议层
        headers.entries.firstOrNull {
            it.key.equals("User-Agent", ignoreCase = true)
        }?.let {
            p.setOption(IjkMediaPlayer.OPT_CATEGORY_FORMAT, "user_agent", it.value)
        }
        // headers 原生支持（IjkMediaPlayer.setDataSource(String, Map)）
        p.setDataSource(url, headers)
        // ijkplayer Java 层 setDataSource 对 rtmp URL 内部强写默认
        // protocol_whitelist（不含 rtmp 系——真机 format-opts 字典顺序实锤：
        // 它恒为最后写入项）——本项必须在它之后覆盖注入
        (options["protocol_whitelist"] as? String)?.let {
            p.setOption(IjkMediaPlayer.OPT_CATEGORY_FORMAT, "protocol_whitelist", it)
        }
        surf?.let { p.setSurface(it) }
        p.prepareAsync()
    }

    override fun prepareNext(
        url: String,
        headers: Map<String, String>,
        options: Map<String, Any?>,
        surface: Surface?,
    ) {
        // 已有未提交预备项先释放再备新的（同一时刻只留一份预备）
        releasePrepared()
        val slot = Slot()
        nextSlot = slot
        val p = createPlayer(slot)
        startSource(p, url, headers, options, surface)
    }

    override fun commitPrepared() {
        val next = nextSlot ?: return
        nextSlot = null
        // 旧主槽整槽释放（停 tick + release），预备槽整槽升主
        mainHandler.removeCallbacks(positionTick)
        releaseSlot(mainSlot)
        mainSlot = next
        // 以桥内最新 surface 重绑（prepare 时传入的可能已随纹理重建过期）
        surface?.let { mainSlot.player?.setSurface(it) }
        if (mainSlot.prepared) {
            // 预备期已 prepared 但事件被后台门挡下——此处补发，宿主的
            // 会话簿记（时长/待执行 seek/dataStatus）靠它推进；尺寸
            // 一并补发驱动首帧信号与比例校正
            val p = mainSlot.player
            sink?.onEvent(
                mapOf(
                    "type" to "prepared",
                    "duration" to (try {
                        p?.duration ?: 0L
                    } catch (_: Throwable) {
                        0L
                    }),
                ),
            )
            val w = try {
                p?.videoWidth ?: 0
            } catch (_: Throwable) {
                0
            }
            val h = try {
                p?.videoHeight ?: 0
            } catch (_: Throwable) {
                0
            }
            if (w > 0 && h > 0) {
                sink?.onEvent(mapOf("type" to "videoSize", "w" to w, "h" to h))
            }
            mainHandler.post(positionTick)
        }
        // 未 prepared 的升主：其 onPrepared 在主槽身份下自然补发
    }

    override fun releasePrepared() {
        val next = nextSlot ?: return
        nextSlot = null
        releaseSlot(next)
    }

    private fun applyOptions(p: IjkMediaPlayer, options: Map<String, Any?>) {
        val hwDecode = options["hwDecode"] as? Boolean ?: true
        val isLive = options["isLive"] as? Boolean ?: false
        // 播控时序手动管理：prepared 后由宿主决定起播
        p.setOption(IjkMediaPlayer.OPT_CATEGORY_PLAYER, "start-on-prepared", 0)
        // 丢帧保时钟（弱机防累积延迟）
        p.setOption(IjkMediaPlayer.OPT_CATEGORY_PLAYER, "framedrop", 1)
        if (hwDecode) {
            p.setOption(IjkMediaPlayer.OPT_CATEGORY_CODEC, "mediacodec", 1)
            p.setOption(IjkMediaPlayer.OPT_CATEGORY_CODEC, "mediacodec-hevc", 1)
            p.setOption(IjkMediaPlayer.OPT_CATEGORY_CODEC, "mediacodec-auto-rotate", 1)
            p.setOption(
                IjkMediaPlayer.OPT_CATEGORY_CODEC,
                "mediacodec-handle-resolution-change",
                1,
            )
        } else {
            p.setOption(IjkMediaPlayer.OPT_CATEGORY_CODEC, "mediacodec", 0)
            p.setOption(IjkMediaPlayer.OPT_CATEGORY_CODEC, "mediacodec-hevc", 0)
        }
        // 断流重连（点播/直播通用）
        p.setOption(IjkMediaPlayer.OPT_CATEGORY_FORMAT, "reconnect", 1)
        if (isLive) {
            p.setOption(IjkMediaPlayer.OPT_CATEGORY_FORMAT, "rtsp_transport", "tcp")
            p.setOption(IjkMediaPlayer.OPT_CATEGORY_FORMAT, "fast", 1)
        }
        // 其余 option 透传 FORMAT 类（Dart 层等直达 ffmpeg；未知 key ffmpeg
        // 忽略无副作用）。protocol_whitelist 例外：Java setDataSource 会强写
        // 默认值，必须在其后覆盖注入（见 setDataSource 内注释）
        android.util.Log.i("IJKBRIDGE", "applyOptions extra=${options.keys - setOf("hwDecode", "isLive")}")
        for ((k, v) in options) {
            if (k == "hwDecode" || k == "isLive" || k == "protocol_whitelist") continue
            if (k == "hwDecode" || k == "isLive") continue
            when (v) {
                is String -> p.setOption(IjkMediaPlayer.OPT_CATEGORY_FORMAT, k, v)
                is Boolean -> p.setOption(IjkMediaPlayer.OPT_CATEGORY_FORMAT, k, if (v) 1L else 0L)
                is Number -> p.setOption(IjkMediaPlayer.OPT_CATEGORY_FORMAT, k, v.toLong())
            }
        }
    }

    override fun play() {
        val p = mainSlot.player ?: return
        // COMPLETED 态的 start 同样被 ijkmp_start_l 守卫忽略——重播先回零
        if (mainSlot.completed) {
            mainSlot.completed = false
            try {
                p.seekTo(0)
            } catch (_: Throwable) {}
        }
        if (mainSlot.prepared) {
            try {
                p.start()
                sink?.onEvent(mapOf("type" to "state", "value" to "started"))
            } catch (e: Throwable) {
                sink?.onEvent(mapOf("type" to "error", "msg" to "start: $e"))
            }
        } else {
            // PREPARING 中：onPrepared 补 start（根修「prepared 后停住」）
            mainSlot.pendingStart = true
        }
        mainHandler.removeCallbacks(positionTick)
        mainHandler.post(positionTick)
    }

    override fun pause() {
        mainSlot.pendingStart = false
        val p = mainSlot.player ?: return
        if (!mainSlot.prepared) return
        p.pause()
        sink?.onEvent(mapOf("type" to "state", "value" to "paused"))
    }

    override fun seekTo(positionMs: Long) {
        val p = mainSlot.player ?: return
        if (mainSlot.completed) mainSlot.completed = false // seek 离开 EOF 态
        p.seekTo(positionMs)
    }

    override fun setSpeed(speed: Float) {
        this.speed = speed
        // 预备槽一并跟速：commit 升主后不回落 1x（其 onPrepared 也会按
        // 本字段补设，此处覆盖 prepare 已完成才改速的时序）
        for (slot in listOfNotNull(mainSlot, nextSlot)) {
            try {
                slot.player?.setSpeed(speed)
            } catch (_: Throwable) {}
        }
    }

    override fun release() {
        mainHandler.removeCallbacks(positionTick)
        releasePrepared()
        releaseSlot(mainSlot)
    }
}
