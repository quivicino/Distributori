plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

android {
    namespace = "it.quivicino.distributori"
    compileSdk = 36

    defaultConfig {
        applicationId = "it.quivicino.distributori"
        minSdk = 26
        // Il Play Store chiede almeno Android 16 (API 36) per le app nuove
        targetSdk = 36
        // Il workflow di GitHub passa il numero dell'esecuzione: ogni build ha un numero nuovo.
        versionCode = (System.getenv("NUMERO_BUILD") ?: "1").toInt()
        versionName = "1.0"
    }

    // Firma per il Play Store ("chiave di caricamento"). Il workflow di GitHub crea il file
    // dai secret QUICAR_UPLOAD_KEYSTORE_BASE64 e QUICAR_UPLOAD_KEYSTORE_PASSWORD.
    // Senza secret (per esempio nelle PR) il pacchetto .aab viene compilato senza firma.
    val fileChiave = System.getenv("QUICAR_UPLOAD_KEYSTORE")?.let { file(it) }?.takeIf { it.exists() }
    val passwordChiave = System.getenv("QUICAR_UPLOAD_KEYSTORE_PASSWORD")
    signingConfigs {
        if (fileChiave != null && !passwordChiave.isNullOrEmpty()) {
            create("playStore") {
                storeFile = fileChiave
                storePassword = passwordChiave
                keyAlias = "upload"
                keyPassword = passwordChiave
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = false
            signingConfigs.findByName("playStore")?.let { signingConfig = it }
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = "17"
    }
}

dependencies {
    implementation(project(":core"))
    implementation("androidx.car.app:app:1.4.0")
    implementation("androidx.webkit:webkit:1.12.1")
}
