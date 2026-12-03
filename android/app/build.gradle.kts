import java.net.URI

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
        versionCode = 186
        versionName = "1.2.54"
        val updateBaseUrl = providers.gradleProperty("appUpdateBaseUrl")
            .orElse("https://rxtest.shdmu-ch.com:18801")
            .get()
            .trimEnd('/')
        val updateOrigin = URI(updateBaseUrl)
        require(updateOrigin.scheme == "https" && !updateOrigin.host.isNullOrBlank() && updateOrigin.userInfo == null)
        val updateHost = updateOrigin.host
        val updatePort = if (updateOrigin.port == -1) 443 else updateOrigin.port
        buildConfigField("String", "APP_UPDATE_BASE_URL", "\"$updateBaseUrl\"")
        buildConfigField("String", "APP_UPDATE_MANIFEST_URL", "\"$updateBaseUrl/api/app/wish/remote-dev-terminal/version/latest\"")
        buildConfigField("String", "APP_UPDATE_MANIFEST_HOST", "\"$updateHost\"")
        buildConfigField("String", "APP_UPDATE_DOWNLOAD_HOST", "\"$updateHost\"")
        buildConfigField("int", "APP_UPDATE_PORT", "$updatePort")
        buildConfigField("String", "APP_UPDATE_CDN_HOST", "\"cdn.ruixinjiankang.com.cn\"")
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
