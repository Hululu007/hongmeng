package com.dsplayer.plugin.ijk

import android.app.Activity
import android.os.Bundle

/// IJK 内核插件包：dex（桥实现 + ijkplayer Java 类）+ so 载体。
/// 本体经 PathClassLoader 跨包加载 [IjkKernelBridge]，播放器实例跑本体进程。
class StubActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        finish()
    }
}
