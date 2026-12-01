pluginManagement {
    includeBuild("../build-conventions")
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}
dependencyResolutionManagement {
    repositories {
        google()
        mavenCentral()
    }
}
rootProject.name = "DsPlayer FFmpeg Decoder Plugin"
include(":app")
