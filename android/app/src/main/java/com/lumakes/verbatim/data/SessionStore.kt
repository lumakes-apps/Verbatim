package com.lumakes.verbatim.data

import android.content.Context
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** 目前登入的伺服器；UI 觀察 [config] 決定顯示登入頁或主畫面。 */
class SessionStore(context: Context) {
    private val store = ServerStore(context)
    private val _config = MutableStateFlow(store.load())
    val config: StateFlow<ServerConfig?> = _config.asStateFlow()

    fun login(config: ServerConfig) {
        store.save(config)
        _config.value = config
    }

    fun logout() {
        store.clear()
        _config.value = null
    }
}
