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
        versionCode = 2
        versionName = "0.1.0-alpha.2"
    }
    buildTypes {
        release {
            isMinifyEnabled = false
            // sideloaded only: signed with this PC's debug key (~/.android/debug.keystore); keep that file,
            // an update must carry the same signature
            signingConfig = signingConfigs.getByName("debug")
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
