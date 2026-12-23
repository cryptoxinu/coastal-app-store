plugins {
    alias(libs.plugins.app)
    alias(libs.plugins.compose)
    alias(libs.plugins.serialization)
    alias(libs.plugins.ksp)
}

ksp { arg("room.schemaLocation", "$projectDir/schemas") }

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
        versionName = "0.1.0"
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
