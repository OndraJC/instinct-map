// Everything the phone does for the watch, in plain Kotlin/JVM (no Android classes): the same API as
// tile-origin/server.py. Runs on the PC too: ./gradlew :core:devServer (the simulator's local backend).
plugins {
    id("org.jetbrains.kotlin.jvm")
}
java {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
}
kotlin { compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17) } }
dependencies {
    testImplementation("junit:junit:4.13.2")
}
tasks.register<JavaExec>("devServer") {
    description = "The companion's server on http://127.0.0.1:8770 on this PC (data in build/dev)"
    classpath = sourceSets["test"].runtimeClasspath
    mainClass.set("app.instinctmap.core.DevServerKt")
    workingDir = projectDir
}
