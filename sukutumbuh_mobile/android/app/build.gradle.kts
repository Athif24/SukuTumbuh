import java.util.Properties

plugins {
    id("com.android.application")
    // START: FlutterFire Configuration
    id("com.google.gms.google-services")
    // END: FlutterFire Configuration
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties().apply {
    if (keystorePropertiesFile.exists()) {
        keystorePropertiesFile.inputStream().use { load(it) }
    }
}

fun signingProp(name: String): String =
    keystoreProperties.getProperty(name)?.trim().orEmpty()

android {
    namespace = "com.athif24.sukutumbuh"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        applicationId = "com.athif24.sukutumbuh"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            if (keystorePropertiesFile.exists()) {
                val storeFilePath = signingProp("storeFile")
                if (storeFilePath.isNotEmpty()) {
                    storeFile = file(storeFilePath)
                }
                storePassword = signingProp("storePassword")
                keyAlias = signingProp("keyAlias")
                keyPassword = signingProp("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}

// Validasi hanya saat task release diminta agar debug/test/run tetap jalan tanpa key.properties.
gradle.taskGraph.whenReady {
    val wantsRelease = allTasks.any { it.name.contains("Release") }
    if (wantsRelease) {
        val missingFile = !keystorePropertiesFile.exists()
        val required = listOf("storeFile", "storePassword", "keyAlias", "keyPassword")
        val missingValues = required.filter { signingProp(it).isEmpty() }
        val storeFilePath = signingProp("storeFile")
        val keystoreMissing = storeFilePath.isNotEmpty() && !file(storeFilePath).exists()

        if (missingFile || missingValues.isNotEmpty() || keystoreMissing) {
            val reasons = mutableListOf<String>()
            if (missingFile) reasons += "File android/key.properties tidak ditemukan."
            if (missingValues.isNotEmpty()) {
                reasons += "Properti wajib kosong/missing: ${missingValues.joinToString(", ")}."
            }
            if (!missingFile && keystoreMissing) {
                reasons += "File keystore (storeFile) tidak ditemukan."
            }
            throw GradleException(
                "Konfigurasi signing release tidak valid. ${reasons.joinToString(" ")} " +
                    "Build release dibatalkan agar tidak memakai kunci debug."
            )
        }
    }
}
