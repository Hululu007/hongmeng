package com.dsplayer.plugin.python

import android.app.Application

/**
 * 无逻辑 Application：故意不在 onCreate 里 Python.start()
 * （Chaquopy 启动 1~2s，延到 Service 首次 onCreate，docs/plugin/PY-PLUGIN-DESIGN.md §3.3）。
 * 插件无 launcher Activity，本类仅 manifest 挂名。
 */
class PyPluginApp : Application()
