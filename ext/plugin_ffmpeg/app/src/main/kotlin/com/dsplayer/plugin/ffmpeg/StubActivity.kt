package com.dsplayer.plugin.ffmpeg

import android.app.Activity
import android.os.Bundle

/// FFmpeg 软解插件包：仅承载 jniLibs 的 libffmpegJNI.so 与 ffmpeg 库 so，
/// 本体按依赖序跨包 System.load（与 plugin_qjs 的载体形态同款）。
class StubActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        finish()
    }
}
