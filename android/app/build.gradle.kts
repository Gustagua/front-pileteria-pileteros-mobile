import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    // Firebase/Google Services - debe ir después de Flutter
    id("com.google.gms.google-services")
}

// --- Upload keystore para Play Store ---
val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties()
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "com.gustagua.gpg"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = "27.0.12077973"

    compileOptions {
        // Habilitar core library desugaring para flutter_local_notifications
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_11.toString()
    }

    defaultConfig {
        applicationId = "com.gustagua.gpg"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        
        // Requerido para core library desugaring
        multiDexEnabled = true
    }

    signingConfigs {
        if (keystorePropertiesFile.exists()) {
            create("release") {
                // getProperty (no `as String`): si falta una clave el error lo da la
                // guarda de más abajo, con mensaje claro, y solo en builds de release.
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                keystoreProperties.getProperty("storeFile")?.let { storeFile = file(it) }
                storePassword = keystoreProperties.getProperty("storePassword")
            }
        }
    }

    buildTypes {
        release {
            // Sin key.properties no se firma con la clave de debug: el build de
            // release falla (ver la guarda `gradle.taskGraph.whenReady` más abajo).
            if (keystorePropertiesFile.exists()) {
                signingConfig = signingConfigs.getByName("release")
            }
            // Habilitar minificación y shrinking para producción
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }
}

// --- Guarda de firma: un release sin keystore no se construye ---
// Los builds de debug (`flutter run`, tests) no necesitan keystore. Solo los
// tasks de release (assembleRelease, bundleRelease, packageRelease) exigen
// `android/key.properties`; Codemagic lo genera antes de compilar.
val requiredSigningKeys = listOf("keyAlias", "keyPassword", "storeFile", "storePassword")
gradle.taskGraph.whenReady {
    val releaseTasks = allTasks.filter { task ->
        task.project == project &&
            Regex("^(assemble|bundle|package)(.*)Release$").matches(task.name)
    }
    if (releaseTasks.isEmpty()) return@whenReady

    if (!keystorePropertiesFile.exists()) {
        throw GradleException(
            "Build de release sin firma: falta ${keystorePropertiesFile.path}. " +
                "No se firma con la clave de debug. Creá android/key.properties con " +
                "keyAlias, keyPassword, storeFile y storePassword (ver " +
                "docs/release-codemagic-stores.md, sección 1.3). " +
                "Para probar sin firma usá un build debug o profile."
        )
    }
    val missingKeys = requiredSigningKeys.filter {
        keystoreProperties.getProperty(it).isNullOrBlank()
    }
    if (missingKeys.isNotEmpty()) {
        throw GradleException(
            "Build de release: a ${keystorePropertiesFile.path} le faltan " +
                "las claves ${missingKeys.joinToString(", ")}."
        )
    }
}

dependencies {
    // Core library desugaring para usar APIs de Java 8+ en Android < 26
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}

flutter {
    source = "../.."
}
