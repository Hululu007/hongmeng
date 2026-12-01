plugins {
    `kotlin-dsl`
}

repositories {
    // 顺序对齐 plugin_python/settings.gradle.kts（腾讯镜像在前加速国内解析；
    // chaquo 官方仓库兜底 Chaquopy 插件件）。其余五个插件工程不消费 chaquopy
    // 依赖，这些仓库对它们零成本
    maven("https://mirrors.cloud.tencent.com/nexus/repository/maven-public/")
    google()
    mavenCentral()
    maven("https://chaquo.com/maven")
    gradlePluginPortal()
}

dependencies {
    // AGP 版本单点：六个 plugin_*/ 工程的 com.android.application 版本由此唯一声明。
    // 升级 AGP 只改这里（宿主 android/settings.gradle.kts 的版本声明是 Flutter 工程自己的，需同步人肉对齐）
    implementation("com.android.tools.build:gradle:9.1.0")
    // 注意：plugin_python 不走本 convention——Chaquopy 插件（pluginManagement 单独
    // 解析）与 convention classpath 的 AGP 分属不同 classloader，PythonPlugin 装饰时
    // 找不到 AGP 的 Variant 类（NoClassDefFoundError 实锤），即便把 chaquopy 也挪进
    // 本 dependencies 同 loader 化仍复现。python 保持独立手写构建（签名/abiFilters/
    // packaging 逻辑在它自己的 build.gradle.kts，与 convention 语义一致）
}
