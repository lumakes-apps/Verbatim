package com.lumakes.verbatim.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Button
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import com.lumakes.verbatim.data.ServerConfig
import com.lumakes.verbatim.data.SubsonicAuth
import com.lumakes.verbatim.data.SubsonicClient
import com.lumakes.verbatim.ui.theme.VerbatimTheme
import kotlinx.coroutines.launch

@Composable
fun LoginScreen(onLogin: (ServerConfig) -> Unit) {
    val c = VerbatimTheme.colors
    val scope = rememberCoroutineScope()
    var baseUrl by remember { mutableStateOf("https://") }
    var user by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    Column(
        Modifier.fillMaxSize().background(c.bg).statusBarsPadding().imePadding().padding(horizontal = 24.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Spacer(Modifier.height(48.dp))
        Text("Verbatim", style = VerbatimTheme.type.largeTitle, color = c.textPrimary)
        Text("連線到你的 Navidrome 伺服器", style = VerbatimTheme.type.body, color = c.textSecondary)
        Spacer(Modifier.height(12.dp))
        OutlinedTextField(baseUrl, { baseUrl = it }, label = { Text("伺服器網址") }, singleLine = true, modifier = Modifier.fillMaxWidth(),
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri))
        OutlinedTextField(user, { user = it }, label = { Text("帳號") }, singleLine = true, modifier = Modifier.fillMaxWidth())
        OutlinedTextField(password, { password = it }, label = { Text("密碼") }, singleLine = true, modifier = Modifier.fillMaxWidth(),
            visualTransformation = PasswordVisualTransformation(), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password))
        error?.let { Text(it, style = VerbatimTheme.type.caption, color = androidx.compose.material3.MaterialTheme.colorScheme.error) }
        Button(
            enabled = !busy && user.isNotBlank() && password.isNotEmpty(),
            onClick = {
                val salt = SubsonicAuth.newSalt()
                val config = ServerConfig(baseUrl.trim(), user.trim(), SubsonicAuth.token(password, salt), salt)
                scope.launch {
                    busy = true
                    error = null
                    runCatching { SubsonicClient(config).ping() }
                        .onSuccess { onLogin(config) }
                        .onFailure { error = "連線失敗：${it.message}" }
                    busy = false
                }
            },
            shape = RoundedCornerShape(12.dp),
            modifier = Modifier.fillMaxWidth().height(48.dp),
        ) { Text(if (busy) "連線中…" else "登入", style = VerbatimTheme.type.headline) }
    }
}
