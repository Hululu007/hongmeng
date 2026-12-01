package com.dsplayer.plugin.mpv

import android.app.Activity
import android.os.Bundle

/// MPV 内核插件包：仅承载 jniLibs 解码库，本体通过 nativeLibraryDir 跨包加载。
class StubActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        finish()
    }
}
