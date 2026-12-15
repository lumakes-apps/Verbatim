import org.jetbrains.kotlin.gradle.dsl.JvmTarget
import java.security.MessageDigest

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

/**
 * 圖示檢查：Sym.kt 必須是依目前的 icons.txt 產生的，而且每個字形在三個 Phosphor 字型裡都要有。
 * 不符就編譯失敗，避免畫面上出現空白方塊。修正方法：執行 tools/icons/gen_icons.py。
 */
val verifyIcons by tasks.registering {
    val list = rootProject.file("tools/icons/icons.txt")
    val sym = file("src/main/java/com/lumakes/verbatim/ui/Sym.kt")
    val fonts = listOf("light", "regular", "fill").map { file("src/main/res/font/phosphor_$it.ttf") }
    inputs.files(list, sym, fonts)
    doLast {
        val fix = "執行 python3 tools/icons/gen_icons.py 重新產生"
        val hash = MessageDigest.getInstance("SHA-256").digest(list.readBytes())
            .joinToString("") { "%02x".format(it) }.take(16)
        val text = sym.readText()
        if ("icons.txt: $hash" !in text) throw GradleException("Sym.kt 跟 icons.txt 不一致：$fix")
        val glyphs = Regex("""const val (\w+)\s*= "\\u([0-9A-F]{4})"""").findAll(text)
            .associate { it.groupValues[1] to it.groupValues[2].toInt(16) }
        for (font in fonts) {
            val have = ttfCodepoints(font.readBytes())
            val missing = glyphs.filterValues { it !in have }.keys
            if (missing.isNotEmpty()) throw GradleException("${font.name} 缺少圖示 ${missing.joinToString()}：$fix")
        }
    }
}
tasks.named("preBuild") { dependsOn(verifyIcons) }

/** 讀 TrueType 字型 cmap（format 4 與 12）裡有對應字形的字碼。 */
fun ttfCodepoints(b: ByteArray): Set<Int> {
    fun u16(o: Int) = ((b[o].toInt() and 0xFF) shl 8) or (b[o + 1].toInt() and 0xFF)
    fun u32(o: Int) = (u16(o).toLong() shl 16 or u16(o + 2).toLong()).toInt()
    val tables = u16(4)
    val cmap = (0 until tables).map { 12 + it * 16 }.first { String(b, it, 4) == "cmap" }.let { u32(it + 8) }
    val out = HashSet<Int>()
    for (i in 0 until u16(cmap + 2)) {
        val sub = cmap + u32(cmap + 4 + i * 8 + 4)
        when (u16(sub)) {
            4 -> {
                val segs = u16(sub + 6) / 2
                val ends = sub + 14; val starts = ends + segs * 2 + 2
                val deltas = starts + segs * 2; val ranges = deltas + segs * 2
                for (s in 0 until segs) {
                    val start = u16(starts + s * 2); val end = u16(ends + s * 2)
                    val delta = u16(deltas + s * 2); val ro = u16(ranges + s * 2)
                    for (c in start..end) {
                        if (c == 0xFFFF) continue
                        val g = if (ro == 0) (c + delta) and 0xFFFF
                        else u16(ranges + s * 2 + ro + (c - start) * 2).let { if (it == 0) 0 else (it + delta) and 0xFFFF }
                        if (g != 0) out += c
                    }
                }
            }
            12 -> for (g in 0 until u32(sub + 12)) {
                val o = sub + 16 + g * 12
                for (c in u32(o)..u32(o + 4)) out += c
            }
        }
    }
    return out
}
