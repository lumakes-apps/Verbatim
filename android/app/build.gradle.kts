import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.compose)
}

android {
    namespace = "com.lumakes.verbatim"
    compileSdk = 36

    defaultConfig {
        applicationId = "com.lumakes.verbatim"
        minSdk = 31
        targetSdk = 36
        versionCode = 1
        versionName = "0.1.0"
        // USB 獨占模式的原生驅動（libusb）只編手機與模擬器常用的 64-bit ABI
        ndk { abiFilters += listOf("arm64-v8a", "x86_64") }
    }
    ndkVersion = "28.2.13676358"
    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
            version = "3.22.1"
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    buildFeatures {
        compose = true
        buildConfig = true
    }
    // 字型不壓縮，讓系統可以直接 mmap，不必整份讀進記憶體
    androidResources { noCompress += "ttf" }
}

dependencies {
    implementation(libs.media3.exoplayer)
    implementation(libs.media3.session)
    implementation(libs.media3.datasource)
    implementation(libs.media3.database)
    implementation(platform(libs.compose.bom))
    implementation(libs.compose.ui)
    implementation(libs.compose.material3)
    implementation(libs.activity.compose)
    implementation(libs.lifecycle.runtime.compose)
    implementation(libs.coil.compose)
    implementation(libs.coil.network)
    implementation(libs.haze)
    implementation(libs.palette)
    implementation(libs.compose.material.icons)
    implementation(libs.navigation.compose)
    implementation(libs.code.scanner)
    implementation(libs.glance.appwidget)
    implementation(libs.glance.material3)
    testImplementation(libs.junit)
    testImplementation(libs.org.json) // Android 的 org.json 在 JVM 單元測試裡是 stub
}

kotlin {
    compilerOptions { jvmTarget.set(JvmTarget.JVM_17) }
}
