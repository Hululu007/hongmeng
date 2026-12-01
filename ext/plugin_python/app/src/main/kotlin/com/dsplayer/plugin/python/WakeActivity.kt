package com.dsplayer.plugin.python

import android.app.Activity
import android.content.Intent
import android.os.Bundle

/**
 * 唤醒 Activity（docs/plugin/PY-PLUGIN-DESIGN.md §6.10 MIUI 补充）：
 * MIUI/HyperOS 的「自启动」管控会拒绝跨进程 bindService 拉起插件进程
 * （WakePathChecker AutoStart Reject），但**前台应用 startActivity 拉起
 * 别的 app 的 activity 不受该管控**（同 MPV 插件「跳系统卸载页」路径）。
 * 本体 bind 超时时 startActivity 拉起本无界面 Activity：同进程 startService
 * 让插件进程与服务就位（本 Activity 处前台，startService 合法；不走
 * startForegroundService——服务已无常驻 FGS，用它反而触发「5s 内未
 * startForeground」崩溃），之后 bindService 即为活进程连接。onCreate 立即
 * finish，用户无感。（NoDisplay + noHistory 的本类弹权限对话框会被系统
 * 立即销毁，模拟器实锤。批次 #4 撤销 grant 授权链：存储权限声明与
 * GrantActivity 已删，fs_guard 默认 audit 放行无需授权。）
 */
class WakeActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        startService(Intent(this, PySpiderService::class.java))
        finish()
    }
}
