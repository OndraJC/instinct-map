plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}
android {
    namespace = "app.instinctmap.companion"
    compileSdk = 36
    defaultConfig {
        applicationId = "app.instinctmap.companion"
        minSdk = 26
        targetSdk = 36
        versionCode = 3
        versionName = "0.1.0-beta.1"
    }
    // Google Play: the bundle is signed with the upload key (build.sh -p: the keystore's path and password in
    // UPLOAD_KEYSTORE / UPLOAD_KEYSTORE_PASSWORD); Play signs the installed app with its own key (Play App Signing)
    val uploadKeystore = System.getenv("UPLOAD_KEYSTORE")
    signingConfigs {
        if (uploadKeystore != null) {
            create("upload") {
                storeFile = file(uploadKeystore)
                storeType = "pkcs12"
                storePassword = System.getenv("UPLOAD_KEYSTORE_PASSWORD")
                keyAlias = "upload"
                keyPassword = System.getenv("UPLOAD_KEYSTORE_PASSWORD")
            }
        }
    }
    buildTypes {
        release {
            isMinifyEnabled = false
            // the APK to sideload (GitHub releases): signed with this PC's debug key (~/.android/debug.keystore);
            // keep that file, an update must carry the same signature. Play's bundle: the upload key.
            signingConfig = signingConfigs.getByName(if (uploadKeystore != null) "upload" else "debug")
        }
    }
    sourceSets {
        // the web manager is tile-origin's page, served by the phone as it is by server.py
        getByName("main").assets.srcDir("../../tile-origin/static")
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}
kotlin { compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17) } }
dependencies {
    implementation(project(":core"))
}
