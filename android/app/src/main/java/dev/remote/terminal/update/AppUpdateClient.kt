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

/** Downloads only the fixed release CDN host and verifies the complete APK before install. */
object AppUpdateClient {
    private const val PREFS = "app_update"
    private const val CHECKED_AT = "checked_at"
    private const val CHECK_INTERVAL_MS = 6 * 60 * 60 * 1000L
    private const val MAX_APK_BYTES = 500L * 1024L * 1024L
    private const val BUFFER_SIZE = 64 * 1024

    suspend fun checkForUpdate(context: Context, forceCheck: Boolean = false): Result<AppUpdate?> =
        withContext(Dispatchers.IO) {
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val now = System.currentTimeMillis()
            if (!forceCheck && now - prefs.getLong(CHECKED_AT, 0L) < CHECK_INTERVAL_MS) {
                return@withContext Result.success(null)
            }
            runCatching {
                val connection = openGet(BuildConfig.APP_UPDATE_MANIFEST_URL)
                val manifest = try {
                    if (connection.responseCode !in 200..299) error("版本检查失败（HTTP ${connection.responseCode}）")
                    JSONObject(connection.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() })
                } finally {
                    connection.disconnect()
                }
                prefs.edit().putLong(CHECKED_AT, now).apply()
                val packageName = manifest.optString("packageName", manifest.optString("package_name")).trim()
                require(packageName.isBlank() || packageName == context.packageName) { "更新清单中的应用包名不匹配" }
                val versionCode = manifest.optInt("versionCode", manifest.optInt("version_code", 0))
                if (versionCode <= BuildConfig.VERSION_CODE) return@runCatching null
                val versionName = manifest.optString("versionName", manifest.optString("version_name")).trim()
                val apkUrl = manifest.optString("apkUrl", manifest.optString("apk_url")).trim()
                val sha256 = manifest.optString("sha256").trim().lowercase(Locale.ROOT)
                val size = manifest.optLong("size", 0L)
                require(versionName.isNotBlank()) { "更新清单缺少版本名称" }
                require(sha256.matches(Regex("[a-f0-9]{64}"))) { "更新清单中的 SHA-256 无效" }
                require(size in 1..MAX_APK_BYTES) { "更新包大小无效" }
                require(isAllowedCdnUrl(apkUrl)) { "更新下载地址不属于配置的 CDN" }
                AppUpdate(versionCode, versionName, apkUrl, sha256, size, manifest.optString("updateLog", manifest.optString("update_log")).trim())
            }
        }

    suspend fun download(context: Context, update: AppUpdate, onProgress: (Int) -> Unit = {}): Result<File> =
        withContext(Dispatchers.IO) {
            runCatching {
                require(isAllowedCdnUrl(update.apkUrl)) { "更新下载地址不属于配置的 CDN" }
                val directory = File(context.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS), "Remote Dev Terminal/updates")
                check(directory.exists() || directory.mkdirs()) { "无法创建更新下载目录" }
                val destination = File(directory, "RemoteDevTerminal-update.apk")
                val partial = File(directory, "RemoteDevTerminal-update.apk.part")
                partial.delete()
                val connection = openGet(update.apkUrl)
                try {
                    if (connection.responseCode !in 200..299) error("下载失败（HTTP ${connection.responseCode}）")
                    val declaredLength = connection.contentLengthLong
                    if (declaredLength > MAX_APK_BYTES || declaredLength > 0 && declaredLength != update.size) {
                        error("更新包大小与版本清单不一致")
                    }
                    val digest = MessageDigest.getInstance("SHA-256")
                    var received = 0L
                    connection.inputStream.use { input ->
                        partial.outputStream().buffered().use { output ->
                            val buffer = ByteArray(BUFFER_SIZE)
                            while (true) {
                                val count = input.read(buffer)
                                if (count < 0) break
                                received += count
                                if (received > MAX_APK_BYTES || received > update.size) error("更新包超过清单声明大小")
                                digest.update(buffer, 0, count)
                                output.write(buffer, 0, count)
                                onProgress(((received * 100L) / update.size).toInt().coerceIn(0, 100))
                            }
                        }
                    }
                    check(received == update.size) { "更新包下载不完整" }
                    val actualHash = digest.digest().joinToString("") { "%02x".format(it) }
                    check(actualHash == update.sha256) { "更新包 SHA-256 校验失败" }
                    check(partial.renameTo(destination)) { "无法保存已校验的更新包" }
                    destination
                } finally {
                    connection.disconnect()
                    if (partial.exists()) partial.delete()
                }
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

    private fun isAllowedCdnUrl(raw: String): Boolean = runCatching {
        val uri = URI(raw)
        uri.scheme.equals("https", ignoreCase = true) &&
            uri.host.equals(BuildConfig.APP_UPDATE_CDN_HOST, ignoreCase = true) &&
            uri.userInfo == null && uri.port in listOf(-1, 443)
    }.getOrDefault(false)

    private fun openGet(rawUrl: String): HttpURLConnection {
        require(isAllowedCdnUrl(rawUrl)) { "仅允许从配置的 HTTPS CDN 获取更新" }
        return (URL(rawUrl).openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            instanceFollowRedirects = false
            connectTimeout = 10_000
            readTimeout = 60_000
            useCaches = false
            setRequestProperty("Accept", "application/json, application/vnd.android.package-archive, */*;q=0.8")
            setRequestProperty("Cache-Control", "no-cache")
        }
    }
}
