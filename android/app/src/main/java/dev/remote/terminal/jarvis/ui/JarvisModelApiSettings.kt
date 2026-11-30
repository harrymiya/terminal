package dev.remote.terminal.jarvis.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.Alignment
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.OffsetMapping
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.TransformedText
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.remote.terminal.data.LocalStore
import dev.remote.terminal.jarvis.model.ApiChatModel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject

private val Ink = Color(0xFF0A0F15)
private val Panel = Color(0xFF121923)
private val PanelRaised = Color(0xFF192331)
private val Edge = Color(0xFF283646)
private val White = Color(0xFFEAF0F6)
private val Muted = Color(0xFF91A0B2)
private val Mint = Color(0xFF83E2BD)
private val Coral = Color(0xFFFF8278)

@Composable
internal fun JarvisModelApiSettings(store: LocalStore, onFormState: (dirty: Boolean, busy: Boolean) -> Unit) {
    var savedUrl by remember(store) { mutableStateOf(store.loadJarvisModelApiUrl()) }
    var savedModel by remember(store) { mutableStateOf(store.loadJarvisModelApiName()) }
    var hasSavedKey by remember(store) { mutableStateOf(store.hasJarvisModelApiKey()) }
    var url by remember(store) { mutableStateOf(savedUrl) }
    var model by remember(store) { mutableStateOf(savedModel) }
    var keyInput by remember(store) { mutableStateOf("") }
    var status by remember(store) { mutableStateOf("") }
    var testResult by remember(store) { mutableStateOf<TestResult?>(null) }
    var busy by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val focus = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    val reuseSavedKey = hasSavedKey && runCatching { ApiChatModel.endpoint(url) == ApiChatModel.endpoint(savedUrl) }.getOrDefault(false)
    val dirty = keyInput.isNotEmpty() || url.trim() != savedUrl || model.trim() != savedModel
    SideEffect { onFormState(dirty, busy) }

    fun submit(testOnly: Boolean) {
        if (busy) return
        fun fail(message: String) {
            if (testOnly) testResult = TestResult("连接失败", message) else status = message
        }
        focus.clearFocus()
        keyboard?.hide()
        val draftUrl = url.trim()
        val draftModel = model.trim()
        val draftKey = keyInput.trim()
        val endpoint = runCatching { ApiChatModel.endpoint(draftUrl) }.getOrElse {
            fail("请输入有效的 HTTPS API 地址。")
            return
        }
        if (draftModel.isBlank() || draftKey.any { it.isWhitespace() }) {
            fail("请填写模型名称和有效的 API Key。")
            return
        }
        busy = true
        status = if (testOnly) "" else "正在保存 API 配置…"
        if (testOnly) testResult = TestResult("正在测试连接", "正在检查地址、API Key 和模型响应。", running = true)
        scope.launch {
            try {
                val saved = withContext(Dispatchers.IO) { store.loadJarvisModelApiSettings() }
                val sameEndpoint = runCatching { ApiChatModel.endpoint(saved.url) == endpoint }.getOrDefault(false)
                val key = draftKey.ifBlank { saved.key.takeIf { sameEndpoint }.orEmpty() }
                if (key.isBlank()) {
                    if (sameEndpoint) hasSavedKey = false
                    fail("请为当前 API 地址输入 API Key。")
                } else if (testOnly) {
                    val response = ApiChatModel.complete(
                        draftUrl, draftModel, key,
                        """This is a connection test. Return exactly this JSON object: {"status":"ok"}""",
                        connectionTest = true
                    ).getOrThrow()
                    val valid = runCatching { JSONObject(response).optString("status") == "ok" }.getOrDefault(false)
                    testResult = if (valid) TestResult("连接成功", "API Key 和模型可用，已收到有效的 JSON 响应。")
                    else TestResult("测试未通过", "已连接 API，但模型未返回预期 JSON。请检查模型名称和 JSON 输出支持。")
                } else {
                    withContext(Dispatchers.IO) { store.saveJarvisModelApi(draftUrl, draftModel, key) }
                    savedUrl = draftUrl
                    savedModel = draftModel
                    hasSavedKey = true
                    keyInput = ""
                    status = "API 配置已保存，下次请求生效。"
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                fail(if (testOnly) e.message ?: "连接测试失败。" else "无法保存 API Key，请检查设备存储后重试。")
            } finally {
                busy = false
            }
        }
    }

    val tfColors = OutlinedTextFieldDefaults.colors(
        focusedBorderColor = Mint,
        unfocusedBorderColor = Edge,
        focusedLabelColor = Mint,
        unfocusedLabelColor = Muted,
        focusedTextColor = White,
        unfocusedTextColor = White,
        cursorColor = Mint
    )

    Surface(
        modifier = Modifier.fillMaxWidth(),
        color = Panel,
        shape = RoundedCornerShape(14.dp),
        border = BorderStroke(1.dp, Edge)
    ) {
        Column(
            modifier = Modifier.fillMaxWidth().padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text("模型 API 服务接入", color = White, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                Text("API 模式会把本轮请求、召回的记忆与相关状态发送给所配置的服务端点。", color = Muted, fontSize = 12.sp, lineHeight = 17.sp)
            }
            OutlinedTextField(
                value = url,
                onValueChange = { url = it; status = "" },
                enabled = !busy,
                label = { Text("API Base URL") },
                singleLine = true,
                modifier = Modifier.fillMaxWidth(),
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri),
                colors = tfColors
            )
            OutlinedTextField(
                value = model,
                onValueChange = { model = it; status = "" },
                enabled = !busy,
                label = { Text("模型名称") },
                singleLine = true,
                modifier = Modifier.fillMaxWidth(),
                colors = tfColors
            )
            OutlinedTextField(
                value = keyInput,
                onValueChange = { keyInput = it; status = "" },
                enabled = !busy,
                label = { Text("API Key") },
                singleLine = true,
                modifier = Modifier.fillMaxWidth(),
                visualTransformation = if (reuseSavedKey && keyInput.isEmpty()) SavedKeyMask else ApiKeyPasswordMask,
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, imeAction = ImeAction.Done),
                keyboardActions = KeyboardActions(onDone = { submit(false) }),
                supportingText = {
                    Text(
                        when {
                            reuseSavedKey && keyInput.isEmpty() -> "输入新 Key 可替换。"
                            reuseSavedKey -> "点击保存后替换已保存的 Key。"
                            hasSavedKey -> "API 地址已更改，请输入新地址对应的 Key。"
                            else -> "尚未保存 API Key。"
                        },
                        color = Muted,
                        fontSize = 11.sp
                    )
                },
                colors = tfColors
            )
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                Button(
                    onClick = { submit(false) },
                    enabled = !busy,
                    modifier = Modifier.weight(1f).height(42.dp),
                    shape = RoundedCornerShape(10.dp),
                    colors = ButtonDefaults.buttonColors(containerColor = Mint, contentColor = Ink)
                ) {
                    Text("保存 API 配置", fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                }
                OutlinedButton(
                    onClick = { submit(true) },
                    enabled = !busy,
                    modifier = Modifier.weight(1f).height(42.dp),
                    shape = RoundedCornerShape(10.dp),
                    border = BorderStroke(1.dp, Edge),
                    colors = ButtonDefaults.outlinedButtonColors(contentColor = White)
                ) {
                    Text("测试连接", fontSize = 13.sp, fontWeight = FontWeight.Medium)
                }
            }
            if (status.isNotBlank()) {
                val isError = status.contains("失败") || status.contains("无法") || status.contains("请")
                Text(
                    status,
                    modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
                    color = if (isError) Coral else Mint,
                    fontSize = 12.sp
                )
            }
            if (hasSavedKey) {
                TextButton(
                    onClick = {
                        store.clearJarvisModelApiKey()
                        hasSavedKey = false
                        keyInput = ""
                        status = "本机已保存的 API Key 已清除。"
                    },
                    enabled = !busy,
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Text("清除已保存的 API Key", color = Coral, fontSize = 12.sp)
                }
            }
        }
    }
    testResult?.let { result ->
        AlertDialog(
            onDismissRequest = { if (!result.running) testResult = null },
            containerColor = Panel,
            title = { Text(result.title, color = White, fontSize = 16.sp, fontWeight = FontWeight.SemiBold) },
            text = {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    if (result.running) CircularProgressIndicator(Modifier.size(20.dp), color = Mint, strokeWidth = 2.dp)
                    Text(result.detail, Modifier.semantics { liveRegion = LiveRegionMode.Polite },
                        color = Muted, fontSize = 13.sp)
                }
            },
            confirmButton = {
                if (!result.running) {
                    TextButton(onClick = { testResult = null }) {
                        Text("知道了", color = Mint, fontSize = 13.sp)
                    }
                }
            }
        )
    }
}

private val ApiKeyPasswordMask = PasswordVisualTransformation()

// The saved key stays in the vault. All positions in its display mask map to the empty input.
private val SavedKeyMask = VisualTransformation { text ->
    if (text.isEmpty()) {
        TransformedText(AnnotatedString("••••••••"), object : OffsetMapping {
            override fun originalToTransformed(offset: Int): Int = 0
            override fun transformedToOriginal(offset: Int): Int = 0
        })
    } else {
        ApiKeyPasswordMask.filter(text)
    }
}

private data class TestResult(val title: String, val detail: String, val running: Boolean = false)

