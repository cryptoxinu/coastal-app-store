plugins { alias(libs.plugins.library) }

android {
    namespace = "app.coastal.board"
    compileSdk = 37
    defaultConfig { minSdk = 26 }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}
dependencies {
    implementation(project(":core"))
    implementation(libs.coroutines)
    testImplementation(libs.junit)
}
