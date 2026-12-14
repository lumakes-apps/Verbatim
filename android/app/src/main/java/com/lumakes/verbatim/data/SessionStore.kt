package com.lumakes.verbatim.data

import android.content.Context
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

/**
 * 目前登入的伺服器；UI 觀察 [config]、[activeMac] 決定顯示登入頁、Navidrome 或遙控 Mac。
 * Mac 上的 Verbatim 也是一種伺服器：選了它，媒體庫與播放都交給那台 Mac。
 */
class SessionStore(context: Context) {
    private val store = ServerStore(context)
    private val prefs = context.getSharedPreferences("macs", Context.MODE_PRIVATE)
    private val _config = MutableStateFlow(store.load())
    val config: StateFlow<ServerConfig?> = _config.asStateFlow()

    private val _macs = MutableStateFlow(loadMacs())
    val macs: StateFlow<List<MacServer>> = _macs.asStateFlow()

    private val _activeMacId = MutableStateFlow(prefs.getString("active", null)?.takeIf { id -> _macs.value.any { it.id == id } })
    val activeMacId: StateFlow<String?> = _activeMacId.asStateFlow()

    fun login(config: ServerConfig) {
        store.save(config)
        _config.value = config
        useMac(null)
    }

    fun logout() {
        store.clear()
        _config.value = null
    }

    fun addMac(name: String, address: String, token: String) {
        // 同一台 Mac 重新配對：換掉舊的那筆
        val mac = MacServer(UUID.randomUUID().toString(), name, address, token)
        saveMacs(_macs.value.filterNot { it.address == address } + mac)
        useMac(mac.id)
    }

    fun removeMac(id: String) {
        saveMacs(_macs.value.filterNot { it.id == id })
        if (_activeMacId.value == id) useMac(null)
    }

    /** null：改用 Navidrome。 */
    fun useMac(id: String?) {
        _activeMacId.value = id
        prefs.edit().putString("active", id).apply()
    }

    private fun loadMacs(): List<MacServer> {
        val array = runCatching { JSONArray(prefs.getString("list", "[]")) }.getOrDefault(JSONArray())
        return (0 until array.length()).map { array.getJSONObject(it) }.map {
            MacServer(it.getString("id"), it.getString("name"), it.getString("address"), it.getString("token"))
        }
    }

    private fun saveMacs(list: List<MacServer>) {
        _macs.value = list
        val array = JSONArray(list.map { JSONObject().put("id", it.id).put("name", it.name).put("address", it.address).put("token", it.token) })
        prefs.edit().putString("list", array.toString()).apply()
    }
}
