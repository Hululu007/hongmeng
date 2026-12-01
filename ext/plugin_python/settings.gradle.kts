pluginManagement {
    repositories {
        // 腾讯云镜像在前加速国内拉取（docs/plugin/PY-PLUGIN-DESIGN.md §3.1），
        // google/mavenCentral/chaquo 官方兜底——Chaquopy 的插件 marker 与运行时
        // AAR 在 Maven Central 有，镜像缺件时自然落到官方仓库
        maven("https://mirrors.cloud.tencent.com/nexus/repository/maven-public/")
        google()
        mavenCentral()
        maven("https://chaquo.com/maven")
        gradlePluginPortal()
    }
}
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        maven("https://mirrors.cloud.tencent.com/nexus/repository/maven-public/")
        google()
        mavenCentral()
        maven("https://chaquo.com/maven")
    }
}
rootProject.name = "DsPlayer Python Spider Plugin"
include(":app")
