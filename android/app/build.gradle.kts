plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "dev.minimalistjournal.journal"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "dev.minimalistjournal.journal"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Android installs an update only if it is signed with the same key as the app
    // already there. CI signs with the journal's own key, kept as a repository
    // secret and handed over in these variables; without them (a local build) the
    // debug key is used.
    signingConfigs {
        val keystore = System.getenv("JOURNAL_KEYSTORE")
        if (keystore != null) {
            create("release") {
                storeFile = file(keystore)
                storePassword = System.getenv("JOURNAL_KEYSTORE_PASSWORD")
                keyAlias = "journal"
                keyPassword = System.getenv("JOURNAL_KEYSTORE_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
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
    // The QR scanner for pairing. It decodes on the phone with ZXing, without
    // Google Play services, so it works on phones that have none.
    implementation("com.journeyapps:zxing-android-embedded:4.3.0")
}
