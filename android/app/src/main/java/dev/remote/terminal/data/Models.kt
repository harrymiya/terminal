package dev.remote.terminal.data

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import com.jcraft.jsch.JSch
import com.jcraft.jsch.KeyPair
import java.io.ByteArrayOutputStream
import org.json.JSONArray
import org.json.JSONObject
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

data class ProjectDirectory(
    val id: String,
    val name: String,
    val path: String,
    val icon: String = "📁",
)

data class WechatFriendOpenIdMapping(
    val id: String,
    val nickname: String,
    val openId: String,
)

data class DownloadedFileRecord(
    val id: String,
    val hostName: String,
    val remotePath: String,
    val localPath: String,
    val uri: String,
    val displayName: String,
    val mimeType: String,
    val sizeBytes: Long,
    val downloadedAt: Long,
)

data class OperationLogEntry(
    val id: String,
    val createdAt: Long,
    val updatedAt: Long = createdAt,
    val hostId: String,
    val hostName: String,
    val sshUsername: String,
    val directoryId: String,
    val directoryName: String,
    val directoryPath: String,
    val agentId: String,
    val agentName: String,
    val agentCommand: String,
    val sessionId: String,
    val sessionName: String,
    val client: String = "android",
    val action: String = "open",
    val account: String = "",
    val agentIcon: String = "",
    val titleSource: String = "default",
)

data class HostProfile(
    val id: String,
    val name: String,
    val address: String,
    val port: Int,
    val username: String,
    val password: String = "",
    val icon: String = "⌘",
    val directories: List<ProjectDirectory> = emptyList(),
    val syncFingerprint: String = "",
    val syncId: String = "",
    val lanAddress: String = "",
    val externalAddress: String = address,
    val legacyAddress: String = address,
    val lanPort: Int = port,
    val externalPort: Int = port,
    val agents: List<AgentPreset>? = null,
    val selectedAgent: String? = null,
    val selectedAgentCommand: String? = null,
)

data class HostEndpoint(
    val address: String,
    val port: Int,
    val isLan: Boolean,
)

fun HostProfile.endpoints(): List<HostEndpoint> {
    val list = mutableListOf<HostEndpoint>()
    if (lanAddress.isNotBlank() && lanPort in 1..65535) {
        list.add(HostEndpoint(lanAddress.trim(), lanPort, isLan = true))
    }
    if (externalAddress.isNotBlank() && externalPort in 1..65535) {
        list.add(HostEndpoint(externalAddress.trim(), externalPort, isLan = false))
    }
    if (list.isEmpty() && lanAddress.isBlank() && externalAddress.isBlank() && address.isNotBlank() && port in 1..65535) {
        list.add(HostEndpoint(address.trim(), port, isLan = false))
    }
    return list.distinctBy { it.address to it.port }
}

fun HostProfile.hasValidConfiguredPorts(): Boolean {
    val hasLan = lanAddress.isNotBlank()
    val hasExternal = externalAddress.isNotBlank()
    if (!hasLan && !hasExternal) return address.isNotBlank() && port in 1..65535
    return (!hasLan || lanPort in 1..65535) && (!hasExternal || externalPort in 1..65535)
}

data class HostRoute(
    val address: String,
    val port: Int,
    val isLan: Boolean,
    val reachable: Boolean = true,
)

object HostRouteResolver {
    private val routeCache = java.util.concurrent.ConcurrentHashMap<String, HostRoute>()
    private val resolvedHostIds = java.util.concurrent.ConcurrentHashMap.newKeySet<String>()
    private val _routes = kotlinx.coroutines.flow.MutableStateFlow<Map<String, HostRoute>>(emptyMap())
    val routes: kotlinx.coroutines.flow.StateFlow<Map<String, HostRoute>> = _routes

    fun getRoute(hostId: String): HostRoute? = routeCache[hostId]

    fun updateRoute(hostId: String, route: HostRoute) {
        routeCache[hostId] = route
        resolvedHostIds.add(hostId)
        _routes.value = routeCache.toMap()
    }

    fun invalidate(hostId: String) {
        resolvedHostIds.remove(hostId)
    }

    fun isPortReachable(address: String, port: Int, timeoutMs: Int): Boolean {
        if (address.isBlank() || port !in 1..65535) return false
        return try {
            java.net.Socket().use { socket ->
                socket.connect(java.net.InetSocketAddress(address, port), timeoutMs)
                true
            }
        } catch (_: Exception) {
            false
        }
    }

    suspend fun resolveHostRoute(host: HostProfile, force: Boolean = false): HostRoute = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
        if (!force && resolvedHostIds.contains(host.id)) {
            routeCache[host.id]?.let { return@withContext it }
        }
        val candidates = host.endpoints()
        for (ep in candidates) {
            val timeout = if (ep.isLan) 1200 else 1800
            if (isPortReachable(ep.address, ep.port, timeout)) {
                val route = HostRoute(ep.address, ep.port, ep.isLan, reachable = true)
                updateRoute(host.id, route)
                return@withContext route
            }
        }
        val fallback = candidates.firstOrNull() ?: HostEndpoint("", 0, false)
        val route = HostRoute(fallback.address, fallback.port, fallback.isLan, reachable = false)
        updateRoute(host.id, route)
        route
    }
}

data class AgentPreset(
    val id: String,
    val name: String,
    val command: String,
    val icon: String,
)

fun hostAgents(host: HostProfile?, globalAgents: List<AgentPreset>): List<AgentPreset> {
    if (host != null && host.agents != null && host.agents.isNotEmpty()) {
        return host.agents
    }
    return globalAgents
}

fun hostSelectedAgent(host: HostProfile?, availableAgents: List<AgentPreset>, store: LocalStore? = null): AgentPreset? {
    if (availableAgents.isEmpty()) return null
    if (host == null) return availableAgents.firstOrNull()

    val storedId = store?.loadHostSelectedAgent(host.id).orEmpty()
    if (storedId.isNotBlank()) {
        availableAgents.firstOrNull { it.id == storedId }?.let { return it }
    }

    if (!host.selectedAgent.isNullOrBlank()) {
        availableAgents.firstOrNull { it.id == host.selectedAgent }?.let { return it }
        val idx = host.selectedAgent.toIntOrNull()
        if (idx != null && idx in availableAgents.indices) {
            return availableAgents[idx]
        }
    }

    if (!host.selectedAgentCommand.isNullOrBlank()) {
        availableAgents.firstOrNull { it.command == host.selectedAgentCommand }?.let { return it }
    }

    return availableAgents.firstOrNull()
}

/** Returns the configured Codex CLI executable, including compatible codex2 builds. */
fun codexExecutable(command: String): String? {
    val executable = agentExecutable(command) ?: return null
    return executable.takeIf { it.substringAfterLast('/') in setOf("codex", "codex2", "codx") }
}

/** Returns the configured Claude Code CLI executable. */
fun claudeExecutable(command: String): String? {
    val executable = agentExecutable(command) ?: return null
    return executable.takeIf { it.substringAfterLast('/') in setOf("claude", "claude-code") }
}

/** Returns the configured Antigravity CLI executable, including compatible agy2 builds. */
fun antigravityExecutable(command: String): String? {
    val executable = agentExecutable(command) ?: return null
    return executable.takeIf { it.substringAfterLast('/') == "agy" || it.substringAfterLast('/') == "agy2" }
}

private val AgentExecutablePattern = Regex("""^\s*(?:"[^"]+"|'[^']+'|[^\s"']+)(?=\s|$)""")

private fun agentExecutable(command: String): String? =
    AgentExecutablePattern.find(command)?.value?.trimStart()?.removeSurrounding("\"")?.removeSurrounding("'")

fun quotaExecutable(command: String): String? =
    codexExecutable(command) ?: claudeExecutable(command) ?: antigravityExecutable(command)

data class QuotaWindow(val minutes: Int, val remainingPercent: Int, val resetsAt: Long? = null)

data class TerminalTask(
    val id: String,
    val host: HostProfile,
    val directory: ProjectDirectory,
    val agent: AgentPreset,
    val displayName: String,
    val titleSource: String = "default",
)

class LocalStore(context: Context) {
    companion object {
        private const val DEFAULT_SYNC_URL = "http://114.55.232.229:8080"
    }

    private val preferences = context.getSharedPreferences("remote_dev_terminal", Context.MODE_PRIVATE)
    private val vault = PasswordVault()

    private fun accountKeyFor(username: String): String = username.trim().lowercase(java.util.Locale.ROOT)
        .ifBlank { "local" }
        .let { name ->
            val digest = java.security.MessageDigest.getInstance("SHA-256").digest(name.toByteArray(Charsets.UTF_8))
            digest.joinToString("") { byte -> "%02x".format(byte) }.take(24)
        }

    private fun accountKey(): String = accountKeyFor(loadSyncUsername())

    private fun scoped(key: String): String = "account_${accountKey()}_$key"
    fun accountScopedPreferenceKey(key: String): String = scoped(key)

    /** Move data written by older app versions into the account that was active during upgrade. */
    init {
        val username = loadSyncUsername().trim()
        val migrationMarker = "account_data_migrated_v1_${accountKey()}"
        if (!preferences.getBoolean(migrationMarker, false)) {
            val editor = preferences.edit()
            val oldKeys = listOf(
                "hosts", "agents", "dirty_workspaces", "dirty_workspace_orders", "dirty_host_profiles", "downloaded_file_records", "sync_url", "sync_token",
                "wechat_friend_openid_mappings", "auto_sync_enabled", "offline_mode", "sync_interval_seconds",
                "auto_enter_enabled", "auto_enter_delay_seconds", "jarvis_stall_ringtone_uri",
                "jarvis_watch_speak_enabled", "agent_quota_interval_seconds", "device_layout_mode", "tiled_mode",
                "jarvis_enabled", "jarvis_wake_word", "jarvis_auto_confirm", "jarvis_notify_finished", "jarvis_sco_enabled",
                "jarvis_asr_mode", "jarvis_target_host_id", "jarvis_target_agent_command", "jarvis_model", "jarvis_effort",
                "jarvis_model_api_enabled", "jarvis_model_api_url", "jarvis_model_api_name", "jarvis_model_api_key",
                "jarvis_cloud_asr_enabled", "jarvis_cloud_asr_url", "jarvis_cloud_asr_model", "jarvis_cloud_asr_key",
                "trusted_host_keys", "operation_logs", "pending_session_sync", "auto_confirm_records", "antigravity_preset_migrated", "claude_default_removed",
            )
            oldKeys.forEach { key ->
                val value = preferences.all[key]
                if (value != null && !preferences.contains(scoped(key))) {
                    when (value) {
                        is String -> editor.putString(scoped(key), value)
                        is Boolean -> editor.putBoolean(scoped(key), value)
                        is Int -> editor.putInt(scoped(key), value)
                        is Long -> editor.putLong(scoped(key), value)
                        is Set<*> -> editor.putStringSet(scoped(key), value.filterIsInstance<String>().toSet())
                    }
                    editor.remove(key)
                }
            }
            preferences.all.forEach { (key, value) ->
                val revision = key.startsWith("workspace_revision_") || key.startsWith("agent_revision_")
                val accountEntry = revision || key.startsWith("password_") ||
                    key.startsWith("host_selected_agent_") || key.startsWith("sync_token_")
                if (accountEntry) {
                    val scopedKey = scoped(key)
                    if (!preferences.contains(scopedKey)) {
                        if (revision) {
                            val number = (value as? Number)?.toInt() ?: (value as? String)?.toIntOrNull()
                            if (number != null) editor.putInt(scopedKey, number)
                        } else if (value is String) {
                            editor.putString(scopedKey, value)
                        }
                    }
                    editor.remove(key)
                }
            }
            // Preserve only the currently authenticated account's remembered password.
            if (username.isNotBlank()) {
                preferences.getString("sync_password", null)?.let { editor.putString("sync_password_${accountKey()}", it) }
            }
            editor.remove("sync_password").putBoolean(migrationMarker, true).apply()
        }
    }

    fun sshPublicKey(): String? = preferences.getString("ssh_public_key", null)

    fun loadWechatFriendOpenIdMappings(): List<WechatFriendOpenIdMapping> = runCatching {
        val stored = preferences.getString(scoped("wechat_friend_openid_mappings"), null).orEmpty()
        if (stored.isBlank()) return emptyList()
        val serialized = when {
            stored.startsWith("enc:v1:") -> vault.decrypt(stored.removePrefix("enc:v1:"))
            stored.startsWith("[") -> stored // Read a pre-encryption local value if one exists.
            else -> ""
        }
        if (serialized.isBlank()) return emptyList()
        val items = JSONArray(serialized)
        (0 until items.length()).mapNotNull { index ->
            val item = items.optJSONObject(index) ?: return@mapNotNull null
            val nickname = item.optString("nickname").trim()
            val openId = item.optString("open_id").trim()
            if (nickname.isBlank() || openId.isBlank()) return@mapNotNull null
            WechatFriendOpenIdMapping(
                id = item.optString("id").ifBlank { java.util.UUID.randomUUID().toString() },
                nickname = nickname,
                openId = openId,
            )
        }
    }.getOrDefault(emptyList())

    fun saveWechatFriendOpenIdMappings(mappings: List<WechatFriendOpenIdMapping>) {
        val normalized = mappings.map { it.copy(nickname = it.nickname.trim(), openId = it.openId.trim()) }
        require(normalized.all { it.nickname.isNotBlank() && it.openId.isNotBlank() }) { "昵称和 OpenID 均不能为空。" }
        require(normalized.map { it.nickname.lowercase(java.util.Locale.ROOT) }.distinct().size == normalized.size) { "昵称不能重复。" }
        require(normalized.map { it.openId }.distinct().size == normalized.size) { "OpenID 不能重复。" }
        val serialized = JSONArray().apply {
            normalized.forEach { mapping ->
                put(JSONObject()
                    .put("id", mapping.id)
                    .put("nickname", mapping.nickname)
                    .put("open_id", mapping.openId))
            }
        }.toString()
        val saved = preferences.edit()
            .putString(scoped("wechat_friend_openid_mappings"), "enc:v1:${vault.encrypt(serialized)}")
            .commit()
        check(saved) { "无法保存微信好友 OpenID 映射。" }
    }

    @Synchronized
    fun loadDownloadedFileRecords(): List<DownloadedFileRecord> = runCatching {
        val stored = preferences.getString(scoped("downloaded_file_records"), null).orEmpty()
        if (!stored.startsWith("enc:v1:")) return emptyList()
        val items = JSONArray(vault.decrypt(stored.removePrefix("enc:v1:")))
        (0 until items.length()).mapNotNull { index ->
            val item = items.optJSONObject(index) ?: return@mapNotNull null
            val uri = item.optString("uri").trim()
            val name = item.optString("display_name").trim()
            if (uri.isBlank() || name.isBlank()) return@mapNotNull null
            DownloadedFileRecord(
                id = item.optString("id").ifBlank { java.util.UUID.randomUUID().toString() },
                hostName = item.optString("host_name"),
                remotePath = item.optString("remote_path"),
                localPath = item.optString("local_path"),
                uri = uri,
                displayName = name,
                mimeType = item.optString("mime_type", "application/octet-stream"),
                sizeBytes = item.optLong("size_bytes"),
                downloadedAt = item.optLong("downloaded_at"),
            )
        }.sortedByDescending { it.downloadedAt }
    }.getOrDefault(emptyList())

    @Synchronized
    fun addDownloadedFileRecord(record: DownloadedFileRecord) {
        val updated = (listOf(record) + loadDownloadedFileRecords().filterNot { it.id == record.id }).take(100)
        val serialized = JSONArray().apply {
            updated.forEach { item ->
                put(JSONObject()
                    .put("id", item.id)
                    .put("host_name", item.hostName)
                    .put("remote_path", item.remotePath)
                    .put("local_path", item.localPath)
                    .put("uri", item.uri)
                    .put("display_name", item.displayName)
                    .put("mime_type", item.mimeType)
                    .put("size_bytes", item.sizeBytes)
                    .put("downloaded_at", item.downloadedAt))
            }
        }.toString()
        val saved = preferences.edit()
            .putString(scoped("downloaded_file_records"), "enc:v1:${vault.encrypt(serialized)}")
            .commit()
        check(saved) { "无法保存下载记录。" }
    }

    @Synchronized
    fun deleteDownloadedFileRecord(id: String) {
        val remaining = loadDownloadedFileRecords().filterNot { it.id == id }
        val serialized = JSONArray().apply {
            remaining.forEach { item ->
                put(JSONObject()
                    .put("id", item.id)
                    .put("host_name", item.hostName)
                    .put("remote_path", item.remotePath)
                    .put("local_path", item.localPath)
                    .put("uri", item.uri)
                    .put("display_name", item.displayName)
                    .put("mime_type", item.mimeType)
                    .put("size_bytes", item.sizeBytes)
                    .put("downloaded_at", item.downloadedAt))
            }
        }.toString()
        val saved = preferences.edit()
            .putString(scoped("downloaded_file_records"), "enc:v1:${vault.encrypt(serialized)}")
            .commit()
        check(saved) { "无法更新下载记录。" }
    }

    fun loadDirtyWorkspaces(): Set<String> = preferences.getStringSet(scoped("dirty_workspaces"), emptySet())?.toSet().orEmpty()

    fun saveDirtyWorkspaces(hostIds: Set<String>) {
        preferences.edit().putStringSet(scoped("dirty_workspaces"), hostIds.toSet()).apply()
    }

    fun loadDirtyWorkspaceOrders(): Set<String> = preferences.getStringSet(scoped("dirty_workspace_orders"), emptySet())?.toSet().orEmpty()

    fun saveDirtyWorkspaceOrders(hostIds: Set<String>) {
        preferences.edit().putStringSet(scoped("dirty_workspace_orders"), hostIds.toSet()).apply()
    }

    fun loadDirtyHostProfiles(): Set<String> = preferences.getStringSet(scoped("dirty_host_profiles"), emptySet())?.toSet().orEmpty()

    fun saveDirtyHostProfiles(hostIds: Set<String>) {
        preferences.edit().putStringSet(scoped("dirty_host_profiles"), hostIds.toSet()).apply()
    }

    fun loadHostSelectedAgent(hostId: String): String = preferences.getString(scoped("host_selected_agent_$hostId"), "").orEmpty()

    fun saveHostSelectedAgent(hostId: String, agentId: String) {
        preferences.edit().putString(scoped("host_selected_agent_$hostId"), agentId).apply()
    }

    private fun loadRevision(key: String): Int {
        val value = preferences.all[scoped(key)]
        return (value as? Number)?.toInt() ?: (value as? String)?.toIntOrNull() ?: -1
    }

    fun loadWorkspaceRevision(identity: String): Int = loadRevision("workspace_revision_$identity")
    fun saveWorkspaceRevision(identity: String, revision: Int) {
        preferences.edit().putInt(scoped("workspace_revision_$identity"), revision).apply()
    }

    fun loadAgentRevision(identity: String): Int = loadRevision("agent_revision_$identity")
    fun saveAgentRevision(identity: String, revision: Int) {
        preferences.edit().putInt(scoped("agent_revision_$identity"), revision).apply()
    }

    fun loadSyncUrl(): String {
        preferences.getString(scoped("sync_url"), null)?.let { return it }
        val legacy = runCatching { JSONArray(preferences.getString(scoped("hosts"), "[]")) }.getOrNull()
        val value = (0 until (legacy?.length() ?: 0)).asSequence().mapNotNull { legacy?.optJSONObject(it)?.optString("sync_url") }.firstOrNull { it.isNotBlank() }
            ?: DEFAULT_SYNC_URL
        preferences.edit().putString(scoped("sync_url"), value).apply()
        return value
    }
    fun loadSyncToken(): String {
        preferences.getString(scoped("sync_token"), null)?.let { return vault.decrypt(it) }
        val ids = runCatching { JSONArray(preferences.getString(scoped("hosts"), "[]")) }.getOrNull()
        val legacy = (0 until (ids?.length() ?: 0)).asSequence().mapNotNull { ids?.optJSONObject(it)?.optString("id") }
            .map { vault.decrypt(preferences.getString(scoped("sync_token_$it"), null)) }.firstOrNull { it.isNotBlank() }.orEmpty()
        if (legacy.isNotBlank()) preferences.edit().putString(scoped("sync_token"), vault.encrypt(legacy)).apply()
        return legacy
    }
    fun saveSyncSettings(url: String, token: String) {
        preferences.edit().putString(scoped("sync_url"), url.trim()).putString(scoped("sync_token"), vault.encrypt(token)).apply()
    }

    fun loadTheme(): String = preferences.getString(scoped("theme"), "").orEmpty()
    fun saveTheme(theme: String) { preferences.edit().putString(scoped("theme"), theme).apply() }

    fun loadAutoSyncEnabled(): Boolean = preferences.getBoolean(scoped("auto_sync_enabled"), true)
    fun saveAutoSyncEnabled(enabled: Boolean) {
        preferences.edit().putBoolean(scoped("auto_sync_enabled"), enabled).apply()
    }

    fun loadOfflineMode(): Boolean = preferences.getBoolean(scoped("offline_mode"), false)
    fun saveOfflineMode(enabled: Boolean) {
        preferences.edit().putBoolean(scoped("offline_mode"), enabled).apply()
    }

    fun loadSyncIntervalSeconds(): Int = preferences.getInt(scoped("sync_interval_seconds"), 5).coerceIn(5, 300)
    fun saveSyncIntervalSeconds(seconds: Int) {
        preferences.edit().putInt(scoped("sync_interval_seconds"), seconds.coerceIn(5, 300)).apply()
    }

    @Synchronized
    fun enqueueSessionSync(task: TerminalTask, method: String, item: JSONObject? = null) {
        require(method == "PUT" || method == "DELETE")
        val current = runCatching { JSONArray(preferences.getString(scoped("pending_session_sync"), "[]")) }.getOrDefault(JSONArray())
        val account = loadSyncUsername().trim().lowercase()
        val sessionId = task.id.replace("-", "")
        val retained = (0 until current.length()).mapNotNull { current.optJSONObject(it) }
            .filterNot { pending ->
                pending.optString("host_id") == task.host.id &&
                    pending.optString("username") == task.host.username &&
                    pending.optString("session_id") == sessionId &&
                    pending.optString("account").lowercase() == account
            }
        val updated = JSONArray()
        retained.forEach { updated.put(it) }
        updated.put(JSONObject()
            .put("mutation_id", java.util.UUID.randomUUID().toString())
            .put("account", account)
            .put("host_id", task.host.id)
            .put("username", task.host.username)
            .put("session_id", sessionId)
            .put("method", method)
            .put("item", item))
        check(preferences.edit().putString(scoped("pending_session_sync"), updated.toString()).commit()) { "无法保存待同步会话变更" }
    }

    @Synchronized
    fun loadPendingSessionSync(accountName: String, host: HostProfile): List<JSONObject> {
        val account = accountName.trim().lowercase()
        val current = runCatching { JSONArray(preferences.getString(scoped("pending_session_sync"), "[]")) }.getOrDefault(JSONArray())
        return (0 until current.length()).mapNotNull { current.optJSONObject(it) }
            .filter { pending ->
                pending.optString("host_id") == host.id &&
                    pending.optString("username") == host.username &&
                    pending.optString("account").trim().lowercase() == account
            }
            .map { JSONObject(it.toString()) }
    }

    @Synchronized
    fun clearPendingSessionSync(mutationIds: Set<String>) {
        if (mutationIds.isEmpty()) return
        val current = runCatching { JSONArray(preferences.getString(scoped("pending_session_sync"), "[]")) }.getOrDefault(JSONArray())
        val updated = JSONArray()
        var changed = false
        for (index in 0 until current.length()) {
            val item = current.optJSONObject(index) ?: continue
            if (item.optString("mutation_id") in mutationIds) changed = true else updated.put(item)
        }
        if (changed) check(preferences.edit().putString(scoped("pending_session_sync"), updated.toString()).commit()) { "无法清理已同步会话变更" }
    }

    @Synchronized
    fun remapPendingSessionSyncHostIds(remaps: Map<String, String>) {
        if (remaps.isEmpty()) return
        val current = runCatching { JSONArray(preferences.getString(scoped("pending_session_sync"), "[]")) }.getOrDefault(JSONArray())
        val updated = JSONArray()
        var changed = false
        for (index in 0 until current.length()) {
            val item = current.optJSONObject(index) ?: continue
            val oldHostId = item.optString("host_id")
            val canonicalId = remaps[oldHostId]
            if (canonicalId != null && canonicalId != oldHostId) {
                item.put("host_id", canonicalId)
                changed = true
            }
            updated.put(item)
        }
        if (changed) check(preferences.edit().putString(scoped("pending_session_sync"), updated.toString()).commit()) { "无法更新待同步会话主机标识" }
    }

    fun loadSyncUsername(): String = preferences.getString("sync_username", "").orEmpty()
    fun loadSyncPassword(): String = vault.decrypt(preferences.getString("sync_password_${accountKey()}", null))
    fun saveSyncCredentials(username: String, password: String, remember: Boolean) {
        val targetAccountKey = accountKeyFor(username)
        val editor = preferences.edit().putString("sync_username", username.trim())
        if (remember) editor.putString("sync_password_${targetAccountKey}", vault.encrypt(password)) else editor.remove("sync_password_${targetAccountKey}")
        editor.apply()
    }

    @Synchronized
    fun generateSshKey(): String {
        sshPublicKey()?.let { return it }
        val pair = KeyPair.genKeyPair(JSch(), KeyPair.RSA, 3072)
        try {
            val privateBytes = ByteArrayOutputStream().also { pair.writePrivateKey(it) }.toByteArray()
            val publicBytes = ByteArrayOutputStream().also { pair.writePublicKey(it, "remote-dev-terminal") }.toByteArray()
            val publicKey = String(publicBytes, Charsets.UTF_8).trim()
            val saved = preferences.edit().putString("ssh_private_key", vault.encrypt(String(privateBytes, Charsets.UTF_8)))
                .putString("ssh_public_key", publicKey).commit()
            check(saved) { "无法保存 SSH 密钥" }
            privateBytes.fill(0)
            return publicKey
        } finally {
            pair.dispose()
        }
    }

    fun addSshIdentity(jsch: JSch) {
        val encrypted = preferences.getString("ssh_private_key", null) ?: return
        val privateKey = vault.decrypt(encrypted)
        check(privateKey.isNotEmpty()) { "无法读取本机 SSH 私钥" }
        jsch.addIdentity("remote-dev-terminal", privateKey.toByteArray(Charsets.UTF_8), null, null)
    }

    fun loadHosts(): List<HostProfile> = runCatching {
        val items = JSONArray(preferences.getString(scoped("hosts"), "[]"))
        (0 until items.length()).map { index ->
            val item = items.getJSONObject(index)
            val dirs = item.optJSONArray("directories") ?: JSONArray()
            val directories = (0 until dirs.length()).map { n ->
                dirs.getJSONObject(n).let { ProjectDirectory(it.getString("id"), it.getString("name"), it.getString("path"), it.optString("icon", "📁")) }
            }
            val ags = item.optJSONArray("agents")
            val hostAgents = ags?.let { arr ->
                (0 until arr.length()).mapNotNull { n ->
                    arr.optJSONObject(n)?.let { a ->
                        AgentPreset(
                            id = a.optString("id", a.optString("name")),
                            name = a.optString("name"),
                            command = a.optString("command"),
                            icon = a.optString("icon", "✳"),
                        )
                    }
                }
            }
            val port = item.optInt("port", 0)
            val lanPort = if (item.has("lan_port") && !item.isNull("lan_port")) item.optInt("lan_port", port) else port
            val externalPort = if (item.has("external_port") && !item.isNull("external_port")) item.optInt("external_port", port) else port
            val selectedAgent = item.optString("selected_agent").takeIf { it.isNotBlank() }
                ?: item.optString("selected_agent_id").takeIf { it.isNotBlank() }
            val selectedAgentCommand = item.optString("selected_agent_command").takeIf { it.isNotBlank() }
            HostProfile(
                id = item.getString("id"), name = item.getString("name"), address = item.optString("external_address", item.getString("address")),
                port = port, username = item.getString("username"),
                password = vault.decrypt(preferences.getString(scoped("password_${item.getString("id")}"), null)),
                icon = item.optString("icon", "⌘"), directories = directories,
                syncFingerprint = item.optString("sync_fingerprint", ""),
                syncId = item.optString("sync_id", ""),
                lanAddress = item.optString("lan_address", ""),
                externalAddress = item.optString("external_address", item.optString("address", "")),
                legacyAddress = item.optString("legacy_address", item.optString("address", "")),
                lanPort = lanPort,
                externalPort = externalPort,
                agents = hostAgents,
                selectedAgent = selectedAgent,
                selectedAgentCommand = selectedAgentCommand,
            )
        }
    }.getOrDefault(emptyList())

    fun loadHostPassword(hostId: String): String = runCatching {
        vault.decrypt(preferences.getString(scoped("password_$hostId"), null))
    }.getOrDefault("")

    fun removeHostPassword(hostId: String) {
        preferences.edit().remove(scoped("password_$hostId")).apply()
    }

    fun saveHosts(hosts: List<HostProfile>) {
        val existingPasswords = loadHosts().associate { it.id to it.password }
        val root = JSONArray()
        hosts.forEach { host ->
            val dirs = JSONArray()
            host.directories.forEach { dirs.put(JSONObject().put("id", it.id).put("name", it.name).put("path", it.path).put("icon", it.icon)) }
            val hostObj = JSONObject().put("id", host.id).put("name", host.name).put("address", host.externalAddress.ifBlank { host.lanAddress })
                .put("port", host.port).put("lan_port", host.lanPort).put("external_port", host.externalPort)
                .put("username", host.username).put("icon", host.icon).put("directories", dirs)
                .put("sync_fingerprint", host.syncFingerprint).put("sync_id", host.syncId.trim())
                .put("lan_address", host.lanAddress).put("external_address", host.externalAddress).put("legacy_address", host.legacyAddress)
            if (host.agents != null) {
                val agsArray = JSONArray()
                host.agents.forEach { ag ->
                    agsArray.put(JSONObject().put("id", ag.id).put("name", ag.name).put("command", ag.command).put("icon", ag.icon))
                }
                hostObj.put("agents", agsArray)
            }
            host.selectedAgent?.let { hostObj.put("selected_agent", it) }
            host.selectedAgentCommand?.let { hostObj.put("selected_agent_command", it) }
            root.put(hostObj)
            val effectivePassword = host.password.ifBlank { existingPasswords[host.id].orEmpty().ifBlank { loadHostPassword(host.id) } }
            if (effectivePassword.isNotBlank()) {
                preferences.edit().putString(scoped("password_${host.id}"), vault.encrypt(effectivePassword)).apply()
            }
        }
        if (hosts.isNotEmpty()) {
            (existingPasswords.keys - hosts.map { it.id }.toSet()).forEach { preferences.edit().remove(scoped("password_$it")).apply() }
        }
        preferences.edit().putString(scoped("hosts"), root.toString()).apply()
    }

    fun loadAgents(): List<AgentPreset> {
        var agents = runCatching {
            val items = JSONArray(preferences.getString(scoped("agents"), null) ?: "")
            (0 until items.length()).map { items.getJSONObject(it).let { a -> AgentPreset(a.getString("id"), a.getString("name"), a.getString("command"), a.optString("icon", "✳")) } }
        }.getOrElse {
            listOf(
                AgentPreset("codex", "Codex", "codex", "✳"),
                AgentPreset("opencode", "OpenCode", "opencode", "⌘"),
                AgentPreset("antigravity", "Antigravity", "agy", "🚀"),
                AgentPreset("shell", "Shell", "bash -l", "brand:shell"),
            )
        }
        val addAntigravity = !preferences.getBoolean(scoped("antigravity_preset_migrated"), false)
        val removeDefaultClaude = !preferences.getBoolean(scoped("claude_default_removed"), false)
        if (addAntigravity || removeDefaultClaude) {
            if (addAntigravity && agents.none { it.id == "antigravity" || it.command.trim() == "agy" }) {
                agents = agents + AgentPreset("antigravity", "Antigravity", "agy", "🚀")
            }
            if (removeDefaultClaude) {
                agents = agents.filterNot { it == AgentPreset("claude", "Claude Code", "claude", "◈") }
            }
            saveAgents(agents)
            preferences.edit().putBoolean(scoped("antigravity_preset_migrated"), true)
                .putBoolean(scoped("claude_default_removed"), true).apply()
        }
        return agents
    }

    fun saveAgents(agents: List<AgentPreset>) {
        val array = JSONArray()
        agents.forEach { array.put(JSONObject().put("id", it.id).put("name", it.name).put("command", it.command).put("icon", it.icon)) }
        preferences.edit().putString(scoped("agents"), array.toString()).apply()
    }

    fun loadAutoEnterEnabled(): Boolean = preferences.getBoolean(scoped("auto_enter_enabled"), false)

    fun saveAutoEnterEnabled(enabled: Boolean) {
        preferences.edit().putBoolean(scoped("auto_enter_enabled"), enabled).apply()
    }

    fun loadAutoEnterDelaySeconds(): Int = preferences.getInt(scoped("auto_enter_delay_seconds"), 3).coerceIn(1, 30)

    fun saveAutoEnterDelaySeconds(seconds: Int) {
        preferences.edit().putInt(scoped("auto_enter_delay_seconds"), seconds.coerceIn(1, 30)).apply()
    }

    fun loadJarvisStallRingtoneUri(): String? = preferences.getString(scoped("jarvis_stall_ringtone_uri"), null)

    fun saveJarvisStallRingtoneUri(uri: String?) {
        val editor = preferences.edit()
        if (uri.isNullOrBlank()) editor.remove(scoped("jarvis_stall_ringtone_uri"))
        else editor.putString(scoped("jarvis_stall_ringtone_uri"), uri)
        editor.apply()
    }

    internal fun loadJarvisSpeakerProfile(key: String = scoped("jarvis_speaker_profile")): FloatArray? = runCatching {
        vault.decrypt(preferences.getString(key, null))
            .split(',').map(String::toFloat).toFloatArray()
            .takeIf { samples -> samples.isNotEmpty() && samples.all(Float::isFinite) }
    }.getOrNull()

    internal fun saveJarvisSpeakerProfile(profile: FloatArray?, key: String = scoped("jarvis_speaker_profile")) {
        val editor = preferences.edit()
        if (profile == null) editor.remove(key)
        else editor.putString(key, vault.encrypt(profile.joinToString(",")))
        editor.apply()
    }

    fun loadJarvisWatchSpeakEnabled(): Boolean = preferences.getBoolean(scoped("jarvis_watch_speak_enabled"), true)

    fun saveJarvisWatchSpeakEnabled(enabled: Boolean) {
        preferences.edit().putBoolean(scoped("jarvis_watch_speak_enabled"), enabled).apply()
    }

    fun loadQuotaIntervalSeconds(): Int = preferences.getInt(scoped("agent_quota_interval_seconds"), 60).coerceIn(15, 300)

    fun saveQuotaIntervalSeconds(seconds: Int) {
        preferences.edit().putInt(scoped("agent_quota_interval_seconds"), seconds.coerceIn(15, 300)).apply()
    }

    fun loadDeviceLayoutMode(): String = preferences.getString(scoped("device_layout_mode"), "auto").orEmpty().ifBlank { "auto" }

    fun saveDeviceLayoutMode(mode: String) {
        preferences.edit().putString(scoped("device_layout_mode"), mode.trim().lowercase()).apply()
    }

    fun loadTiledMode(): Boolean = preferences.getBoolean(scoped("tiled_mode"), true)

    fun loadJarvisEnabled(): Boolean = preferences.getBoolean(scoped("jarvis_enabled"), true)
    fun saveJarvisEnabled(enabled: Boolean) = preferences.edit().putBoolean(scoped("jarvis_enabled"), enabled).apply()

    fun loadJarvisWakeWord(): String = preferences.getString(scoped("jarvis_wake_word"), "贾维斯") ?: "贾维斯"
    fun saveJarvisWakeWord(word: String) = preferences.edit().putString(scoped("jarvis_wake_word"), word).apply()

    fun loadJarvisAutoConfirm(): Boolean = preferences.getBoolean(scoped("jarvis_auto_confirm"), true)
    fun saveJarvisAutoConfirm(enabled: Boolean) = preferences.edit().putBoolean(scoped("jarvis_auto_confirm"), enabled).apply()

    fun loadJarvisNotifyFinished(): Boolean = preferences.getBoolean(scoped("jarvis_notify_finished"), true)
    fun saveJarvisNotifyFinished(enabled: Boolean) = preferences.edit().putBoolean(scoped("jarvis_notify_finished"), enabled).apply()

    fun loadJarvisBluetoothSco(): Boolean = preferences.getBoolean(scoped("jarvis_sco_enabled"), true)
    fun saveJarvisBluetoothSco(enabled: Boolean) = preferences.edit().putBoolean(scoped("jarvis_sco_enabled"), enabled).apply()

    fun loadJarvisAsrMode(): String = preferences.getString(scoped("jarvis_asr_mode"), "offline") ?: "offline"
    fun saveJarvisAsrMode(mode: String) = preferences.edit().putString(scoped("jarvis_asr_mode"), mode).apply()

    fun loadJarvisTargetHostId(): String = preferences.getString(scoped("jarvis_target_host_id"), "") ?: ""
    fun saveJarvisTargetHostId(hostId: String) = preferences.edit().putString(scoped("jarvis_target_host_id"), hostId).apply()

    fun loadJarvisTargetAgentCommand(): String = preferences.getString(scoped("jarvis_target_agent_command"), "") ?: ""
    fun saveJarvisTargetAgentCommand(cmd: String) = preferences.edit().putString(scoped("jarvis_target_agent_command"), cmd).apply()

    fun loadJarvisModel(): String = preferences.getString(scoped("jarvis_model"), "Gemini 3.8 Flash") ?: "Gemini 3.8 Flash"
    fun saveJarvisModel(model: String) = preferences.edit().putString(scoped("jarvis_model"), model).apply()

    fun loadJarvisEffort(): String = preferences.getString(scoped("jarvis_effort"), "low") ?: "low"
    fun saveJarvisEffort(effort: String) = preferences.edit().putString(scoped("jarvis_effort"), effort).apply()

    fun loadJarvisUsesModelApi(): Boolean = preferences.getBoolean(scoped("jarvis_model_api_enabled"), false)
    fun saveJarvisUsesModelApi(enabled: Boolean) =
        preferences.edit().putBoolean(scoped("jarvis_model_api_enabled"), enabled).apply()

    fun loadJarvisModelApiUrl(): String =
        preferences.getString(scoped("jarvis_model_api_url"), null) ?: dev.remote.terminal.jarvis.model.DEFAULT_MODEL_API_URL

    fun loadJarvisModelApiName(): String =
        preferences.getString(scoped("jarvis_model_api_name"), null) ?: dev.remote.terminal.jarvis.model.DEFAULT_MODEL_API_NAME

    fun hasJarvisModelApiKey(): Boolean = preferences.contains(scoped("jarvis_model_api_key"))

    internal class ModelApiSettings(val url: String, val model: String, val key: String)

    internal fun loadJarvisModelApiSettings(): ModelApiSettings {
        val values = preferences.all
        return ModelApiSettings(
            values[scoped("jarvis_model_api_url")] as? String ?: dev.remote.terminal.jarvis.model.DEFAULT_MODEL_API_URL,
            values[scoped("jarvis_model_api_name")] as? String ?: dev.remote.terminal.jarvis.model.DEFAULT_MODEL_API_NAME,
            vault.decrypt(values[scoped("jarvis_model_api_key")] as? String)
        )
    }

    fun saveJarvisModelApi(url: String, model: String, key: String) {
        val encrypted = vault.encrypt(key)
        val saved = preferences.edit()
            .putString(scoped("jarvis_model_api_url"), url)
            .putString(scoped("jarvis_model_api_name"), model)
            .putString(scoped("jarvis_model_api_key"), encrypted)
            .commit()
        check(saved) { "Could not persist model API settings" }
    }

    fun clearJarvisModelApiKey() = preferences.edit().remove(scoped("jarvis_model_api_key")).apply()

    fun loadJarvisCloudAsrEnabled(): Boolean = preferences.getBoolean(scoped("jarvis_cloud_asr_enabled"), false)
    fun saveJarvisCloudAsrEnabled(enabled: Boolean) = preferences.edit().putBoolean(scoped("jarvis_cloud_asr_enabled"), enabled).apply()

    fun loadJarvisCloudAsrUrl(): String =
        preferences.getString(scoped("jarvis_cloud_asr_url"), null) ?: "https://api.siliconflow.cn"

    fun loadJarvisCloudAsrModel(): String =
        preferences.getString(scoped("jarvis_cloud_asr_model"), null) ?: "FunAudioLLM/SenseVoiceSmall"

    fun hasJarvisCloudAsrKey(): Boolean = preferences.contains(scoped("jarvis_cloud_asr_key"))

    fun loadJarvisCloudAsrKey(): String =
        vault.decrypt(preferences.getString(scoped("jarvis_cloud_asr_key"), null))

    fun saveJarvisCloudAsr(url: String, model: String, key: String) {
        val editor = preferences.edit()
            .putString(scoped("jarvis_cloud_asr_url"), url.trim())
            .putString(scoped("jarvis_cloud_asr_model"), model.trim())
        if (key.isNotBlank()) {
            editor.putString(scoped("jarvis_cloud_asr_key"), vault.encrypt(key.trim()))
        }
        check(editor.commit()) { "Could not persist cloud ASR settings" }
    }

    fun clearJarvisCloudAsrKey() = preferences.edit().remove(scoped("jarvis_cloud_asr_key")).apply()

    fun saveTiledMode(tiled: Boolean) {
        preferences.edit().putBoolean(scoped("tiled_mode"), tiled).apply()
    }

    fun isHostKeyTrusted(address: String, port: Int, fingerprint: String): Boolean =
        preferences.getStringSet(scoped("trusted_host_keys"), emptySet()).orEmpty().contains("$address:$port|$fingerprint")

    fun trustHostKey(address: String, port: Int, fingerprint: String) {
        val keys = preferences.getStringSet(scoped("trusted_host_keys"), emptySet()).orEmpty().toMutableSet()
        keys += "$address:$port|$fingerprint"
        preferences.edit().putStringSet(scoped("trusted_host_keys"), keys).apply()
    }

    private fun loadAllOperationLogs(): List<OperationLogEntry> = runCatching {
        val raw = preferences.getString(scoped("operation_logs"), null) ?: return emptyList()
        val array = JSONArray(raw)
        (0 until array.length()).map { index ->
            val obj = array.getJSONObject(index)
            OperationLogEntry(
                id = obj.getString("id"),
                createdAt = obj.getLong("created_at"),
                updatedAt = obj.optLong("updated_at", obj.getLong("created_at")),
                hostId = obj.optString("host_id", ""),
                hostName = obj.optString("host_name", ""),
                sshUsername = obj.optString("ssh_username", ""),
                directoryId = obj.optString("directory_id", ""),
                directoryName = obj.optString("directory_name", ""),
                directoryPath = obj.optString("directory_path", ""),
                agentId = obj.optString("agent_id", ""),
                agentName = obj.optString("agent_name", ""),
                agentCommand = obj.optString("agent_command", ""),
                sessionId = obj.optString("session_id", ""),
                sessionName = obj.optString("session_name", ""),
                client = obj.optString("client", "android"),
                action = obj.optString("action", "open"),
                account = obj.optString("account", "").trim().lowercase(),
                agentIcon = obj.optString("agent_icon", ""),
                titleSource = obj.optString("title_source", "default"),
            )
        }.sortedByDescending { it.createdAt }
    }.getOrDefault(emptyList())

    fun loadOperationLogs(account: String = loadSyncUsername()): List<OperationLogEntry> {
        val target = account.trim().lowercase()
        return loadAllOperationLogs().filter { it.account == target }.take(200)
    }

    fun saveOperationLogs(logs: List<OperationLogEntry>) {
        val trimmed = logs.distinctBy { it.id }.sortedByDescending { it.createdAt }.take(500)
        val array = JSONArray()
        trimmed.forEach { entry ->
            array.put(
                JSONObject()
                    .put("id", entry.id)
                    .put("created_at", entry.createdAt)
                    .put("updated_at", entry.updatedAt)
                    .put("account", entry.account.trim().lowercase())
                    .put("host_id", entry.hostId)
                    .put("host_name", entry.hostName)
                    .put("ssh_username", entry.sshUsername)
                    .put("directory_id", entry.directoryId)
                    .put("directory_name", entry.directoryName)
                    .put("directory_path", entry.directoryPath)
                    .put("agent_id", entry.agentId)
                    .put("agent_name", entry.agentName)
                    .put("agent_command", entry.agentCommand)
                    .put("session_id", entry.sessionId)
                    .put("session_name", entry.sessionName)
                    .put("client", entry.client)
                    .put("action", entry.action)
                    .put("agent_icon", entry.agentIcon)
                    .put("title_source", entry.titleSource),
            )
        }
        preferences.edit().putString(scoped("operation_logs"), array.toString()).apply()
    }

    fun appendOperationLog(entry: OperationLogEntry): List<OperationLogEntry> {
        val normalized = entry.copy(account = entry.account.trim().lowercase())
        val merged = (listOf(normalized) + loadAllOperationLogs())
            .distinctBy { it.id }
            .sortedByDescending { it.createdAt }
            .take(500)
        saveOperationLogs(merged)
        return merged.filter { it.account == normalized.account }.take(200)
    }

    fun updateOperationLogSessionTitle(sessionId: String, title: String, titleSource: String): List<OperationLogEntry> {
        val normalizedId = sessionId.replace("-", "").lowercase()
        val updatedAt = System.currentTimeMillis()
        val updated = loadAllOperationLogs().map { entry ->
            if (entry.account == loadSyncUsername().trim().lowercase() && entry.sessionId.replace("-", "").lowercase() == normalizedId) {
                entry.copy(sessionName = title, titleSource = titleSource, updatedAt = updatedAt)
            } else entry
        }
        saveOperationLogs(updated)
        return updated.filter { it.account == loadSyncUsername().trim().lowercase() }.take(200)
    }

    fun mergeOperationLogs(remote: List<OperationLogEntry>, account: String = loadSyncUsername()): List<OperationLogEntry> {
        val target = account.trim().lowercase()
        val taggedRemote = remote.map { it.copy(account = target) }
        val merged = (taggedRemote + loadAllOperationLogs())
            .distinctBy { it.id }
            .sortedByDescending { it.createdAt }
            .take(500)
        saveOperationLogs(merged)
        return merged.filter { it.account == target }.take(200)
    }
}

private class PasswordVault {
    private val alias = "remote_dev_terminal_password_key"

    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(alias, null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
            generateKey()
        }
    }

    fun encrypt(value: String): String {
        if (value.isEmpty()) return ""
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key())
        val encrypted = cipher.doFinal(value.toByteArray(Charsets.UTF_8))
        return Base64.encodeToString(cipher.iv + encrypted, Base64.NO_WRAP)
    }

    fun decrypt(value: String?): String {
        if (value.isNullOrBlank()) return ""
        return runCatching {
            val data = Base64.decode(value, Base64.NO_WRAP)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, data.copyOfRange(0, 12)))
            String(cipher.doFinal(data.copyOfRange(12, data.size)), Charsets.UTF_8)
        }.getOrDefault("")
    }
}
