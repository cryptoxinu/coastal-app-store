plugins {
    alias(libs.plugins.app)
    alias(libs.plugins.compose)
    alias(libs.plugins.serialization)
    alias(libs.plugins.ksp)
}

ksp { arg("room.schemaLocation", "$projectDir/schemas") }

// Who published this build. The values come from the environment, never from the source, and are never printed.
fun setting(name: String) = providers.environmentVariable(name).orNull?.trim().orEmpty()
val publisher = setting("COASTAL_PUBLISHER")
val contact = setting("COASTAL_CONTACT")
val forPublic = setting("COASTAL_PUBLIC").ifEmpty { "NO" }
if (forPublic != "NO" || publisher.isNotEmpty() || contact.isNotEmpty()) {
    val check = providers.exec {
        commandLine("sh", "$rootDir/../tools/ci/check_publisher.sh")
        environment("COASTAL_PUBLISHER", publisher)
        environment("COASTAL_CONTACT", contact)
        environment("COASTAL_PUBLIC", forPublic)
        isIgnoreExitValue = true
    }
    if (check.result.get().exitValue != 0) throw GradleException(check.standardError.asText.get().trim())
}
fun literal(text: String) = "\"" + text.replace("\\", "\\\\").replace("\"", "\\\"") + "\""

android {
    sourceSets.getByName("main").assets.srcDir("../../shared/legal")
    sourceSets.getByName("test").resources.srcDir("../../shared/vectors")
    namespace = "app.coastal.android"
    compileSdk { version = release(37) { minorApiLevel = 1 } }
    defaultConfig {
        applicationId = "app.coastal.android"
        minSdk = 26
        targetSdk = 37
        versionCode = providers.gradleProperty("versionCode").orNull?.toInt() ?: 1
        versionName = "1.0.0"
        buildConfigField("String", "PUBLISHER", literal(publisher))
        buildConfigField("String", "CONTACT", literal(contact))
    }
    buildTypes {
        release { isMinifyEnabled = false }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    buildFeatures {
        compose = true
        buildConfig = true
    }
    testOptions.unitTests {
        isIncludeAndroidResources = true
        all {
            it.systemProperty("roborazzi.test.record", "true")
            it.maxHeapSize = "2g"
            it.testLogging.events("started", "failed", "passed")
        }
    }
}

dependencies {
    implementation(project(":core"))
    implementation(project(":board"))
    implementation(platform(libs.bom))
    implementation(libs.activity)
    implementation(libs.exif)
    implementation(libs.ui)
    implementation(libs.foundation)
    implementation(libs.material)
    implementation(libs.runtime)
    implementation(libs.viewmodel)
    implementation(libs.coroutines)
    implementation(libs.datastore)
    implementation(libs.room)
    ksp(libs.compiler)
    implementation(libs.json)
    testImplementation(libs.junit)
    testImplementation(libs.robolectric)
    testImplementation(libs.roborazzi)
    testImplementation(libs.testui)
    debugImplementation(libs.testmanifest)
}
