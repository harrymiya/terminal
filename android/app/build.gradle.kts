plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

android {
    namespace = "dev.remote.terminal"
    compileSdk = 36

    defaultConfig {
        applicationId = "dev.remote.terminal"
        minSdk = 26
        targetSdk = 35
        versionCode = 184
        versionName = "1.2.52"
        val updateDownloadHost = providers.gradleProperty("appUpdateDownloadHost")
            .orElse("rxapp.ruixinjiankang.com.cn")
            .get()
        buildConfigField("String", "APP_UPDATE_MANIFEST_URL", "\"https://$updateDownloadHost/downloads/remote-dev-terminal/version.json\"")
        buildConfigField("String", "APP_UPDATE_MANIFEST_HOST", "\"$updateDownloadHost\"")
        buildConfigField("String", "APP_UPDATE_DOWNLOAD_HOST", "\"$updateDownloadHost\"")
        val apkBuildTime = providers.gradleProperty("apkBuildTime").orElse("").get()
        buildConfigField("String", "APP_BUILD_TIME", "\"$apkBuildTime\"")
        ndk {
            abiFilters += listOf("arm64-v8a", "armeabi-v7a", "x86_64")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
    buildFeatures { compose = true; buildConfig = true }
    androidResources {
        noCompress += "onnx"
    }
    sourceSets.getByName("main").assets.srcDir(rootProject.projectDir.resolve("../assets"))
}

dependencies {
    implementation(files("libs/sherpa-onnx.aar"))
    implementation(platform("androidx.compose:compose-bom:2025.06.01"))
    implementation("androidx.activity:activity-compose:1.10.1")
    implementation("androidx.core:core-ktx:1.16.0")
    implementation("androidx.lifecycle:lifecycle-runtime-ktx:2.9.1")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.10.2")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-graphics")
    implementation("androidx.compose.ui:ui-tooling-preview")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("com.github.mwiede:jsch:0.2.25")
    debugImplementation("androidx.compose.ui:ui-tooling")
}
