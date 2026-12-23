import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Store build: `flutter build apk -P store=true --dart-define=STORE=true` (see README).
// It has its own application ID and key, so it installs next to the GitHub version.
val storeBuild = findProperty("store")?.toString() == "true"

// Release signing key, kept outside git (see android/.gitignore).
// Without android/key.properties the release build falls back to the debug key.
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file(if (storeBuild) "store-key.properties" else "key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
} else if (storeBuild) {
    // Never let a store build fall back to the debug key.
    throw GradleException("android/store-key.properties is missing")
}

// `flutter build apk --target-platform android-arm64` should ship only arm64 libraries.
// ML Kit's AAR brings .so files for every ABI, which Flutter's own filter does not remove.
val onlyArm64 = findProperty("target-platform")?.toString() == "android-arm64"

android {
    namespace = "com.paperless.paperless"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = if (storeBuild) "io.github.bayraminadresi.paperless" else "com.paperless.paperless"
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

    packaging {
        jniLibs {
            if (onlyArm64) excludes += listOf("lib/armeabi-v7a/**", "lib/x86/**", "lib/x86_64/**")
            // ML Kit also ships x86, but Flutter has no x86 engine here.
            if (storeBuild) excludes += listOf("lib/x86/**", "lib/x86_64/**")
        }
    }

    signingConfigs {
        create("release") {
            if (keystorePropertiesFile.exists()) {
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
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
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
