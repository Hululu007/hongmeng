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
rootProject.name = "DsPlayer Agent UI Plugin"
include(":app")
