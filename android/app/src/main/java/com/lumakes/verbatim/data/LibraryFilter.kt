package com.lumakes.verbatim.data

import android.content.Context
import android.content.SharedPreferences
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/**
 * 媒體庫開關。存「關掉的媒體庫」，伺服器新增的媒體庫預設會是開的。
 * 依伺服器分開存（媒體庫 ID 只在同一台伺服器有意義）。
 */
object LibraryFilter {
    private lateinit var prefs: SharedPreferences
    private var key = ""

    private val _folders = MutableStateFlow<List<MusicFolder>>(emptyList())
    val folders: StateFlow<List<MusicFolder>> = _folders.asStateFlow()

    private val _disabled = MutableStateFlow<Set<String>>(emptySet())
    val disabled: StateFlow<Set<String>> = _disabled.asStateFlow()

    fun init(context: Context) {
        if (!::prefs.isInitialized) prefs = context.getSharedPreferences("libraries", Context.MODE_PRIVATE)
    }

    /** 切換伺服器（登入）時呼叫，載入這台伺服器的設定。 */
    fun bind(config: ServerConfig) {
        key = "disabled:${config.baseUrl}|${config.user}"
        _disabled.value = prefs.getStringSet(key, emptySet())!!.toSet()
    }

    fun setFolders(folders: List<MusicFolder>) {
        _folders.value = folders
    }

    /** 至少要留一個媒體庫開著；回傳是否成功。 */
    fun setEnabled(id: String, enabled: Boolean): Boolean {
        val next = if (enabled) _disabled.value - id else _disabled.value + id
        if (effective(_folders.value, next) == null) return false
        _disabled.value = next
        prefs.edit().putStringSet(key, next).apply()
        return true
    }

    /**
         * 要送給伺服器的 musicFolderId：
         * - 空清單：不篩選（全部開著，或還不知道有哪些媒體庫）
         * - null：全部被關掉（不允許）
         */
        fun effective(all: List<MusicFolder>, disabled: Set<String>): List<String>? {
            if (all.isEmpty()) return emptyList()
            val enabled = all.map { it.id }.filterNot { it in disabled }
            return when {
                enabled.isEmpty() -> null
                enabled.size == all.size -> emptyList()
                else -> enabled
            }
        }

    fun currentIds(): List<String> = effective(_folders.value, _disabled.value) ?: emptyList()
}
