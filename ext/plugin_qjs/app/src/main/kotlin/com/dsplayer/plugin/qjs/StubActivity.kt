package com.dsplayer.plugin.qjs

import android.app.Activity
import android.os.Bundle

/// QJS 引擎插件包：仅承载 jniLibs 的 libquickjs_bridge.so，
/// 本体通过 nativeLibraryDir 跨包 dlopen（与 plugin_mpv 的 StubActivity 同款）。
class StubActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        finish()
    }
}
