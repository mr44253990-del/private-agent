import com.android.build.api.dsl.ApplicationExtension
import org.gradle.kotlin.dsl.configure
import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// AGP 9: the old `android {}` block (BaseAppModuleExtension) is deprecated
// with error level in Kotlin DSL. Configure the new
// ApplicationExtension instead.
configure<ApplicationExtension> {
    namespace = "com.orailnoor.privateagent"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.orailnoor.privateagent"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // No release keystore is configured for this repo (no
            // RELEASE_KEYSTORE_* secret exists as of 2026-11-30), so
            // release builds are still signed with the debug key.
            // This is a RELEASE-MODE build (AOT, no debug libs, R8),
            // but it is NOT release-signed and will NOT update over
            // an install signed with a real release key. When a
            // release keystore is added, point signingConfig at it.
            signingConfig = signingConfigs.getByName("debug")

            // Shrink the APK: R8 removes unused code, shrinkResources
            // removes unused resources. Keep rules live in
            // proguard-rules.pro (app code, Accessibility service,
            // overlay plugin, Piper/ONNX FFI, flutter_secure_storage).
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(JvmTarget.JVM_17)
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
