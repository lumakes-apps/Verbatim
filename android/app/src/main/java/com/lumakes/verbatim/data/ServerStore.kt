package com.lumakes.verbatim.data

import android.content.Context

class ServerStore(context: Context) {
    private val prefs = context.getSharedPreferences("server", Context.MODE_PRIVATE)

    fun load(): ServerConfig? {
        val baseUrl = prefs.getString("baseUrl", null) ?: return null
        return ServerConfig(
            baseUrl = baseUrl,
            user = prefs.getString("user", "")!!,
            token = prefs.getString("token", "")!!,
            salt = prefs.getString("salt", "")!!,
        )
    }

    fun save(config: ServerConfig) {
        prefs.edit()
            .putString("baseUrl", config.baseUrl)
            .putString("user", config.user)
            .putString("token", config.token)
            .putString("salt", config.salt)
            .apply()
    }

    fun clear() {
        prefs.edit().clear().apply()
    }
}
