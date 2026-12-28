plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Ключ подписи релизов в репозитории не хранится: в CI он приходит из
// секретов GitHub Actions (NEO_KEYSTORE_BASE64 декодируется в
// android/app/neo-release.p12), а пароли передаются переменными окружения
// NEO_KEYSTORE_PASSWORD и NEO_KEY_PASSWORD (алиас — NEO_KEY_ALIAS, по
// умолчанию neo). Для локальной сборки положите ключ в
// android/app/neo-release.p12 и задайте те же переменные окружения.
val neoKeystore = file("neo-release.p12")
val neoStorePassword: String? =
    System.getenv("NEO_KEYSTORE_PASSWORD")?.takeIf { it.isNotEmpty() }
val neoKeyAlias: String =
    System.getenv("NEO_KEY_ALIAS")?.takeIf { it.isNotEmpty() } ?: "neo"
val neoKeyPassword: String? =
    System.getenv("NEO_KEY_PASSWORD")?.takeIf { it.isNotEmpty() } ?: neoStorePassword
val hasNeoSigning =
    neoKeystore.exists() && neoStorePassword != null && neoKeyPassword != null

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
            if (hasNeoSigning) {
                storeFile = neoKeystore
                storePassword = neoStorePassword
                keyAlias = neoKeyAlias
                keyPassword = neoKeyPassword
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (hasNeoSigning) {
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
