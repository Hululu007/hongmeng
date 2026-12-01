import com.android.build.api.dsl.ApplicationExtension
import com.dsplayer.convention.DsPlayerPluginExtension
import org.gradle.api.GradleException

/**
 * DsPlayer 六个插件工程（plugin_mpv/qjs/fjs/agent/python/bundle）的统一 convention。
 *
 * 收敛自六份逐字复制的 build.gradle.kts（原证据见 docs/infra/REUSE-AUDIT.md §A1/A2/A3/A5）：
 * - 签名块：本机 debug keystore（插件包与本体签名无需一致）。USERPROFILE 缺失时
 *   回落 user.home，非 Windows 环境不再直接 NPE。
 * - useLegacyPackaging：so 在 APK 内压缩存储，安装时系统解压到 nativeLibraryDir，
 *   宿主跨包 dlopen 的硬前提——漏配任一插件即静默 dlopen 失败，故收敛至此单点。
 * - abiFilters：见 DsPlayerPluginExtension 注释。历史坑记录：
 *   雷电等模拟器是 houdini 转译环境，宿主进程跑 arm64 时 dlopen x86_64 so 报
 *   `e_machine: 62` 必拒——mpv 的 x86_64 只在「宿主进程本身是 x86_64」（如
 *   Android Studio x86_64 AVD 装宿主 x86_64 split 包）时可用，不靠转译救。
 *   python 插件因 Python 3.12 仅 64 位，物理上只有 64 位 ABI 可选。
 * - lint ExpiredTargetSdkVersion：侧载分发无 Play 政策压力（targetSdk 28 的
 *   python 插件必踩），统一禁用。
 *
 * per-plugin 差异（namespace/applicationId/版本号/minSdk/targetSdk/minify/
 * chaquopy/ignoreAssetsPattern/noCompress 等）保留在各工程 app/build.gradle.kts。
 */
plugins {
    id("com.android.application")
}

val dsplayer: DsPlayerPluginExtension =
    extensions.create("dsplayerPlugin", DsPlayerPluginExtension::class.java)

// 桥接契约 R8 兜底（docs/player/BRIDGE-KERNEL-DESIGN.md §5）：从 convention
// 资源提取 proguard 规则到 build 目录并追加进 release buildType——按
// 「implements IKernelBridge」保留桥实现类 + 契约接口原名，插件开发者
// 零配置（开不开 minify 都可用）。minify=false 的插件规则空转无副作用。
val bridgeConsumerRules: java.io.File =
    project.layout.buildDirectory.file("dsplayer/bridge-kernel-consumer.pro").get().asFile
bridgeConsumerRules.parentFile.mkdirs()
bridgeConsumerRules.writeText(
    requireNotNull(
        dsplayer.javaClass.getResourceAsStream("/dsplayer/bridge-kernel-consumer.pro")
    ) { "convention 资源缺失：/dsplayer/bridge-kernel-consumer.pro" }
        .bufferedReader().use { it.readText() },
)

extensions.configure<ApplicationExtension>("android") {
    compileSdk = 36

    defaultConfig {
        // fjs（minSdk 21，cargokit/Rquickjs 底线）与 python（targetSdk 28，FGS
        // 限制规避 + legacy storage）在各工程覆盖这两个值
        minSdk = 24
        targetSdk = 36
    }

    lint {
        disable += "ExpiredTargetSdkVersion"
    }

    packaging {
        jniLibs.useLegacyPackaging = true
    }

    signingConfigs {
        create("release") {
            val home = System.getenv("USERPROFILE") ?: System.getProperty("user.home")
            storeFile = rootProject.file(home + "/.android/debug.keystore")
            storePassword = "android"
            keyAlias = "androiddebugkey"
            keyPassword = "android"
        }
    }

    buildTypes {
        release {
            // python 插件覆盖为 minify + shrinkResources（Chaquopy consumer 规则保反射）
            isMinifyEnabled = false
            // 桥接契约 R8 兜底（见顶部 bridgeConsumerRules 注释）：所有插件默认带上
            proguardFiles(bridgeConsumerRules)
            signingConfig = signingConfigs.getByName("release")
        }
    }
}

// 插件升版本双处同步契约（原 C3）：versionName 必须与 assets/plugin.json 的
// pluginVersion 一致（插件中心展示读后者，漏改则 UI 永远显示旧版本）。
val checkPluginVersion = tasks.register("checkPluginVersion") {
    group = "verification"
    description =
        "校验 versionName 与 src/main/assets/plugin.json 的 pluginVersion 一致（双处同步契约）"
    val pluginJson = project.file("src/main/assets/plugin.json")
    doLast {
        if (!dsplayer.checkPluginJson.get()) return@doLast
        if (!pluginJson.exists()) {
            logger.lifecycle("checkPluginVersion: 无 plugin.json（安装器壳类工程），跳过")
            return@doLast
        }
        val pluginVersion = Regex("\"pluginVersion\"\\s*:\\s*\"([^\"]+)\"")
            .find(pluginJson.readText())
            ?.groupValues?.get(1)
            ?: throw GradleException("checkPluginVersion: ${pluginJson.path} 缺 pluginVersion 字段")
        val versionName =
            project.extensions.getByType(ApplicationExtension::class.java).defaultConfig.versionName
        if (pluginVersion != versionName) {
            throw GradleException(
                "checkPluginVersion: versionName($versionName) != plugin.json pluginVersion($pluginVersion)，" +
                    "插件升版本必须两处同步（build.gradle.kts + assets/plugin.json）"
            )
        }
    }
}

afterEvaluate {
    val abis = dsplayer.abiFilters.get()
    extensions.configure<ApplicationExtension>("android") {
        if (abis.isNotEmpty()) {
            defaultConfig.ndk {
                // convention 基线 arm64-v8a；mpv 在其 app 脚本追加 x86_64（唯一例外）
                abiFilters.addAll(abis)
            }
        }
    }
    tasks.named("assembleRelease") {
        dependsOn(checkPluginVersion)
    }
}
