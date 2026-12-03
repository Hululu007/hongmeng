package com.hongmeng.player.kernel_bridge

/**
 * 桥接式内核插件接口（docs/player/BRIDGE-KERNEL-DESIGN.md）。
 *
 * 适用：播放器 API 在 Java 层的内核（IjkMediaPlayer / AliPlayer 等），
 * 无法像 MPV/QJS 那样经 DynamicLibrary 跨包 dlopen——插件 APK 提供
 * dex（桥实现）+ so，本体 PathClassLoader 同进程加载桥类后经本接口驱动。
 *
 * ⚠️ 接口双份维护（python AIDL 同款惯例）：本体此文件 ↔ 各插件工程内的
 * stub 源码（包名必须一致，二进制兼容靠签名一致），改接口必须插件同步改
 * 并双双发版。
 */
interface IKernelBridge {
    /** 进程内初始化（load 时一次）：[nativeLibDir] = 插件 APK 解压 so 目录，
     *  播放器类经 System.load(绝对路径) 加载 native 库（System.loadLibrary
     *  搜不到插件的 lib 路径）。IjkMediaPlayer 场景配 IjkLibLoader 消费。 */
    fun init(context: android.content.Context, nativeLibDir: String)

    /** 注入事件回调（本体侧实现；桥保证回调已切主线程后才送达 Dart）。
     *  事件 map 约定：{type: String, ...}，type ∈
     *  prepared / position(ms) / state(String) / buffering(percent) /
     *  completed / error(msg) / videoSize(w,h) / firstFrame */
    fun setEventSink(sink: IKernelEventSink?)

    /** 绑定画面：Surface 来自 Flutter SurfaceProducer；null = 解绑 */
    fun setSurface(surface: android.view.Surface?)

    fun setDataSource(url: String, headers: Map<String, String>, options: Map<String, Any?>)
    fun play()
    fun pause()
    fun seekTo(positionMs: Long)
    fun setSpeed(speed: Float)

    /** 释放桥内播放器实例（桥对象本身保留，setDataSource 时懒重建） */
    fun release()

    /** 预备下一集（官方 1.2.7 预加载三法之一，档案§3.4）：在独立的
     *  预备实例上走 setDataSource+prepare（解复用/缓冲先行），不切
     *  画面、不出声、不发事件；[surface] 为当前画面（可 null，提交
     *  时以桥内最新 setSurface 为准重绑）。已有未提交的预备项先
     *  释放再备新的。 */
    fun prepareNext(url: String, headers: Map<String, String>, options: Map<String, Any?>, surface: android.view.Surface?)

    /** 提交预备项：预备实例升为主实例（旧主实例释放），宿主随后
     *  照常 play/seek；无预备项时无操作。 */
    fun commitPrepared()

    /** 丢弃预备项（切到别集/换内核/预备失效）：只释放预备实例，
     *  主实例不受影响；无预备项时无操作。 */
    fun releasePrepared()
}

fun interface IKernelEventSink {
    fun onEvent(event: Map<String, Any?>)
}
