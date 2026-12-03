package dev.remote.terminal.update

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Environment
import androidx.core.content.FileProvider
import dev.remote.terminal.BuildConfig
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.URI
import java.net.URL
import java.security.MessageDigest
import java.util.Locale

data class AppUpdate(
    val versionCode: Int,
    val versionName: String,
    val apkUrl: String,
    val sha256: String,
    val size: Long,
    val updateLog: String
)

/** Downloads only the fixed Wish HTTPS host and verifies the complete APK before install. */
object AppUpdateClient {
    private const val PREFS = "app_update"
    private const val CHECKED_AT = "checked_at"
    private const val CHECK_INTERVAL_MS = 6 * 60 * 60 * 1000L
    private const val MAX_APK_BYTES = 500L * 1024L * 1024L
    private const val BUFFER_SIZE = 64 * 1024
    @Volatile private var activeConnection: HttpURLConnection? = null

    /** Interrupt the current socket read while preserving the resumable partial file. */
    fun cancelDownload() {
        activeConnection?.disconnect()
    }

    suspend fun checkForUpdate(context: Context, forceCheck: Boolean = false): Result<AppUpdate?> =
        withContext(Dispatchers.IO) {
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val now = System.currentTimeMillis()
            if (!forceCheck && now - prefs.getLong(CHECKED_AT, 0L) < CHECK_INTERVAL_MS) {
                return@withContext Result.success(null)
            }
            runCatching {
                val manifestUrl = Uri.parse(BuildConfig.APP_UPDATE_MANIFEST_URL)
                    .buildUpon()
                    .appendQueryParameter("version_code", BuildConfig.VERSION_CODE.toString())
                    .build()
                    .toString()
                val connection = openGet(manifestUrl, allowedHost = BuildConfig.APP_UPDATE_MANIFEST_HOST)
                val envelope = try {
                    if (connection.responseCode !in 200..299) error("版本检查失败（HTTP ${connection.responseCode}）")
                    JSONObject(connection.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() })
                } finally {
                    connection.disconnect()
                }
                prefs.edit().putLong(CHECKED_AT, now).apply()
                require(!envelope.has("code") || envelope.optInt("code") == 0) { envelope.optString("msg", "版本检查失败") }
                val manifest = envelope.optJSONObject("data") ?: envelope
                if (manifest.optString("action") == "latest") return@runCatching null
                val packageName = manifest.optString("packageName", manifest.optString("package_name")).trim()
                require(packageName.isBlank() || packageName == context.packageName) { "更新清单中的应用包名不匹配" }
                val versionCode = manifest.optInt("versionCode", manifest.optInt("version_code", 0))
                if (versionCode <= BuildConfig.VERSION_CODE) return@runCatching null
                val versionName = manifest.optString("versionName", manifest.optString("version_name")).trim()
                val apkUrlValue = manifest.optString("apkUrl", manifest.optString("apk_url", manifest.optString("download_url"))).trim()
                val apkUrl = if (apkUrlValue.startsWith("/")) {
                    BuildConfig.APP_UPDATE_BASE_URL + apkUrlValue
                } else {
                    apkUrlValue
                }
                val sha256 = manifest.optString("sha256").trim().lowercase(Locale.ROOT)
                val size = manifest.optLong("size", 0L)
                require(versionName.isNotBlank()) { "更新清单缺少版本名称" }
                require(sha256.matches(Regex("[a-f0-9]{64}"))) { "更新清单中的 SHA-256 无效" }
                require(size in 1..MAX_APK_BYTES) { "更新包大小无效" }
                require(isAllowedDownloadUrl(apkUrl)) { "更新下载地址不属于配置的 Wish HTTPS 服务" }
                AppUpdate(versionCode, versionName, apkUrl, sha256, size, manifest.optString("updateLog", manifest.optString("update_log")).trim())
            }
        }

    suspend fun download(context: Context, update: AppUpdate, onProgress: (Int) -> Unit = {}): Result<File> =
        withContext(Dispatchers.IO) {
            runCatching {
                require(isAllowedDownloadUrl(update.apkUrl)) { "更新下载地址不属于配置的 Wish HTTPS 服务" }
                val directory = File(context.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS), "Remote Dev Terminal/updates")
                check(directory.exists() || directory.mkdirs()) { "无法创建更新下载目录" }
                val destination = File(directory, "RemoteDevTerminal-update.apk")
                val partial = File(directory, "RemoteDevTerminal-update.apk.part")
                val metadata = File(directory, "RemoteDevTerminal-update.meta")
                val downloadIdentity = "${update.versionCode}:${update.size}:${update.sha256}"
                if (!metadata.isFile || metadata.readText() != downloadIdentity) {
                    partial.delete()
                    metadata.writeText(downloadIdentity)
                }
                var received = partial.length().coerceAtMost(update.size)
                if (partial.length() != received) partial.delete().also { received = 0L }
                if (received == update.size) {
                    val completedDigest = MessageDigest.getInstance("SHA-256")
                    partial.inputStream().buffered().use { input ->
                        val buffer = ByteArray(BUFFER_SIZE)
                        while (true) {
                            val count = input.read(buffer)
                            if (count < 0) break
                            completedDigest.update(buffer, 0, count)
                        }
                    }
                    val completedHash = completedDigest.digest().joinToString("") { "%02x".format(it) }
                    if (completedHash == update.sha256) {
                        destination.delete()
                        check(partial.renameTo(destination)) { "无法保存已校验的更新包" }
                        metadata.delete()
                        return@runCatching destination
                    }
                    partial.delete()
                    received = 0L
                }
                var retryWithoutResume = false
                while (received < update.size) {
                    val requestedOffset = received.takeIf { it > 0L && !retryWithoutResume }
                    val connection = openGet(update.apkUrl, requestedOffset)
                    activeConnection = connection
                    try {
                        val responseCode = connection.responseCode
                        if (responseCode == 416) {
                            if (received == update.size) break
                            partial.delete()
                            received = 0L
                            retryWithoutResume = true
                            continue
                        }
                        if (responseCode !in 200..299) error("下载失败（HTTP $responseCode）")
                        val append = requestedOffset != null && responseCode == HttpURLConnection.HTTP_PARTIAL
                        if (append) {
                            val contentRange = connection.getHeaderField("Content-Range").orEmpty()
                            require(contentRange.startsWith("bytes $requestedOffset-", ignoreCase = true)) {
                                "服务器返回的续传位置不匹配"
                            }
                        } else if (requestedOffset != null) {
                            // The Wish download proxy may ignore Range; restart from the full response body.
                            received = 0L
                            retryWithoutResume = false
                        }
                        val expectedResponseLength = update.size - if (append) requestedOffset!! else 0L
                        val declaredLength = connection.contentLengthLong
                        if (declaredLength > MAX_APK_BYTES || declaredLength > 0 && declaredLength != expectedResponseLength) {
                            error("更新包大小与版本清单不一致")
                        }

                        val digest = MessageDigest.getInstance("SHA-256")
                        if (append) partial.inputStream().buffered().use { input ->
                            val prefixBuffer = ByteArray(BUFFER_SIZE)
                            while (true) {
                                val count = input.read(prefixBuffer)
                                if (count < 0) break
                                digest.update(prefixBuffer, 0, count)
                            }
                        }
                        var lastReported = -1
                        withContext(Dispatchers.Main.immediate) {
                            onProgress(((received * 100L) / update.size).toInt().coerceIn(0, 100))
                        }
                        connection.inputStream.use { input ->
                            FileOutputStream(partial, append).buffered().use { output ->
                                val buffer = ByteArray(BUFFER_SIZE)
                                while (true) {
                                    val count = input.read(buffer)
                                    if (count < 0) break
                                    received += count
                                    if (received > MAX_APK_BYTES || received > update.size) error("更新包超过清单声明大小")
                                    digest.update(buffer, 0, count)
                                    output.write(buffer, 0, count)
                                    val progress = ((received * 100L) / update.size).toInt().coerceIn(0, 100)
                                    if (progress != lastReported) {
                                        lastReported = progress
                                        withContext(Dispatchers.Main.immediate) { onProgress(progress) }
                                    }
                                }
                            }
                        }
                        check(received == update.size) { "更新包下载不完整；已保留进度，重试时会继续下载" }
                        val actualHash = digest.digest().joinToString("") { "%02x".format(it) }
                        check(actualHash == update.sha256) {
                            partial.delete()
                            "更新包 SHA-256 校验失败，已清除不完整文件"
                        }
                        destination.delete()
                        check(partial.renameTo(destination)) { "无法保存已校验的更新包" }
                        metadata.delete()
                        return@runCatching destination
                    } finally {
                        if (activeConnection === connection) activeConnection = null
                        connection.disconnect()
                    }
                }
                error("下载状态无效")
            }
        }

    fun installerIntent(context: Context, apk: File): Intent {
        val uri: Uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", apk)
        return Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
    }

    fun unknownSourcesSettingsIntent(context: Context): Intent =
        Intent(android.provider.Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${context.packageName}"))

    fun canInstallPackages(context: Context): Boolean =
        android.os.Build.VERSION.SDK_INT < android.os.Build.VERSION_CODES.O || context.packageManager.canRequestPackageInstalls()

    private fun isAllowedHttpsUrl(raw: String, allowedHost: String): Boolean = runCatching {
        val uri = URI(raw)
        val expectedPort = if (allowedHost == BuildConfig.APP_UPDATE_CDN_HOST) 443 else BuildConfig.APP_UPDATE_PORT
        val validPort = if (uri.port == -1) expectedPort == 443 else uri.port == expectedPort
        uri.scheme.equals("https", ignoreCase = true) &&
            uri.host.equals(allowedHost, ignoreCase = true) &&
            uri.userInfo == null && validPort
    }.getOrDefault(false)

    private fun isAllowedDownloadUrl(raw: String): Boolean =
        isAllowedHttpsUrl(raw, BuildConfig.APP_UPDATE_DOWNLOAD_HOST) ||
            isAllowedHttpsUrl(raw, BuildConfig.APP_UPDATE_CDN_HOST)

    private fun openGet(
        rawUrl: String,
        rangeStart: Long? = null,
        allowedHost: String? = null,
    ): HttpURLConnection {
        val allowed = if (allowedHost == null) isAllowedDownloadUrl(rawUrl) else isAllowedHttpsUrl(rawUrl, allowedHost)
        require(allowed) { "仅允许从配置的 Wish HTTPS 地址获取更新" }
        return (URL(rawUrl).openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            instanceFollowRedirects = false
            connectTimeout = 10_000
            readTimeout = 60_000
            useCaches = false
            setRequestProperty("Accept", "application/json, application/vnd.android.package-archive, */*;q=0.8")
            setRequestProperty("Accept-Encoding", "identity")
            setRequestProperty("Cache-Control", "no-cache")
            if (rangeStart != null) setRequestProperty("Range", "bytes=$rangeStart-")
        }
    }
}
