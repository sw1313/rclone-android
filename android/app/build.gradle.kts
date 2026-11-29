plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.rcloneandroid.rclone_android"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.rcloneandroid.rclone_android"
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        if (providers.gradleProperty("rcloneArm64Only").orNull == "true") {
            // Build a single-ABI APK without Flutter's split versionCode offset.
            ndk.abiFilters.add("arm64-v8a")
        }
    }

    packaging {
        jniLibs {
            // 从 native 目录执行 rclone / fusermount，必须解压出来
            useLegacyPackaging = true
            // debug 校验层不是业务 so，Android 16 的 16KB 检查会对它报未知错误
            excludes += "**/libVkLayer_khronos_validation.so"
        }
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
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
    implementation("com.github.topjohnwu.libsu:core:6.0.0")
    implementation("androidx.core:core-ktx:1.16.0")
}
