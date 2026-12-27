import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// 正式签名：本地读 android/key.properties，CI 读环境变量。都没有时退回 debug 签名，方便本地开发。
// key.properties 和 keystore 已在 .gitignore 里，不要提交。
val keyProps = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}
fun signingValue(prop: String, env: String): String? =
    keyProps.getProperty(prop) ?: System.getenv(env)?.takeIf { it.isNotEmpty() }
val releaseStoreFile = signingValue("storeFile", "ANDROID_KEYSTORE_PATH")

// 测试包：包名加 .debug 后缀、桌面名叫 X-Music Debug，能和正式版同时装在手机上。
// 打开方式：环境变量 X_MUSIC_TEST_BUILD=1，或 flutter build apk --android-project-arg testBuild=true。
// 正式发布（release.yml）不设它，包名保持不变。
val isTestBuild: Boolean = run {
    val v = (project.findProperty("testBuild")?.toString() ?: System.getenv("X_MUSIC_TEST_BUILD") ?: "")
        .trim().lowercase()
    v == "1" || v == "true" || v == "yes"
}

android {
    namespace = "io.github.hoadl114514.netease_client"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "io.github.hoadl114514.netease_client"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        manifestPlaceholders["appLabel"] = "X-Music"
    }

    signingConfigs {
        if (releaseStoreFile != null) {
            create("release") {
                storeFile = file(releaseStoreFile)
                storePassword = signingValue("storePassword", "ANDROID_KEYSTORE_PASSWORD")
                keyAlias = signingValue("keyAlias", "ANDROID_KEY_ALIAS")
                keyPassword = signingValue("keyPassword", "ANDROID_KEY_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            proguardFiles("room-rules.pro")
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
            if (isTestBuild) {
                applicationIdSuffix = ".debug"
                versionNameSuffix = "-debug"
                manifestPlaceholders["appLabel"] = "X-Music Debug"
            }
        }
        // flutter run 装的 debug 包同样带后缀，不会覆盖手机上的正式版。
        debug {
            applicationIdSuffix = ".debug"
            versionNameSuffix = "-debug"
            manifestPlaceholders["appLabel"] = "X-Music Debug"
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

dependencies {
    implementation("com.netease.nimlib:basesdk:9.21.18")
    implementation("com.netease.nimlib:chatroom:9.21.18")
}
