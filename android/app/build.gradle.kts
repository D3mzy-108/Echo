import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties().apply {
    if (keystorePropertiesFile.exists()) {
        load(FileInputStream(keystorePropertiesFile))
    }
}

android {
    namespace = "com.app.echo"
    compileSdk = maxOf(flutter.compileSdkVersion, 36)
    ndkVersion = "27.0.12077973" // highest version required across plugins

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_11.toString()
    }

    defaultConfig {
        applicationId = "com.app.echo"
        // 26 floor: TTS pause/resume and the overlay behaviour need it.
        // package_rename resets this to 24 — put it back if it reruns.
        minSdk = maxOf(flutter.minSdkVersion, 26)
        targetSdk = maxOf(flutter.targetSdkVersion, 36)
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Two builds from one codebase. The neural TTS runtime (onnxruntime +
    // sherpa-onnx) is 25MB of native library that cannot be loaded lazily,
    // so the standard build strips it out entirely rather than making every
    // tester carry it. See androidComponents below.
    flavorDimensions += "tier"
    productFlavors {
        create("standard") {
            dimension = "tier"
        }
        create("hd") {
            dimension = "tier"
            versionNameSuffix = "-hd"
        }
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
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            // R8 renames flutter_overlay_window's OverlayService while the
            // merged manifest keeps the original name — the overlay then
            // fails only in release ("Unable to start service ... not
            // found"). Java-side shrinking saves ~nothing here (the APK is
            // dominated by the Flutter engine + AOT snapshot), so keep the
            // whole bug class off the table.
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }
}

// Drop the neural runtime from the standard flavour. Gradle packages every
// .so a dependency ships, so excluding them here is what keeps the slim APK
// slim; the Dart side must never call into sherpa_onnx unless built with
// --dart-define=ECHO_HD=true (see lib/core/build_flags.dart).
androidComponents {
    onVariants(selector().withFlavor("tier" to "standard")) { variant ->
        variant.packaging.jniLibs.excludes.add("**/libonnxruntime.so")
        variant.packaging.jniLibs.excludes.add("**/libsherpa-onnx-c-api.so")
        variant.packaging.jniLibs.excludes.add("**/libsherpa-onnx-cxx-api.so")
    }
}

dependencies {
    // Streaming tar.bz2 extraction for downloaded voice models. Scoped to
    // the hd flavour so the standard build never carries it.
    "hdImplementation"("org.apache.commons:commons-compress:1.27.1")
}

flutter {
    source = "../.."
}
