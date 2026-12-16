import java.io.FileInputStream
import java.util.Properties

// Release signing (security audit 2026-12-15, L1): real keystore only,
// described by android/key.properties (gitignored, see key.properties.example).
// No debug-key fallback: a release build without it fails loudly instead
// of silently shipping an APK anyone could re-sign.
val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties()
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
    val required = listOf("storePassword", "keyPassword", "keyAlias", "storeFile")
    val missing = required.filter { keystoreProperties.getProperty(it).isNullOrBlank() }
    if (missing.isNotEmpty()) {
        throw GradleException(
            "android/key.properties is missing: ${missing.joinToString()}. " +
                "See android/key.properties.example."
        )
    }
} else if (gradle.startParameter.taskNames.any {
        it.contains("release", ignoreCase = true) ||
            it.substringAfterLast(':') in setOf("assemble", "bundle", "build")
    }) {
    throw GradleException(
        "Release signing not configured: copy android/key.properties.example " +
            "to android/key.properties and point it at the release keystore " +
            "(kept outside the repo). Refusing to sign release with debug keys."
    )
}

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    // Compose compiler for the Jetpack Glance home-screen widgets
    // (android/.../widgets). Must come after the Kotlin plugin, which the
    // Flutter plugin applies.
    id("org.jetbrains.kotlin.plugin.compose")
    // Firebase Cloud Messaging. Needs android/app/google-services.json
    // from your Firebase project (see README.md); without it this plugin
    // stops the build with a message naming the missing file.
    id("com.google.gms.google-services")
}

android {
    namespace = "app.birdhouse.birdhouse"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "app.birdhouse.birdhouse"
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
            if (keystorePropertiesFile.exists()) {
                signingConfig = signingConfigs.getByName("release")
            }
            // Without key.properties the task-name guard above already
            // failed the build; never fall back to debug keys here.
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    // Jetpack Glance home-screen widgets. home_widget also depends on this
    // (an older 1.0.0); pinning here keeps the app on current stable and
    // makes the widget API surface explicit. Gradle resolves the newer.
    implementation("androidx.glance:glance-appwidget:1.2.0")
}

flutter {
    source = "../.."
}
