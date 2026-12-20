plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Постоянный ключ подписи лежит в config/signing/neo-release.p12 и копируется
// сюда шагом сборки. Один и тот же ключ во всех релизах нужен, чтобы новые
// APK устанавливались поверх старых без удаления приложения.
val neoKeystore = file("neo-release.p12")

android {
    namespace = "ru.grustnogramneo.grustnogram_neo"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "ru.grustnogramneo.grustnogram_neo"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            if (neoKeystore.exists()) {
                storeFile = neoKeystore
                storePassword = "neo-grustnogram-2026"
                keyAlias = "neo"
                keyPassword = "neo-grustnogram-2026"
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (neoKeystore.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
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
    // FileProvider для передачи скачанного APK системному установщику.
    implementation("androidx.core:core:1.13.1")
}
