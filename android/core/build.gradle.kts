import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    alias(libs.plugins.kotlin.jvm)
    alias(libs.plugins.kotlin.serialization)
}

java {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
}

kotlin {
    compilerOptions {
        jvmTarget.set(JvmTarget.JVM_17)
    }
}

// The app and the tests read the same bytes: design/strings.json is packed into the jar's resources.
// Generated into the build directory, never into src/.
val packStrings by tasks.registering(Copy::class) {
    from(rootDir.parent + "/design/strings.json")
    into(layout.buildDirectory.dir("generated/resources/strings"))
}

sourceSets.main {
    resources.srcDir(packStrings)
}

dependencies {
    implementation(libs.kotlinx.serialization.json)
    implementation(libs.kotlinx.coroutines.core)

    testImplementation(libs.junit)
    testImplementation(libs.kotlin.test.junit)
    testImplementation(libs.kotlinx.coroutines.test)
}

tasks.test {
    // Tests read the shared fixtures and design files: protocol/ and design/ at the repository root.
    systemProperty("repo.root", rootDir.parent)
}
