import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release 签名从 android/key.properties 读取（不入库；GitHub Actions 由 Secrets 临时生成）。
// 没有该文件时回退 debug 签名，便于本地 flutter run / 测试。
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "io.github.wadvcode.wplayer"
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // applicationId、namespace 与代码包统一为 io.github.wadvcode.wplayer。
        // 注意：修改包名会作为全新应用安装，私有数据目录为
        // /data/data/io.github.wadvcode.wplayer，曲库/设置需重新扫描授权。
        applicationId = "io.github.wadvcode.wplayer"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (keystorePropertiesFile.exists()) {
            create("release") {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    buildTypes {
        release {
            // 有 key.properties 时用正式 release 签名；否则回退 debug 便于本地开发测试。
            // 注意：OTA 更新要求后续所有版本使用同一签名，正式发布请固定使用 release keystore。
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            // Flutter Gradle plugin（FlutterPlugin.kt，shouldShrinkResources 默认 true）会为
            // release 打开 R8 混淆 + 资源收缩；AGP 9 的资源收缩器会把只在 Dart 里按名字引用的
            // res PNG 当成“未引用资源”丢掉（通知小图标 ic_stat_wplayer、启动页 wplayer_mark），
            // 并对资源名做混淆（短名 0w.xml 等）。audio_service 起前台通知时找不到小图标，
            // 直接 FATAL「Invalid notification (no valid small icon)」→ 进程崩溃、播放停止。
            // 与 gradle.properties 的 shrink=false 双保险：R8 混淆与资源收缩都显式关闭
            //（Dart 侧混淆由 flutter build --obfuscate 负责，与 R8 无关）。
            isMinifyEnabled = false
            isShrinkResources = false
            // AGP 9's bundled lint crashes on image_picker_android's Java sources
            // (CommentDetector NoSuchMethodError); skip analyze-only lint for release.
            lint { checkReleaseBuilds = false; abortOnError = false }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
