plugins {
    id("dsplayer.plugin-convention")
}

android {
    namespace = "com.dsplayer.plugin.bundle"

    defaultConfig {
        applicationId = "com.dsplayer.plugin.bundle"
        // 整合包版本独立递增，与子插件版本无耦合（设计见 docs/plugin/PLUGIN-BUNDLE-DESIGN.md §3.1）
        versionCode = 11
        // 1.1.0（2026-09-27）：移除 fjs 子插件（drpy3 换核 qjs_ultra，并入 qjs 1.0.2）
        versionName = "1.1.0"
    }

    // assets 里的子插件 APK 必须 STORED（不压缩）：openFd() 才能拿到精确长度供
    // PackageInstaller session 写入（压缩 asset 的 available() 不可靠）
    androidResources {
        noCompress += "apk"
    }
}

dsplayerPlugin {
    // 安装器壳无原生代码，不声明 ABI 过滤（全 ABI 可装）；
    // 无 plugin.json，checkPluginJson 保持默认即可（文件不存在自动跳过）
    abiFilters = emptyList()
}

dependencies {
    // 零第三方依赖：framework 主题 + 代码构建 UI（安装器界面极简，不值得引 androidx）
}
