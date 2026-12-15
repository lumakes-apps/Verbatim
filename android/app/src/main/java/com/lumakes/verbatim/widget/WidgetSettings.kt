package com.lumakes.verbatim.widget

import android.content.Context

enum class WidgetStyle { CARD, ART }

/** 自動跟隨系統深色模式，或固定白天／晚上配色。 */
enum class WidgetTheme(val label: String) { AUTO("自動"), DAY("白天"), NIGHT("晚上") }

/** 每個小工具各自的設定（以 appWidgetId 區分）。 */
data class WidgetSettings(
    /** 背景不透明度 0..100；只影響背景，文字與按鈕不變 */
    val opacity: Int = 100,
    val style: WidgetStyle = WidgetStyle.CARD,
    val theme: WidgetTheme = WidgetTheme.AUTO,
    val progress: Boolean = true,
) {
    companion object {
        /** 設定改了就加一，讓執行中的小工具重新讀取。 */
        val changes = kotlinx.coroutines.flow.MutableStateFlow(0)

        private fun prefs(context: Context) = context.getSharedPreferences("widgets", Context.MODE_PRIVATE)

        fun load(context: Context, id: Int): WidgetSettings {
            val p = prefs(context)
            return WidgetSettings(
                opacity = p.getInt("opacity_$id", 100),
                style = runCatching { WidgetStyle.valueOf(p.getString("style_$id", null)!!) }.getOrDefault(WidgetStyle.CARD),
                theme = runCatching { WidgetTheme.valueOf(p.getString("theme_$id", null)!!) }.getOrDefault(WidgetTheme.AUTO),
                progress = p.getBoolean("progress_$id", true),
            )
        }

        fun save(context: Context, id: Int, s: WidgetSettings) {
            prefs(context).edit()
                .putInt("opacity_$id", s.opacity)
                .putString("style_$id", s.style.name)
                .putString("theme_$id", s.theme.name)
                .putBoolean("progress_$id", s.progress)
                .apply()
            changes.value++
        }

        fun delete(context: Context, ids: IntArray) {
            val e = prefs(context).edit()
            ids.forEach { id -> listOf("opacity", "style", "theme", "progress").forEach { e.remove("${it}_$id") } }
            e.apply()
        }
    }
}
