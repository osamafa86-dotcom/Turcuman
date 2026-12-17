import java.util.Properties

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.ksp)
    alias(libs.plugins.roborazzi)
    alias(libs.plugins.room)
}

// ENGINE_URL and APP_TOKEN: android/local.properties first, then the environment, else empty (CI builds).
// Both are compiled into the APK; see android/README.md.
val localProperties = Properties().apply {
    val file = rootProject.file("local.properties")
    if (file.exists()) file.inputStream().use { load(it) }
}

fun buildSetting(name: String): String =
    localProperties.getProperty(name) ?: providers.environmentVariable(name).orNull ?: ""

// The release signing and version come from the release pipeline's environment (names fixed by the store pipeline).
// Nothing here is a secret and no secret is ever written to a file of this repository.
fun releaseSetting(name: String): String? = providers.environmentVariable(name).orNull?.takeIf { it.isNotBlank() }

val appVersionCode: Int = releaseSetting("APP_VERSION_CODE")?.let {
    it.toIntOrNull()?.takeIf { code -> code >= 1 }
        ?: throw GradleException("APP_VERSION_CODE must be a whole number of 1 or more.")
} ?: 1

// The app's name (ruling A23) is design/strings.json "app.name": the launcher label is generated from it at build
// time (resValue app_name) and typed nowhere else.
@Suppress("UNCHECKED_CAST")
val appName: String = (groovy.json.JsonSlurper().parse(rootDir.parentFile.resolve("design/strings.json")) as Map<String, Map<String, String>>)
    .getValue("app.name").getValue("ar")

fun kotlinStringLiteral(value: String): String =
    "\"" + value.replace("\\", "\\\\").replace("\"", "\\\"").replace("$", "\\$") + "\""

android {
    namespace = "org.emdatra.tercuman"
    compileSdk {
        version = release(libs.versions.compileSdk.get().toInt()) {
            minorApiLevel = libs.versions.compileSdkMinor.get().toInt()
        }
    }

    defaultConfig {
        applicationId = "org.emdatra.tercuman"
        minSdk = libs.versions.minSdk.get().toInt()
        targetSdk = libs.versions.targetSdk.get().toInt()
        versionCode = appVersionCode
        versionName = "1.0.0"

        resValue("string", "app_name", appName)

        buildConfigField("String", "ENGINE_URL", kotlinStringLiteral(buildSetting("ENGINE_URL")))
        buildConfigField("String", "APP_TOKEN", kotlinStringLiteral(buildSetting("APP_TOKEN")))
    }

    buildFeatures {
        compose = true
        buildConfig = true
        // resValue: the launcher label, generated from design/strings.json.
        resValues = true
    }

    signingConfigs {
        // Only when the pipeline gives a keystore; otherwise the release build is left unsigned and still builds.
        releaseSetting("APP_KEYSTORE")?.let { keystore ->
            create("release") {
                val keystoreFile = rootProject.file(keystore)
                if (!keystoreFile.isFile) throw GradleException("APP_KEYSTORE is set but names no file.")
                val password = releaseSetting("APP_KEYSTORE_PASSWORD")
                    ?: throw GradleException("APP_KEYSTORE is set but APP_KEYSTORE_PASSWORD is not.")
                storeFile = keystoreFile
                storePassword = password
                keyAlias = releaseSetting("APP_KEY_ALIAS") ?: "upload"
                keyPassword = password
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfig = signingConfigs.findByName("release")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    testOptions {
        unitTests.isIncludeAndroidResources = true
        unitTests.all {
            // Tests read the design files: design/ at the repository root, as in :core.
            it.systemProperty("repo.root", rootDir.parent)
            // shot("name") writes and reads <roborazzi outputDir>/name.png.
            it.systemProperty("roborazzi.record.filePathStrategy", "relativePathFromRoborazziContextOutputDirectory")
            // Full stack traces in the console: on CI the log is often the only thing read.
            it.testLogging { exceptionFormat = org.gradle.api.tasks.testing.logging.TestExceptionFormat.FULL }
        }
    }
}

room {
    // The schema of each database version is committed, so that a later version can test its migration.
    schemaDirectory("$projectDir/schemas")
}

roborazzi {
    // Goldens are committed here; verifyRoborazziDebug compares against them.
    outputDir.set(file("src/test/snapshots"))
}

dependencies {
    implementation(project(":core"))

    implementation(platform(libs.androidx.compose.bom))
    implementation(libs.androidx.compose.ui)
    implementation(libs.androidx.compose.foundation)
    implementation(libs.androidx.activity.compose)
    implementation(libs.kotlinx.coroutines.core)
    implementation(libs.kotlinx.coroutines.android)
    implementation(libs.okhttp)
    implementation(libs.androidx.datastore.preferences)
    implementation(libs.androidx.lifecycle.viewmodel)
    implementation(libs.androidx.lifecycle.runtime.compose)
    implementation(libs.androidx.lifecycle.viewmodel.compose)
    implementation(libs.androidx.navigation.compose)
    // WindowCompat: the colour of the system bar icons (ruling A62).
    implementation(libs.androidx.core)
    // The saved conversations (spec §5 "History").
    implementation(libs.androidx.room.runtime)
    implementation(libs.androidx.room.ktx)
    ksp(libs.androidx.room.compiler)

    // createComposeRule() (UtteranceTextTest) and the activity it hosts content in.
    testImplementation(platform(libs.androidx.compose.bom))
    testImplementation(libs.androidx.compose.ui.test.junit4)
    debugImplementation(libs.androidx.compose.ui.test.manifest)

    testImplementation(libs.junit)
    testImplementation(libs.kotlin.test.junit)
    testImplementation(libs.kotlinx.coroutines.test)
    // TestLifecycleOwner (ConversationRoute: ON_START / ON_STOP).
    testImplementation(libs.androidx.lifecycle.runtime.testing)
    testImplementation(libs.kotlinx.serialization.json)
    testImplementation(libs.okhttp.mockwebserver3)
    testImplementation(libs.robolectric)
    testImplementation(libs.roborazzi)
    testImplementation(libs.roborazzi.compose)
    // Roborazzi brings espresso-core 3.5.1, which calls InputManager.getInstance(), gone in API 37;
    // 3.7.0 looks the method up only when it injects an event.
    testImplementation(libs.androidx.test.espresso.core)
}
