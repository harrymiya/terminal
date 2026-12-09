package dev.remote.terminal

import android.content.Context
import android.content.Intent
import android.content.ClipData
import android.content.ClipboardManager
import android.graphics.BitmapFactory
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import org.json.JSONArray
import org.json.JSONObject
import android.text.Editable
import android.text.InputType
import android.text.TextWatcher
import android.view.KeyEvent
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.view.inputmethod.InputConnection
import android.view.inputmethod.InputConnectionWrapper
import android.net.Uri
import android.provider.OpenableColumns
import android.widget.EditText
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.animateColor
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.rememberScrollableState
import androidx.compose.foundation.gestures.scrollable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.animation.expandHorizontally
import androidx.compose.animation.shrinkHorizontally
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.ArrowBack
import androidx.compose.material.icons.filled.ArrowForward
import androidx.compose.material.icons.filled.AttachFile
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.ContentCopy
import androidx.compose.material.icons.filled.DeleteOutline
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.Devices
import androidx.compose.material.icons.filled.FileUpload
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.DragHandle
import androidx.compose.material.icons.filled.Dns
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.FolderOpen
import androidx.compose.material.icons.filled.Fullscreen
import androidx.compose.material.icons.filled.GridView
import androidx.compose.material.icons.filled.History
import androidx.compose.material.icons.filled.Image
import androidx.compose.material.icons.filled.Menu
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.MicOff
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material.icons.filled.MoreHoriz
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Share
import androidx.compose.material.icons.filled.SwapVert
import androidx.compose.material.icons.filled.Terminal
import androidx.compose.material.icons.filled.VerticalAlignTop
import androidx.compose.material.icons.filled.ViewAgenda
import androidx.compose.material.icons.filled.Wifi
import dev.remote.terminal.jarvis.watcher.JarvisWatchOverseer
import dev.remote.terminal.jarvis.watcher.WatchNotifications
import dev.remote.terminal.jarvis.watcher.WorkspaceTaskPhase
import dev.remote.terminal.jarvis.watcher.WorkspaceTaskStatus
import dev.remote.terminal.jarvis.watcher.WorkspaceTaskTracker
import dev.remote.terminal.jarvis.ui.AgentCyberVector
import dev.remote.terminal.jarvis.ui.JarvisQuickToggleButton
import androidx.compose.material3.AlertDialog
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Divider
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.zIndex
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.viewinterop.AndroidView
import dev.remote.terminal.data.AgentPreset
import dev.remote.terminal.data.HostProfile
import dev.remote.terminal.data.hostAgents
import dev.remote.terminal.data.hostSelectedAgent
import dev.remote.terminal.data.hasValidConfiguredPorts
import dev.remote.terminal.data.SessionStore
import dev.remote.terminal.data.SyncClient
import dev.remote.terminal.data.LocalStore
import dev.remote.terminal.data.OperationLogEntry
import dev.remote.terminal.data.ProjectDirectory
import dev.remote.terminal.data.WechatFriendOpenIdMapping
import dev.remote.terminal.data.DownloadedFileRecord
import dev.remote.terminal.data.QuotaWindow
import dev.remote.terminal.data.quotaExecutable
import dev.remote.terminal.data.TerminalTask
import dev.remote.terminal.data.antigravityExecutable
import dev.remote.terminal.data.codexExecutable
import dev.remote.terminal.data.HostRoute
import dev.remote.terminal.data.HostRouteResolver
import dev.remote.terminal.data.HostEndpoint
import dev.remote.terminal.data.endpoints
import dev.remote.terminal.ssh.SshTerminalController
import dev.remote.terminal.ssh.HostKeyApprovalRequiredException
import dev.remote.terminal.ssh.RemoteDirectoryBrowser
import dev.remote.terminal.ssh.RemoteDirectoryEntry
import dev.remote.terminal.ssh.RemoteFileEntry
import dev.remote.terminal.ssh.TerminalCell
import dev.remote.terminal.ssh.TerminalBuffer
import dev.remote.terminal.ssh.TerminalConnectionRegistry
import dev.remote.terminal.ssh.TerminalKeepAliveService
import dev.remote.terminal.ssh.AutoConfirmEngine
import dev.remote.terminal.ssh.AgentQuotaReader
import dev.remote.terminal.ssh.terminalColor
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.withContext
import kotlin.math.roundToInt
import java.util.UUID
import android.graphics.Paint
import android.graphics.Typeface
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsControllerCompat

private var Ink by mutableStateOf(Color(0xFF0A0F15))
private var Panel by mutableStateOf(Color(0xFF121923))
private var PanelRaised by mutableStateOf(Color(0xFF192331))
private var Edge by mutableStateOf(Color(0xFF283646))
private var White by mutableStateOf(Color(0xFFEAF0F6))
private var Muted by mutableStateOf(Color(0xFF91A0B2))
private var Mint by mutableStateOf(Color(0xFF83E2BD))
private var Blue by mutableStateOf(Color(0xFF84B5FF))
private var Coral by mutableStateOf(Color(0xFFFF8278))
private var SelectedSurface by mutableStateOf(Color(0xFF20342F))

private fun applyAndroidTheme(theme: String) {
    if (theme == "fc_red_white") {
        Ink=Color(0xFFF7F4ED); Panel=Color(0xFFFFFDF8); PanelRaised=Color(0xFFF0ECE4)
        Edge=Color(0xFFD4CBC1); White=Color(0xFF242321); Muted=Color(0xFF746E69)
        Mint=Color(0xFFD62828); Blue=Color(0xFF315C9B); Coral=Color(0xFFC51F2B)
        SelectedSurface=Color(0xFFF7D9D5)
    } else if (theme == "football_classic") {
        Ink=Color(0xFF07130D); Panel=Color(0xFF0D1D14); PanelRaised=Color(0xFF14281B)
        Edge=Color(0xFF2D4A32); White=Color(0xFFF1F7EA); Muted=Color(0xFFA0B99D)
        Mint=Color(0xFFA8E63A); Blue=Color(0xFF70C7ED); Coral=Color(0xFFFF725E)
        SelectedSurface=Color(0xFF263F1C)
    } else {
        Ink=Color(0xFF0A0F15); Panel=Color(0xFF121923); PanelRaised=Color(0xFF192331)
        Edge=Color(0xFF283646); White=Color(0xFFEAF0F6); Muted=Color(0xFF91A0B2)
        Mint=Color(0xFF83E2BD); Blue=Color(0xFF84B5FF); Coral=Color(0xFFFF8278)
        SelectedSurface=Color(0xFF20342F)
    }
}
private fun quotaPeriod(minutes: Int): String =
    if (minutes % 60 == 0) "${minutes / 60}小时" else "${minutes}分"

private data class AgentQuotaKey(
    val hostId: String,
    val username: String,
    val endpoints: List<HostEndpoint>,
    val executable: String,
)

private fun quotaKey(host: HostProfile, command: String): AgentQuotaKey? =
    quotaExecutable(command)?.let { AgentQuotaKey(host.id, host.username, host.endpoints(), it) }

private data class AgentQuotaTarget(
    val host: HostProfile,
    val command: String,
    val session: TerminalSessionState? = null,
)

private data class DownloadPreviewFile(
    val file: java.io.File,
    val mimeType: String,
    val displayName: String,
    val shareUri: Uri? = null,
    val localPath: String = file.absolutePath,
)

private data class PhoneDownloadedFile(
    val uri: Uri,
    val absolutePath: String,
    val displayName: String,
    val mimeType: String,
    val sizeBytes: Long,
)

private suspend fun downloadRemoteFileToPhone(
    context: Context,
    host: HostProfile,
    store: LocalStore,
    remoteFile: RemoteFileEntry,
    onProgress: (transferred: Long, total: Long) -> Unit = { _, _ -> },
): PhoneDownloadedFile = withContext(Dispatchers.IO) {
    require(!remoteFile.isDirectory) { "目标路径是目录，请指定一个文件。" }
    val safeName = remoteFile.name.replace(Regex("[\\u0000-\\u001f/\\\\]"), "_").ifBlank { "download" }
    val mimeType = android.webkit.MimeTypeMap.getSingleton()
        .getMimeTypeFromExtension(safeName.substringAfterLast('.', "").lowercase())
        ?: "application/octet-stream"
    val folderName = "Remote Dev Terminal"

    val saved = if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.Q) {
        val relativePath = "${android.os.Environment.DIRECTORY_DOWNLOADS}/$folderName/"
        val collection = android.provider.MediaStore.Downloads.EXTERNAL_CONTENT_URI
        val exists = context.contentResolver.query(
            collection,
            arrayOf(android.provider.MediaStore.MediaColumns._ID),
            "${android.provider.MediaStore.MediaColumns.DISPLAY_NAME}=? AND ${android.provider.MediaStore.MediaColumns.RELATIVE_PATH}=?",
            arrayOf(safeName, relativePath),
            null,
        )?.use { it.moveToFirst() } ?: false
        val displayName = if (exists) {
            val dot = safeName.lastIndexOf('.')
            val stem = if (dot > 0) safeName.substring(0, dot) else safeName
            val extension = if (dot > 0) safeName.substring(dot) else ""
            "$stem-${System.currentTimeMillis()}$extension"
        } else safeName
        val values = android.content.ContentValues().apply {
            put(android.provider.MediaStore.MediaColumns.DISPLAY_NAME, displayName)
            put(android.provider.MediaStore.MediaColumns.MIME_TYPE, mimeType)
            put(android.provider.MediaStore.MediaColumns.RELATIVE_PATH, relativePath)
            put(android.provider.MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val uri = context.contentResolver.insert(collection, values) ?: error("无法在手机 Download 目录创建文件。")
        try {
            val output = context.contentResolver.openOutputStream(uri, "w") ?: error("无法写入手机文件。")
            val downloadedBytes = output.use { RemoteDirectoryBrowser.downloadFile(host, store, remoteFile.path, it, onProgress) }
            check(downloadedBytes == remoteFile.size) {
                "文件传输不完整：远端 ${remoteFile.size} 字节，手机收到 $downloadedBytes 字节。"
            }
            context.contentResolver.update(uri, android.content.ContentValues().apply {
                put(android.provider.MediaStore.MediaColumns.IS_PENDING, 0)
            }, null, null)
            val absolutePath = java.io.File(
                android.os.Environment.getExternalStoragePublicDirectory(android.os.Environment.DIRECTORY_DOWNLOADS),
                "$folderName/$displayName",
            ).absolutePath
            PhoneDownloadedFile(uri, absolutePath, displayName, mimeType, downloadedBytes)
        } catch (error: Exception) {
            runCatching { context.contentResolver.delete(uri, null, null) }
            throw error
        }
    } else {
        val base = context.getExternalFilesDir(android.os.Environment.DIRECTORY_DOWNLOADS) ?: context.filesDir
        val directory = java.io.File(base, folderName).apply { mkdirs() }
        val destination = java.io.File(directory, safeName)
        val uniqueDestination = if (destination.exists()) {
            val dot = safeName.lastIndexOf('.')
            val stem = if (dot > 0) safeName.substring(0, dot) else safeName
            val extension = if (dot > 0) safeName.substring(dot) else ""
            java.io.File(directory, "$stem-${System.currentTimeMillis()}$extension")
        } else destination
        try {
            val downloadedBytes = uniqueDestination.outputStream().use {
                RemoteDirectoryBrowser.downloadFile(host, store, remoteFile.path, it, onProgress)
            }
            check(downloadedBytes == remoteFile.size) {
                "文件传输不完整：远端 ${remoteFile.size} 字节，手机收到 $downloadedBytes 字节。"
            }
            val uri = androidx.core.content.FileProvider.getUriForFile(
                context,
                "${context.packageName}.fileprovider",
                uniqueDestination,
            )
            PhoneDownloadedFile(uri, uniqueDestination.absolutePath, uniqueDestination.name, mimeType, downloadedBytes)
        } catch (error: Exception) {
            uniqueDestination.delete()
            throw error
        }
    }
    store.addDownloadedFileRecord(
        DownloadedFileRecord(
            id = java.util.UUID.randomUUID().toString(),
            hostName = host.name,
            remotePath = remoteFile.path,
            localPath = saved.absolutePath,
            uri = saved.uri.toString(),
            displayName = saved.displayName,
            mimeType = saved.mimeType,
            sizeBytes = saved.sizeBytes,
            downloadedAt = System.currentTimeMillis(),
        ),
    )
    saved
}

private suspend fun cacheDownloadedFileForPreview(context: Context, downloaded: PhoneDownloadedFile): java.io.File = withContext(Dispatchers.IO) {
    val directory = java.io.File(context.cacheDir, "remote-file-previews").apply { mkdirs() }
    val extension = downloaded.displayName.substringAfterLast('.', "").filter { it.isLetterOrDigit() }.take(12)
    val target = java.io.File.createTempFile("jarvis-preview-", if (extension.isBlank()) ".bin" else ".$extension", directory)
    try {
        val input = context.contentResolver.openInputStream(downloaded.uri) ?: error("无法读取刚下载的文件。")
        input.use { source -> target.outputStream().use { source.copyTo(it) } }
        target
    } catch (error: Exception) {
        target.delete()
        throw error
    }
}

private fun openWechatShare(context: Context, text: String? = null, fileUri: Uri? = null, mimeType: String = "text/plain", recipient: String): Boolean {
    require(!text.isNullOrBlank() || fileUri != null) { "没有可分享的内容。" }
    // Use Android's explicit WeChat share handoff. The health app's OpenSDK AppID,
    // signing identity, and WXEntryActivity belong to a different Android package;
    // this handoff must be reported as pending user confirmation, never as sent.
    val share = android.content.Intent(android.content.Intent.ACTION_SEND).apply {
        setPackage("com.tencent.mm")
        type = mimeType
        if (!text.isNullOrBlank()) putExtra(android.content.Intent.EXTRA_TEXT, text)
        if (fileUri != null) {
            putExtra(android.content.Intent.EXTRA_STREAM, fileUri)
            clipData = ClipData.newUri(context.contentResolver, "Jarvis 文件", fileUri)
            addFlags(android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
    }
    val chooser = android.content.Intent.createChooser(share, "在微信中选择：$recipient").addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
    context.startActivity(chooser)
    return true
}

private fun List<QuotaWindow>?.hourlyQuota(): QuotaWindow? =
    this?.filter { it.minutes < 1440 }?.minByOrNull { it.minutes }

private fun alertConfirmation(context: Context) {
    val audio = context.getSystemService(Context.AUDIO_SERVICE) as android.media.AudioManager
    if (audio.ringerMode != android.media.AudioManager.RINGER_MODE_SILENT) {
        val vibrator = if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.S) {
            context.getSystemService(android.os.VibratorManager::class.java).defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            context.getSystemService(Context.VIBRATOR_SERVICE) as android.os.Vibrator
        }
        vibrator.vibrate(android.os.VibrationEffect.createOneShot(350, android.os.VibrationEffect.DEFAULT_AMPLITUDE))
    }
    if (audio.ringerMode == android.media.AudioManager.RINGER_MODE_NORMAL) {
        runCatching {
            val tone = android.media.ToneGenerator(android.media.AudioManager.STREAM_NOTIFICATION, 80)
            tone.startTone(android.media.ToneGenerator.TONE_PROP_BEEP, 120)
            Handler(Looper.getMainLooper()).postDelayed({ tone.release() }, 300)
        }
    }
}

class MainActivity : ComponentActivity() {
    private val requestedWatchSession = kotlinx.coroutines.flow.MutableStateFlow<String?>(null)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        window.statusBarColor = android.graphics.Color.TRANSPARENT
        window.navigationBarColor = android.graphics.Color.TRANSPARENT
        WindowInsetsControllerCompat(window, window.decorView).apply {
            isAppearanceLightStatusBars = false
            isAppearanceLightNavigationBars = false
        }
        requestedWatchSession.value = intent.getStringExtra(WatchNotifications.SESSION_EXTRA)
        setContent { RemoteTerminalApp(LocalStore(applicationContext), requestedWatchSession) }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        requestedWatchSession.value = intent.getStringExtra(WatchNotifications.SESSION_EXTRA)
    }

    override fun onDestroy() {
        if (isFinishing) {
            JarvisWatchOverseer.stopWatching()
            dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.stop()
            if (!TerminalConnectionRegistry.hasActiveConnections()) {
                TerminalKeepAliveService.stop(applicationContext)
            }
        }
        super.onDestroy()
    }
}

private class TerminalSessionState(
    task: TerminalTask,
    private val mainHandler: Handler,
    private val appContext: Context,
    private val quotaFor: (TerminalTask) -> List<QuotaWindow>?,
) : AutoConfirmEngine.SessionCallback {
    var task by mutableStateOf(task)
    var isMinimized by mutableStateOf(false)
    val buffer = TerminalBuffer()
    var status by mutableStateOf("等待连接")
    var unread by mutableStateOf(false)
    var needsAction by mutableStateOf(false)
    var autoEnterEligible by mutableStateOf(false)
    var autoEnterPromptSignature by mutableStateOf<String?>(null)
    var handledPromptSignature by mutableStateOf<String?>(null)
    val startedAt = android.os.SystemClock.elapsedRealtime()
    var isStreaming by mutableStateOf(false)
    val quota get() = quotaFor(task)
    var hostFingerprint by mutableStateOf<String?>(null)
    var hostKeyAddress by mutableStateOf("")
    var hostKeyPort by mutableStateOf(0)
    var resolveHostKey: ((Boolean) -> Unit)? = null
    var autoEnterDeadline by mutableStateOf<Long?>(null)
        private set
    @Volatile var isSessionConnected = false
    private val workspaceTask = WorkspaceTaskTracker()
    private val settleOutput = Runnable {
        isStreaming = false
        sampleWorkspaceTask(notifyCompletion = true)
    }
    lateinit var controller: SshTerminalController

    override fun isConnected(): Boolean = isSessionConnected && controller.isConnected()
    override fun isClosed(): Boolean = controller.isClosed()
    override fun getVisibleTail(): String = buffer.visibleTextTail(100)
    override fun sendInput(text: String): Boolean = controller.sendIfConnected(text)

    override fun onAutoEnterScheduled(deadlineUptimeMillis: Long, promptSignature: String) {
        autoEnterDeadline = deadlineUptimeMillis
        autoEnterPromptSignature = promptSignature
        autoEnterEligible = true
        JarvisWatchOverseer.onSessionChanged(task.id)
    }

    override fun onAutoEnterCancelled() {
        autoEnterDeadline = null
        autoEnterEligible = false
    }

    override fun onAutoEnterTriggered(promptSignature: String) {
        autoEnterDeadline = null
        handledPromptSignature = promptSignature
    }

    override fun onNeedsActionChanged(needsAction: Boolean) {
        this.needsAction = needsAction
    }

    override fun getTaskName(): String = task.displayName.ifBlank { task.directory.name }

    fun cancelAutoEnter() {
        AutoConfirmEngine.cancel(task.id)
        autoEnterDeadline = null
        autoEnterEligible = false
    }

    fun pauseAutoEnter() {
        AutoConfirmEngine.pause(task.id)
        autoEnterDeadline = null
        autoEnterEligible = false
        autoEnterPromptSignature = null
    }

    fun onConnectionUnavailable() {
        mainHandler.removeCallbacks(settleOutput)
        isStreaming = false
        pauseAutoEnter()
        handledPromptSignature = null
    }

    fun noteOutputChunk() {
        isStreaming = true
        mainHandler.removeCallbacks(settleOutput)
        mainHandler.postDelayed(settleOutput, 1_150L)
    }

    fun beginWorkspaceTask(): Long {
        workspaceTask.beginTask(buffer.visibleTextTail(60))
        JarvisWatchOverseer.onSessionChanged(task.id)
        return workspaceTask.status.revision
    }

    fun sampleWorkspaceTask(notifyCompletion: Boolean = false): WorkspaceTaskStatus {
        val previous = workspaceTask.status
        val current = workspaceTask.observe(
            screen = buffer.visibleTextTail(60),
            connected = isSessionConnected,
            shellSession = controller.isShellSession(),
            connectionStatus = status,
            pendingHostKey = hostFingerprint != null,
            autoEnterPending = autoEnterDeadline?.let { it >= android.os.SystemClock.elapsedRealtime() } == true
        )
        if (previous != current) {
            JarvisWatchOverseer.onSessionChanged(task.id)
            if (notifyCompletion && current.phase == WorkspaceTaskPhase.COMPLETED && !JarvisWatchOverseer.isWatching(task.id)) {
                dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.onTaskCompleted(
                    workspace = task.directory.name
                )
            }
        }
        return current
    }

    fun hasPendingConfirmation(): Boolean = needsAction || autoEnterDeadline != null ||
        sampleWorkspaceTask().phase == WorkspaceTaskPhase.CONFIRMATION

    fun clearAttention() {
        AutoConfirmEngine.markHandled(task.id, autoEnterPromptSignature)
        autoEnterDeadline = null
        needsAction = false
        autoEnterEligible = false
        autoEnterPromptSignature = null
        unread = false
    }

    fun hasScheduledAutoEnter(): Boolean = autoEnterDeadline != null

    fun resumeAutoEnter(delaySeconds: Int, enabled: Boolean) {
        AutoConfirmEngine.globalEnabled = enabled
        AutoConfirmEngine.globalDelaySeconds = delaySeconds
        if (enabled && isConnected()) {
            AutoConfirmEngine.onOutputReceived(task.id)
        }
    }
}

private enum class AppRoute { HOME, MANAGE, TERMINAL, AGENTS, LOGS, SETTINGS, LOGIN }

@Composable
private fun RemoteTerminalApp(
    store: LocalStore,
    requestedWatchSession: kotlinx.coroutines.flow.MutableStateFlow<String?>
) {
    val keyboard = androidx.compose.ui.platform.LocalSoftwareKeyboardController.current
    val focusManager = androidx.compose.ui.platform.LocalFocusManager.current
    val uiContext = LocalContext.current
    val appContext = uiContext.applicationContext
    val updateState by dev.remote.terminal.update.AppUpdateController.state.collectAsState()
    var appTheme by rememberSaveable { mutableStateOf(store.loadTheme()) }
    SideEffect { applyAndroidTheme(appTheme) }
    androidx.compose.runtime.SideEffect {
        dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.appUpdateHandler = { action ->
            val current = dev.remote.terminal.update.AppUpdateController.state.value
            when (action) {
                "check" -> dev.remote.terminal.update.AppUpdateController.check(appContext)
                "download" -> dev.remote.terminal.update.AppUpdateController.download(appContext)
                "stop" -> dev.remote.terminal.update.AppUpdateController.cancelDownload()
            }
            val snapshot = dev.remote.terminal.update.AppUpdateController.state.value
            org.json.JSONObject().apply {
                put("ok", when (action) {
                    "download" -> current.offer != null || snapshot.offer != null
                    "stop" -> current.downloading
                    else -> true
                })
                put("action", action)
                put("checking", snapshot.checking)
                put("downloading", snapshot.downloading)
                put("progress_percent", snapshot.progress)
                put("available_version", snapshot.offer?.versionName)
                put("message", snapshot.message)
                put("error", snapshot.error)
                put("summary", when {
                    snapshot.downloading -> "更新包已下载 ${snapshot.progress}%。"
                    snapshot.downloadedFile != null -> "更新包已下载并校验完成，可在设置页安装。"
                    snapshot.offer != null -> "发现新版本 ${snapshot.offer.versionName}，可以开始下载。"
                    else -> snapshot.message
                })
            }
        }
    }
    val unknownSourcesLauncher = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) {
        val downloaded = updateState.downloadedFile
        if (downloaded != null && dev.remote.terminal.update.AppUpdateClient.canInstallPackages(uiContext)) {
            runCatching {
                uiContext.startActivity(dev.remote.terminal.update.AppUpdateClient.installerIntent(uiContext, downloaded))
            }
        }
    }
    val appColorScheme = if (appTheme == "fc_red_white") lightColorScheme(
        primary = Mint, onPrimary = Color.White, secondary = Blue, background = Ink, surface = Panel,
        onBackground = White, onSurface = White, error = Coral, surfaceVariant = PanelRaised,
        outline = Edge, inverseSurface = PanelRaised, inverseOnSurface = White, inversePrimary = Mint,
    ) else darkColorScheme(
        primary = Mint, onPrimary = Ink, secondary = Blue, background = Ink, surface = Panel,
        onBackground = White, onSurface = White, error = Coral,
        inverseSurface = PanelRaised, inverseOnSurface = White, inversePrimary = Mint,
    )
    MaterialTheme(colorScheme = appColorScheme) {
        LaunchedEffect(Unit) {
            dev.remote.terminal.update.AppUpdateController.check(appContext)
        }
        val hosts = remember { mutableStateListOf<HostProfile>().apply { addAll(store.loadHosts()) } }
        val agents = remember { mutableStateListOf<AgentPreset>().apply { addAll(store.loadAgents()) } }
        val sessions = remember { mutableStateListOf<TerminalSessionState>() }
        val operationLogs = remember { mutableStateListOf<OperationLogEntry>().apply { addAll(store.loadOperationLogs()) } }
        var selectedHostId by rememberSaveable { mutableStateOf(hosts.firstOrNull()?.id.orEmpty()) }
        var selectedAgentId by rememberSaveable { mutableStateOf(agents.firstOrNull()?.id.orEmpty()) }
        var route by rememberSaveable { mutableStateOf(if (!store.loadOfflineMode() && store.loadSyncUrl().isNotBlank() && store.loadSyncToken().isBlank()) AppRoute.LOGIN else AppRoute.HOME) }
        var activePage by rememberSaveable { mutableIntStateOf(0) }
        val sessionStore = remember { SessionStore(appContext) }
        SideEffect { sessionStore.switchAccount(store.loadSyncUsername()) }
        var sessionsRestored by remember { mutableStateOf(false) }
        // Sessions live in memory and cannot be restored from saved instance state.
        // A restored terminal route without a session would otherwise render a blank screen.
        LaunchedEffect(route, sessions.size, sessionsRestored) {
            if (sessionsRestored && route == AppRoute.TERMINAL && sessions.isEmpty()) {
                activePage = 0
                route = AppRoute.HOME
            }
        }
        var autoEnterEnabled by remember { mutableStateOf(store.loadAutoEnterEnabled()) }
        var autoEnterDelaySeconds by remember { mutableIntStateOf(store.loadAutoEnterDelaySeconds()) }
        var quotaIntervalSeconds by remember { mutableIntStateOf(store.loadQuotaIntervalSeconds()) }
        var deviceLayoutMode by remember { mutableStateOf(store.loadDeviceLayoutMode()) }
        var tiledMode by remember { mutableStateOf(store.loadTiledMode()) }
        val configuration = LocalConfiguration.current
        val isTablet = configuration.smallestScreenWidthDp >= 600 || configuration.screenWidthDp >= 840
        val isPad = when (deviceLayoutMode) {
            "pad" -> true
            "phone" -> false
            else -> isTablet
        }
        AutoConfirmEngine.init(appContext)
        WatchNotifications.init(appContext)
        AutoConfirmEngine.globalEnabled = autoEnterEnabled
        AutoConfirmEngine.globalDelaySeconds = autoEnterDelaySeconds

        val scope = rememberCoroutineScope()

        fun showWatchedSession(id: String): Boolean {
            val index = sessions.indexOfFirst { it.task.id.replace("-", "").equals(id, true) }
            if (index < 0) return false
            activePage = index
            route = AppRoute.TERMINAL
            return true
        }

        LaunchedEffect(Unit) {
            requestedWatchSession.collectLatest { id ->
                if (id != null) {
                    kotlinx.coroutines.withTimeoutOrNull(5_000L) {
                        androidx.compose.runtime.snapshotFlow { sessions.map { it.task.id } }.first { ids ->
                            ids.any { it.replace("-", "").equals(id, true) }
                        }
                    }
                    requestedWatchSession.compareAndSet(id, null)
                    if (!showWatchedSession(id)) {
                        Toast.makeText(appContext, "这条提醒对应的终端已关闭。", Toast.LENGTH_SHORT).show()
                    }
                }
            }
        }

        var jarvisEnabled by remember { mutableStateOf(store.loadJarvisEnabled()) }
        val jarvisState by dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.state.collectAsState()
        var pendingContactCallName by remember { mutableStateOf("") }
        var pendingDirectCallNumber by remember { mutableStateOf("") }
        var contactToConfirm by remember { mutableStateOf<dev.remote.terminal.jarvis.call.ContactPhone?>(null) }
        val contactCallPermissionLauncher = androidx.activity.compose.rememberLauncherForActivityResult(
            androidx.activity.result.contract.ActivityResultContracts.RequestMultiplePermissions(),
        ) { _ ->
            val name = pendingContactCallName
            val number = pendingDirectCallNumber
            pendingContactCallName = ""
            pendingDirectCallNumber = ""
            val contactsGranted = androidx.core.content.ContextCompat.checkSelfPermission(
                appContext, android.Manifest.permission.READ_CONTACTS,
            ) == android.content.pm.PackageManager.PERMISSION_GRANTED
            val callGranted = androidx.core.content.ContextCompat.checkSelfPermission(
                appContext, android.Manifest.permission.CALL_PHONE,
            ) == android.content.pm.PackageManager.PERMISSION_GRANTED
            if (name.isNotBlank()) {
                if (contactsGranted && callGranted) {
                    dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.callContactFromVoice(name)
                } else {
                    dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.speakWithState("要直接呼叫联系人，需要允许读取通讯录和拨打电话权限。")
                }
            } else if (number.isNotBlank()) {
                if (callGranted) {
                    dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.callPhoneNumberFromVoice(number)
                } else {
                    dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.speakWithState("要拨打这个号码，需要允许拨打电话权限。")
                }
            }
        }
        val requestContactCall = androidx.compose.runtime.rememberUpdatedState<(String) -> Unit> { name ->
            val required = listOf(android.Manifest.permission.READ_CONTACTS, android.Manifest.permission.CALL_PHONE)
            val missing = required.filter { permission ->
                androidx.core.content.ContextCompat.checkSelfPermission(appContext, permission) != android.content.pm.PackageManager.PERMISSION_GRANTED
            }
            if (missing.isEmpty()) {
                dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.callContactFromVoice(name)
            } else {
                pendingContactCallName = name
                pendingDirectCallNumber = ""
                runCatching { contactCallPermissionLauncher.launch(missing.toTypedArray()) }
                    .onFailure {
                        pendingContactCallName = ""
                        dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.speakWithState("请打开应用后，再允许通讯录和电话权限。")
                    }
            }
        }
        val requestDirectCall = androidx.compose.runtime.rememberUpdatedState<(String) -> Unit> { number ->
            val callPermission = android.Manifest.permission.CALL_PHONE
            if (androidx.core.content.ContextCompat.checkSelfPermission(appContext, callPermission) == android.content.pm.PackageManager.PERMISSION_GRANTED) {
                dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.callPhoneNumberFromVoice(number)
            } else {
                pendingContactCallName = ""
                pendingDirectCallNumber = number
                runCatching { contactCallPermissionLauncher.launch(arrayOf(callPermission)) }
                    .onFailure {
                        pendingDirectCallNumber = ""
                        dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.speakWithState("请允许拨打电话权限后再试。")
                    }
            }
        }
        androidx.compose.runtime.DisposableEffect(Unit) {
            dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.contactCallPermissionRequester = { name ->
                requestContactCall.value(name)
            }
            dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.phoneNumberCallPermissionRequester = { number ->
                requestDirectCall.value(number)
            }
            dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.contactCallConfirmationHandler = { contact ->
                contactToConfirm = contact
            }
            onDispose {
                dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.contactCallPermissionRequester = null
                dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.phoneNumberCallPermissionRequester = null
                dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.contactCallConfirmationHandler = null
            }
        }

        val permissionLauncher = androidx.activity.compose.rememberLauncherForActivityResult(
            androidx.activity.result.contract.ActivityResultContracts.RequestMultiplePermissions()
        ) { permissions ->
            val audioGranted = permissions[android.Manifest.permission.RECORD_AUDIO] == true ||
                androidx.core.content.ContextCompat.checkSelfPermission(
                    appContext, android.Manifest.permission.RECORD_AUDIO
                ) == android.content.pm.PackageManager.PERMISSION_GRANTED
            if (audioGranted) {
                if (store.loadJarvisEnabled()) {
                    jarvisEnabled = true
                    dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.toggleEnabled(true)
                }
            } else {
                jarvisEnabled = false
                store.saveJarvisEnabled(false)
                dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.toggleEnabled(false)
                scope.launch {
                    Toast.makeText(appContext, "需要麦克风权限才能开启 Jarvis 语音助手", Toast.LENGTH_SHORT).show()
                }
            }
        }

        fun toggleJarvisFromUi(wantEnable: Boolean) {
            if (!wantEnable) {
                jarvisEnabled = false
                store.saveJarvisEnabled(false)
                dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.toggleEnabled(false)
            } else {
                val audioOk = androidx.core.content.ContextCompat.checkSelfPermission(
                    appContext, android.Manifest.permission.RECORD_AUDIO
                ) == android.content.pm.PackageManager.PERMISSION_GRANTED
                val btOk = android.os.Build.VERSION.SDK_INT < android.os.Build.VERSION_CODES.S ||
                    androidx.core.content.ContextCompat.checkSelfPermission(
                        appContext, android.Manifest.permission.BLUETOOTH_CONNECT
                    ) == android.content.pm.PackageManager.PERMISSION_GRANTED
                if (audioOk && btOk) {
                    jarvisEnabled = true
                    store.saveJarvisEnabled(true)
                    dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.toggleEnabled(true)
                } else {
                    val reqs = mutableListOf(android.Manifest.permission.RECORD_AUDIO)
                    if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.S) {
                        reqs.add(android.Manifest.permission.BLUETOOTH_CONNECT)
                    }
                    store.saveJarvisEnabled(true)
                    jarvisEnabled = true
                    permissionLauncher.launch(reqs.toTypedArray())
                }
            }
        }

        LaunchedEffect(Unit) {
            dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.storeProvider = { store }
            dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.hostsProvider = { hosts.toList() }
            dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.agentsProvider = { agents.toList() }
            dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.selectedHostIdProvider = { selectedHostId }
            dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.workspaceListProvider = {
                val primary = hosts.firstOrNull { it.id == selectedHostId }?.directories?.map { it.name }.orEmpty()
                val others = hosts.filterNot { it.id == selectedHostId }.flatMap { it.directories.map { d -> d.name } }
                (primary + others).distinct()
            }
            dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.init(appContext)
            dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.config.enabled = store.loadJarvisEnabled()
            dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.config.wakeWord = store.loadJarvisWakeWord()
            dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.config.autoWhisperConfirm = store.loadJarvisAutoConfirm()
            dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.config.notifyOnTaskFinished = store.loadJarvisNotifyFinished()
            dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.config.bluetoothScoEnabled = store.loadJarvisBluetoothSco()
            dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.config.asrEngineMode = store.loadJarvisAsrMode()
            dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.config.targetHostId = store.loadJarvisTargetHostId()
            dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.config.targetAgentCommand = store.loadJarvisTargetAgentCommand()
            dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.config.targetModel = store.loadJarvisModel()
            dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.config.targetEffort = store.loadJarvisEffort()
            dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.hapticFeedbackProvider = {
                val vibrator = if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.S) {
                    appContext.getSystemService(android.os.VibratorManager::class.java)?.defaultVibrator
                } else {
                    @Suppress("DEPRECATION")
                    appContext.getSystemService(Context.VIBRATOR_SERVICE) as? android.os.Vibrator
                }
                vibrator?.vibrate(android.os.VibrationEffect.createOneShot(80, android.os.VibrationEffect.DEFAULT_AMPLITUDE))
            }
            if (store.loadJarvisEnabled()) {
                val audioOk = androidx.core.content.ContextCompat.checkSelfPermission(
                    appContext, android.Manifest.permission.RECORD_AUDIO
                ) == android.content.pm.PackageManager.PERMISSION_GRANTED
                if (audioOk) {
                    dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.start()
                }
                val btOk = android.os.Build.VERSION.SDK_INT < android.os.Build.VERSION_CODES.S ||
                    androidx.core.content.ContextCompat.checkSelfPermission(
                        appContext, android.Manifest.permission.BLUETOOTH_CONNECT
                    ) == android.content.pm.PackageManager.PERMISSION_GRANTED
                if (!audioOk || !btOk) {
                    val reqs = mutableListOf(android.Manifest.permission.RECORD_AUDIO)
                    if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.S) {
                        reqs.add(android.Manifest.permission.BLUETOOTH_CONNECT)
                    }
                    permissionLauncher.launch(reqs.toTypedArray())
                }
            }
        }

        val lifecycleOwner = androidx.lifecycle.compose.LocalLifecycleOwner.current
        androidx.compose.runtime.DisposableEffect(lifecycleOwner) {
            val observer = androidx.lifecycle.LifecycleEventObserver { _, event ->
                if (event == androidx.lifecycle.Lifecycle.Event.ON_RESUME) {
                    dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.resumeAfterPhoneCall()
                    if (sessions.isNotEmpty()) runCatching { TerminalKeepAliveService.start(appContext) }
                }
            }
            lifecycleOwner.lifecycle.addObserver(observer)
            onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
        }
        var syncUrl by remember { mutableStateOf(store.loadSyncUrl()) }
        var syncToken by remember { mutableStateOf(store.loadSyncToken()) }
        var offlineMode by remember { mutableStateOf(store.loadOfflineMode()) }
        var autoSyncEnabled by remember { mutableStateOf(store.loadAutoSyncEnabled()) }
        var syncIntervalSeconds by remember { mutableIntStateOf(store.loadSyncIntervalSeconds()) }
        var editingHost by remember { mutableStateOf<HostProfile?>(null) }
        var downloadingHost by remember { mutableStateOf<HostProfile?>(null) }
        var previewingFile by remember { mutableStateOf<DownloadPreviewFile?>(null) }
        var addingHost by remember { mutableStateOf(false) }
        var editingDirectory by remember { mutableStateOf<Pair<String, ProjectDirectory?>?>(null) }
        var editingAgent by remember { mutableStateOf<AgentPreset?>(null) }
        var addingAgent by remember { mutableStateOf(false) }
        var deletingHost by remember { mutableStateOf<HostProfile?>(null) }
        var deletingDirectory by remember { mutableStateOf<Pair<String, ProjectDirectory>?>(null) }
        var deletingAgent by remember { mutableStateOf<AgentPreset?>(null) }
        var closingSession by remember { mutableStateOf<TerminalSessionState?>(null) }
        var renamingSession by remember { mutableStateOf<TerminalSessionState?>(null) }
        var renamingName by remember { mutableStateOf("") }
        var sharedSessions by remember { mutableStateOf<List<org.json.JSONObject>?>(null) }
        var sharedHost by remember { mutableStateOf<HostProfile?>(null) }
        var startupShared by remember { mutableStateOf<List<Pair<HostProfile, org.json.JSONObject>>>(emptyList()) }
        var syncLoading by remember { mutableStateOf(false) }
        val sessionSyncErrors = remember { androidx.compose.runtime.mutableStateMapOf<String, String>() }
        val dirtyWorkspaces = remember { store.loadDirtyWorkspaces().toMutableSet() }
        val dirtyWorkspaceOrders = remember { store.loadDirtyWorkspaceOrders().toMutableSet() }
        val dirtyHostProfiles = remember { store.loadDirtyHostProfiles().toMutableSet() }
        val workspaceVersions = remember { mutableMapOf<String, Int>() }
        val workspaceSyncInFlight = remember { mutableSetOf<String>() }
        var isDraggingDirectories by remember { mutableStateOf(false) }
        val agentVersions = remember { mutableMapOf<String, Int>() }
        val agentSaves = remember { mutableSetOf<String>() }
        val mainHandler = remember { Handler(Looper.getMainLooper()) }
        val selectedHost = hosts.firstOrNull { it.id == selectedHostId } ?: hosts.firstOrNull()
        val currentAgents = remember(selectedHost?.id, selectedHost?.agents, agents.toList()) {
            hostAgents(selectedHost, agents)
        }
        val selectedAgent = remember(selectedHost?.id, selectedAgentId, currentAgents) {
            currentAgents.firstOrNull { it.id == selectedAgentId } ?: hostSelectedAgent(selectedHost, currentAgents, store) ?: currentAgents.firstOrNull()
        }
        val quotas = remember { androidx.compose.runtime.mutableStateMapOf<AgentQuotaKey, List<QuotaWindow>>() }
        val quotaAttempts = remember { mutableMapOf<AgentQuotaKey, Long>() }
        val quotaSuccesses = remember { mutableMapOf<AgentQuotaKey, Long>() }
        val quotaJobs = remember { mutableSetOf<AgentQuotaKey>() }
        val quotaTargets by rememberUpdatedState(buildMap {
            for (session in sessions) {
                val task = session.task
                if (session.status.startsWith("已连接")) {
                    quotaKey(task.host, task.agent.command)?.let { key ->
                        if (key !in this) put(key, AgentQuotaTarget(task.host, task.agent.command, session))
                    }
                }
            }
            if (route == AppRoute.HOME && selectedHost != null) {
                val developers = listOfNotNull(selectedAgent) + currentAgents.filter { it.id != selectedAgent?.id }
                for (agent in developers) {
                    quotaKey(selectedHost, agent.command)?.let { key ->
                        if (key !in this) put(key, AgentQuotaTarget(selectedHost, agent.command))
                    }
                }
            }
        })
        LaunchedEffect(Unit) {
            while (true) {
                val now = android.os.SystemClock.elapsedRealtime()
                val interval = quotaIntervalSeconds * 1_000L
                val cacheLifetime = maxOf(300_000L, interval * 2)
                quotaSuccesses.entries.removeAll { (key, lastSuccess) ->
                    (now - lastSuccess >= cacheLifetime).also { expired -> if (expired) quotas.remove(key) }
                }
                val dueOrder = quotaTargets.entries.sortedBy { quotaAttempts[it.key] ?: Long.MIN_VALUE }
                for ((key, target) in dueOrder) {
                    if (quotaJobs.size >= 4) break
                    val lastAttempt = quotaAttempts[key]
                    if ((lastAttempt != null && now - lastAttempt < interval) || !quotaJobs.add(key)) continue
                    quotaAttempts[key] = now
                    launch {
                        try {
                            val result = withContext(Dispatchers.IO) {
                                runCatching {
                                    val session = target.session
                                    if (session != null) session.controller.readQuota(target.command, session.task.directory.path)
                                    else RemoteDirectoryBrowser.withSshSession(target.host, store) {
                                        AgentQuotaReader.read(it, target.command, null)
                                    }
                                }.getOrNull()
                            }
                            if (!result.isNullOrEmpty()) {
                                quotas[key] = result
                                quotaSuccesses[key] = android.os.SystemClock.elapsedRealtime()
                            }
                        } finally {
                            quotaJobs.remove(key)
                        }
                    }
                }
                quotaAttempts.entries.removeAll { (key, lastAttempt) ->
                    key !in quotaJobs && now - lastAttempt >= cacheLifetime
                }
                kotlinx.coroutines.delay(1_000L)
            }
        }
        SideEffect { SyncClient.configure(syncUrl, syncToken) }
        LaunchedEffect(syncUrl, syncToken) {
            if (syncToken.isNotBlank()) {
                val syncedTheme = withContext(Dispatchers.IO) { runCatching { SyncClient.getThemePreference() }.getOrNull() }
                if (syncedTheme != null) {
                    val androidTheme = syncedTheme.takeIf { it in setOf("football_classic", "fc_red_white") }.orEmpty()
                    appTheme = androidTheme
                    store.saveTheme(androidTheme)
                }
            }
        }

        fun selectHost(host: HostProfile) {
            selectedHostId = host.id
            val hostPresetList = hostAgents(host, agents)
            val agent = hostSelectedAgent(host, hostPresetList, store)
            if (agent != null) {
                selectedAgentId = agent.id
                store.saveHostSelectedAgent(host.id, agent.id)
            }
        }

        fun selectAgent(agent: AgentPreset) {
            selectedAgentId = agent.id
            selectedHost?.let { host ->
                store.saveHostSelectedAgent(host.id, agent.id)
                val updatedHost = host.copy(selectedAgent = agent.id, selectedAgentCommand = agent.command)
                val idx = hosts.indexOfFirst { it.id == host.id }
                if (idx >= 0) {
                    hosts[idx] = updatedHost
                    store.saveHosts(hosts.toList())
                }
                dirtyHostProfiles.add(host.id)
                store.saveDirtyHostProfiles(dirtyHostProfiles)
                if (!offlineMode && autoSyncEnabled && syncUrl.isNotBlank() && syncToken.isNotBlank()) {
                    scope.launch {
                        val localHost = updatedHost
                        runCatching { withContext(SyncClient.dispatcher) { SyncClient.updateCurrentAgent(localHost, agent.command) } }
                    }
                }
            }
        }

        LaunchedEffect(selectedHostId) {
            val currentHost = hosts.firstOrNull { it.id == selectedHostId }
            val hostPresetList = hostAgents(currentHost, agents)
            val agent = hostSelectedAgent(currentHost, hostPresetList, store)
            if (agent != null) {
                selectedAgentId = agent.id
            }
        }

        fun saveHosts(updated: List<HostProfile>) {
            val previous = hosts.toList()
            val next = updated.toList()
            val updatedIds = next.mapTo(mutableSetOf()) { it.id }
            previous.filterNot { it.id in updatedIds }.forEach { HostRouteResolver.invalidate(it.id) }
            next.forEach { host ->
                val oldHost = previous.firstOrNull { it.id == host.id }
                if (oldHost == null || oldHost.endpoints() != host.endpoints()) {
                    HostRouteResolver.invalidate(host.id)
                    scope.launch(Dispatchers.IO) { HostRouteResolver.resolveHostRoute(host, force = true) }
                }
            }
            if (hosts.toList() != next) {
                for (i in next.indices) {
                    if (i < hosts.size) {
                        if (hosts[i] != next[i]) hosts[i] = next[i]
                    } else {
                        hosts.add(next[i])
                    }
                }
                while (hosts.size > next.size) {
                    hosts.removeAt(hosts.lastIndex)
                }
            }
            store.saveHosts(next)
            if (selectedHostId !in next.map { it.id }) selectedHostId = next.firstOrNull()?.id.orEmpty()
        }

        fun syncHostProfile(host: HostProfile) {
            if (offlineMode) return
            dirtyHostProfiles.add(host.id)
            store.saveDirtyHostProfiles(dirtyHostProfiles)
            if (syncUrl.isBlank() || syncToken.isBlank()) return
            val agentCommand = agents.firstOrNull { it.id == selectedAgentId }?.command
                ?: agents.firstOrNull()?.command.orEmpty()
            scope.launch {
                runCatching {
                    withContext(SyncClient.dispatcher) {
                        val response = SyncClient.saveHostProfile(host, agentCommand)
                        val canonicalId = response.optJSONObject("host")?.optString("id", host.id) ?: host.id
                        val canonicalHost = if (canonicalId == host.id) host else host.copy(id = canonicalId)
                        SyncClient.updateHostProfile(canonicalHost, agentCommand)
                        canonicalHost
                    }
                }.onSuccess { canonicalHost ->
                    dirtyHostProfiles.remove(host.id)
                    store.saveDirtyHostProfiles(dirtyHostProfiles)
                    if (canonicalHost.id != host.id) {
                        saveHosts(hosts.map { if (it.id == host.id) canonicalHost else it })
                        sessions.filter { it.task.host.id == host.id }.forEach { session ->
                            session.task = session.task.copy(host = canonicalHost)
                            sessionStore.save(session.task)
                        }
                    }
                }.onFailure { error ->
                    android.util.Log.w("SyncHosts", "主机配置同步失败：${error.message}")
                }
            }
        }

        fun syncWorkspaceList(host: HostProfile, directories: List<ProjectDirectory>, orderChanged: Boolean = false) {
            if (offlineMode || syncUrl.isBlank()) return
            val version = (workspaceVersions[host.id] ?: 0) + 1
            workspaceVersions[host.id] = version
            dirtyWorkspaces.add(host.id)
            if (orderChanged) dirtyWorkspaceOrders.add(host.id)
            store.saveDirtyWorkspaces(dirtyWorkspaces)
            store.saveDirtyWorkspaceOrders(dirtyWorkspaceOrders)
            val orderChangedForRequest = host.id in dirtyWorkspaceOrders
            if (!workspaceSyncInFlight.add(host.id)) return
            val identity = "${store.loadSyncUsername().lowercase()}:${SyncClient.hostIdentity(host)}"
            scope.launch {
                runCatching {
                    withContext(SyncClient.dispatcher) {
                        val storedRevision = store.loadWorkspaceRevision(identity)
                        val baseRevision = if (storedRevision > 0) {
                            storedRevision
                        } else {
                            val remote = runCatching { SyncClient.getWorkspacesSnapshot(host) }.getOrNull()
                            if (remote != null && remote.optBoolean("configured", false)) {
                                remote.optInt("revision", 0)
                            } else {
                                0
                            }
                        }
                        val response = SyncClient.saveWorkspaces(host, directories, baseRevision, orderChangedForRequest)
                        response to baseRevision
                    }
                }
                    .onSuccess { (response, baseRevision) ->
                        workspaceSyncInFlight.remove(host.id)
                        store.saveWorkspaceRevision(identity, response.optInt("revision", baseRevision))
                        val latestHost = hosts.firstOrNull { it.id == host.id }
                        if (workspaceVersions[host.id] != version) {
                            if (latestHost != null) syncWorkspaceList(latestHost, latestHost.directories)
                        } else {
                            dirtyWorkspaces.remove(host.id)
                            dirtyWorkspaceOrders.remove(host.id)
                            store.saveDirtyWorkspaces(dirtyWorkspaces)
                            store.saveDirtyWorkspaceOrders(dirtyWorkspaceOrders)
                            val array = response.optJSONArray("workspaces") ?: JSONArray()
                            val merged = (0 until array.length()).map { index ->
                                array.getJSONObject(index).let { ProjectDirectory(it.getString("id"), it.getString("name"), it.getString("path"), it.optString("icon", "📁")) }
                            }
                            latestHost?.takeIf { it.directories != merged }?.let { current ->
                                saveHosts(hosts.map { if (it.id == current.id) it.copy(directories = merged) else it })
                            }
                        }
                    }
                    .onFailure {
                        workspaceSyncInFlight.remove(host.id)
                        val latestHost = hosts.firstOrNull { it.id == host.id }
                        if (workspaceVersions[host.id] != version && latestHost != null) {
                            syncWorkspaceList(latestHost, latestHost.directories)
                        } else {
                            android.util.Log.w("SyncWorkspaces", "工作区同步失败：${it.message}")
                        }
                    }
            }
        }

        fun moveDirectory(host: HostProfile, from: Int, offset: Int) {
            val dirs = host.directories.toMutableList()
            if (from !in dirs.indices) return
            val to = (from + offset).coerceIn(0, dirs.lastIndex)
            if (from == to) return
            val item = dirs.removeAt(from)
            dirs.add(to, item)
            val updatedHost = host.copy(directories = dirs)
            saveHosts(hosts.map { if (it.id == host.id) updatedHost else it })
            syncWorkspaceList(updatedHost, dirs, orderChanged = true)
        }

        fun replaceAgents(ordered: List<AgentPreset>) {
            if (agents.toList() == ordered) return
            val previous = agents.associateBy { it.id }
            val nextIds = ordered.mapTo(mutableSetOf()) { it.id }
            val nextByCommand = ordered.associateBy { it.command }
            fun updatedSelection(id: String): String =
                if (id in nextIds) id else nextByCommand[previous[id]?.command]?.id ?: ordered.firstOrNull()?.id.orEmpty()

            hosts.forEach { host ->
                val id = store.loadHostSelectedAgent(host.id)
                if (id.isNotBlank() && id !in nextIds) store.saveHostSelectedAgent(host.id, updatedSelection(id))
            }
            selectedAgentId = updatedSelection(selectedAgentId)
            agents.clear()
            agents.addAll(ordered)
            store.saveAgents(ordered)
        }

        fun syncAgentList(host: HostProfile, items: List<AgentPreset>) {
            if (offlineMode || syncUrl.isBlank()) return
            val identity = SyncClient.agentRevisionIdentity(store.loadSyncUsername())
            val version = (agentVersions[identity] ?: 0) + 1
            agentVersions[identity] = version
            agentSaves.add(identity)
            scope.launch {
                val result = runCatching {
                    withContext(SyncClient.dispatcher) {
                        val baseRevision = store.loadAgentRevision(identity).coerceAtLeast(0)
                        val response = SyncClient.saveAgents(host, items, baseRevision)
                        store.saveAgentRevision(identity, response.optInt("revision", baseRevision))
                        response
                    }
                }
                if (agentVersions[identity] == version) agentSaves.remove(identity)
                result
                    .onSuccess { response ->
                        if (agentVersions[identity] == version) {
                            replaceAgents(SyncClient.agentsFromSnapshot(response))
                        }
                    }
                    .onFailure { android.util.Log.w("SyncAgents", "Agent 同步失败：${it.message}") }
            }
        }

        suspend fun syncHostProfiles(): List<HostProfile> {
            val localHosts = withContext(Dispatchers.Main) { hosts.toList() }
            val (localAgents, localSelectedAgentId) = withContext(Dispatchers.Main) { agents.toList() to selectedAgentId }
            val dirtySnapshot = withContext(Dispatchers.Main) { dirtyHostProfiles.toSet() }
            val allRemote = SyncClient.listHosts()
            val active = allRemote.filterNot { it.optBoolean("deleted") }
            val deleted = allRemote.filter { it.optBoolean("deleted") }
            val matched = mutableSetOf<String>()
            val idRemaps = mutableMapOf<String, String>()
            val successfullyUploadedIds = mutableSetOf<String>()
            val agentCommand = localAgents.firstOrNull { it.id == localSelectedAgentId }?.command
                ?: localAgents.firstOrNull()?.command.orEmpty()
            val result = localHosts.mapNotNull { local ->
                val deletedProfile = deleted.firstOrNull { it.optString("id") == local.id }
                if (deletedProfile != null) {
                    val canonicalId = deletedProfile.optString("canonical_id")
                    if (canonicalId.isBlank() || active.none { it.optString("id") == canonicalId }) return@mapNotNull null
                    matched.add(canonicalId)
                    idRemaps[local.id] = canonicalId
                    return@mapNotNull local.copy(id = canonicalId)
                }
                val aliasMatches = allRemote.filter { SyncClient.matchesLegacyHost(local, it) }
                val deletedByUniqueAlias = aliasMatches.size == 1 && aliasMatches.single().optBoolean("deleted")
                if (deletedByUniqueAlias) return@mapNotNull null
                val profile = active.firstOrNull { it.optString("id") == local.id }
                    ?: aliasMatches.filterNot { it.optBoolean("deleted") }.singleOrNull()
                if (local.id in dirtySnapshot) {
                    var canonicalLocal = if (profile == null) local else local.copy(id = profile.optString("id", local.id))
                    if (canonicalLocal.hasValidConfiguredPorts()) {
                        val upload = runCatching {
                            withContext(SyncClient.dispatcher) {
                                val response = SyncClient.saveHostProfile(canonicalLocal, agentCommand)
                                val canonicalId = response.optJSONObject("host")?.optString("id", canonicalLocal.id) ?: canonicalLocal.id
                                canonicalLocal = canonicalLocal.copy(id = canonicalId)
                                runCatching { SyncClient.updateHostProfile(canonicalLocal, agentCommand) }
                            }
                        }
                        if (upload.isSuccess) {
                            matched.add(canonicalLocal.id)
                            idRemaps[local.id] = canonicalLocal.id
                            successfullyUploadedIds.add(local.id)
                            successfullyUploadedIds.add(canonicalLocal.id)
                        } else if (profile != null) {
                            matched.add(profile.optString("id"))
                            idRemaps[local.id] = profile.optString("id", local.id)
                        }
                    } else if (profile != null) {
                        matched.add(profile.optString("id"))
                        idRemaps[local.id] = profile.optString("id", local.id)
                    }
                    canonicalLocal
                } else if (profile == null) {
                    if (!local.hasValidConfiguredPorts()) return@mapNotNull local
                    val response = SyncClient.saveHostProfile(local, agentCommand)
                    val canonicalId = response.optJSONObject("host")?.optString("id", local.id) ?: local.id
                    matched.add(canonicalId)
                    idRemaps[local.id] = canonicalId
                    if (canonicalId == local.id) local else local.copy(id = canonicalId)
                } else {
                    matched.add(profile.optString("id"))
                    idRemaps[local.id] = profile.optString("id", local.id)
                    val lan = profile.optString("lan_address")
                    val external = profile.optString("external_address")
                    val lanPort = if (profile.has("lan_port") && !profile.isNull("lan_port")) profile.optInt("lan_port", local.lanPort) else local.lanPort
                    val externalPort = if (profile.has("external_port") && !profile.isNull("external_port")) profile.optInt("external_port", local.externalPort) else local.externalPort
                    local.copy(id = profile.optString("id", local.id), name = profile.optString("name", local.name),
                        address = external.ifBlank { lan }, lanAddress = lan, externalAddress = external,
                        port = profile.optInt("port", local.port), lanPort = lanPort, externalPort = externalPort,
                        username = profile.optString("username").ifBlank { local.username },
                        password = local.password.ifBlank { store.loadHostPassword(local.id) },
                        icon = profile.optString("icon", local.icon),
                        selectedAgentCommand = profile.optString("selected_agent_command").takeIf { it.isNotBlank() } ?: local.selectedAgentCommand)
                }
            }.toMutableList()
            active.filterNot { it.optString("id") in matched }.forEach { profile ->
                val lan = profile.optString("lan_address")
                val external = profile.optString("external_address")
                val port = profile.getInt("port")
                val lanPort = if (profile.has("lan_port") && !profile.isNull("lan_port")) profile.getInt("lan_port") else port
                val externalPort = if (profile.has("external_port") && !profile.isNull("external_port")) profile.getInt("external_port") else port
                val id = profile.optString("id")
                val localPassword = store.loadHostPassword(id)
                result.add(HostProfile(id, profile.optString("name", "主机"), external.ifBlank { lan },
                    port, profile.optString("username"), password = localPassword, icon = profile.optString("icon", "⌘"),
                    lanAddress = lan, externalAddress = external, legacyAddress = "",
                    lanPort = lanPort, externalPort = externalPort,
                    selectedAgentCommand = profile.optString("selected_agent_command").takeIf { it.isNotBlank() }))
            }
            val uniqueResult = result.distinctBy { it.id }
            val snapshotIds = localHosts.mapTo(mutableSetOf()) { it.id }
            withContext(Dispatchers.Main) {
                val latestHosts = hosts.toList()
                val latestById = latestHosts.associateBy { it.id }
                // A host profile poll may finish after the user edits directories; keep the live local list.
                val reconciled = uniqueResult.map { synced ->
                    val sourceId = idRemaps.entries.firstOrNull { it.value == synced.id }?.key ?: synced.id
                    val current = latestById[synced.id] ?: latestById[sourceId]
                    if (current != null) synced.copy(
                        password = if (synced.password.isNotBlank()) synced.password else current.password.ifBlank { store.loadHostPassword(current.id) },
                        username = if (synced.username.isNotBlank()) synced.username else current.username,
                        directories = current.directories,
                        agents = current.agents,
                        selectedAgent = current.selectedAgent,
                        selectedAgentCommand = synced.selectedAgentCommand ?: current.selectedAgentCommand
                    ) else synced.copy(
                        password = synced.password.ifBlank { store.loadHostPassword(synced.id) }
                    )
                }.toMutableList()
                val reconciledIds = reconciled.mapTo(mutableSetOf()) { it.id }
                latestHosts.filter { it.id !in snapshotIds && it.id !in reconciledIds }.forEach { reconciled.add(it) }
                if (reconciled != latestHosts) {
                    val oldSelected = selectedHostId
                    saveHosts(reconciled)
                    idRemaps[oldSelected]?.let { selectedHostId = it }
                }
                var dirtyProfilesChanged = false
                var dirtyWorkspacesChanged = false
                val syncAccountPrefix = store.loadSyncUsername().lowercase()
                idRemaps.forEach { (oldId, canonicalId) ->
                    if (oldId != canonicalId) {
                        HostRouteResolver.invalidate(oldId)
                        HostRouteResolver.invalidate(canonicalId)
                        if (dirtyHostProfiles.remove(oldId)) {
                            dirtyHostProfiles.add(canonicalId)
                            dirtyProfilesChanged = true
                        }
                        if (dirtyWorkspaces.remove(oldId)) {
                            dirtyWorkspaces.add(canonicalId)
                            dirtyWorkspacesChanged = true
                        }
                        if (dirtyWorkspaceOrders.remove(oldId)) {
                            dirtyWorkspaceOrders.add(canonicalId)
                            store.saveDirtyWorkspaceOrders(dirtyWorkspaceOrders)
                        }
                        workspaceVersions.remove(oldId)?.let { oldVersion ->
                            workspaceVersions[canonicalId] = maxOf(workspaceVersions[canonicalId] ?: 0, oldVersion)
                        }
                        val oldRevKey = "$syncAccountPrefix:$oldId"
                        val newRevKey = "$syncAccountPrefix:$canonicalId"
                        val oldRev = store.loadWorkspaceRevision(oldRevKey)
                        if (oldRev >= 0 && oldRev > store.loadWorkspaceRevision(newRevKey)) {
                            store.saveWorkspaceRevision(newRevKey, oldRev)
                        }
                    }
                }
                successfullyUploadedIds.forEach { if (dirtyHostProfiles.remove(it)) dirtyProfilesChanged = true }
                if (dirtyProfilesChanged) store.saveDirtyHostProfiles(dirtyHostProfiles)
                if (dirtyWorkspacesChanged) store.saveDirtyWorkspaces(dirtyWorkspaces)
                if (idRemaps.isNotEmpty()) store.remapPendingSessionSyncHostIds(idRemaps)
                val canonicalById = reconciled.associateBy { it.id }
                sessions.toList().forEach { session ->
                    val oldId = session.task.host.id
                    val canonicalId = idRemaps[oldId] ?: oldId
                    val canonicalHost = canonicalById[canonicalId] ?: return@forEach
                    if (session.task.host != canonicalHost) {
                        session.task = session.task.copy(host = canonicalHost)
                        sessionStore.save(session.task)
                    }
                }
            }
            return withContext(Dispatchers.Main) { hosts.toList() }
        }

        var refreshShared: (HostProfile) -> Unit = {}

        fun closeSession(session: TerminalSessionState, syncDeletion: Boolean = true, terminateRemote: Boolean = true) {
            val index = sessions.indexOf(session)
            if (index < 0) return
            sessionStore.remove(session.task.id)
            if (syncDeletion && !offlineMode) {
                store.enqueueSessionSync(session.task, "DELETE")
                refreshShared(session.task.host)
            }
            AutoConfirmEngine.unregisterSession(session.task.id)
            session.onConnectionUnavailable()
            TerminalConnectionRegistry.unregister(session.task.id, session.controller)
            session.controller.close(terminateRemote = terminateRemote)
            sessions.removeAt(index)
            JarvisWatchOverseer.onSessionClosed(session.task.id)
            if (sessions.isEmpty()) {
                route = AppRoute.HOME
                if (!dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.config.enabled) {
                    TerminalKeepAliveService.stop(appContext)
                }
            } else {
                activePage = when {
                    index < activePage -> activePage - 1
                    index == activePage -> (index - 1).coerceAtLeast(0)
                    else -> activePage
                }.coerceIn(0, sessions.lastIndex)
            }
        }

        fun switchToAccount(username: String, password: String, token: String, rememberPassword: Boolean) {
            scope.launch {
                // Stop old-account sync before replacing credentials, then let any in-flight request finish.
                offlineMode = true
                store.saveOfflineMode(true)
                syncToken = ""
                SyncClient.configure(syncUrl, "")
                withContext(SyncClient.dispatcher) { }
                JarvisWatchOverseer.resetForAccountSwitch()
                sessions.toList().forEach { closeSession(it, syncDeletion = false, terminateRemote = false) }
                dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.stop()
                dev.remote.terminal.jarvis.meeting.MeetingRecordingService.stop(appContext)

                store.saveSyncCredentials(username, password, rememberPassword)
                store.saveSyncSettings(syncUrl, token)
                sessionStore.switchAccount(username)
                hosts.clear(); hosts.addAll(store.loadHosts())
                agents.clear(); agents.addAll(store.loadAgents())
                operationLogs.clear(); operationLogs.addAll(store.loadOperationLogs(username))
                selectedHostId = hosts.firstOrNull()?.id.orEmpty()
                selectedAgentId = agents.firstOrNull()?.id.orEmpty()
                dirtyWorkspaces.clear(); dirtyWorkspaces.addAll(store.loadDirtyWorkspaces())
                dirtyWorkspaceOrders.clear(); dirtyWorkspaceOrders.addAll(store.loadDirtyWorkspaceOrders())
                dirtyHostProfiles.clear(); dirtyHostProfiles.addAll(store.loadDirtyHostProfiles())
                workspaceVersions.clear(); workspaceSyncInFlight.clear()
                agentVersions.clear(); agentSaves.clear()
                sessionSyncErrors.clear()
                quotas.clear(); quotaAttempts.clear(); quotaSuccesses.clear(); quotaJobs.clear()
                sharedSessions = null; sharedHost = null; startupShared = emptyList()
                activePage = 0
                sessionsRestored = true
                autoEnterEnabled = store.loadAutoEnterEnabled()
                autoEnterDelaySeconds = store.loadAutoEnterDelaySeconds()
                quotaIntervalSeconds = store.loadQuotaIntervalSeconds()
                deviceLayoutMode = store.loadDeviceLayoutMode()
                tiledMode = store.loadTiledMode()
                jarvisEnabled = store.loadJarvisEnabled()
                AutoConfirmEngine.globalEnabled = autoEnterEnabled
                AutoConfirmEngine.globalDelaySeconds = autoEnterDelaySeconds
                val jarvisConfig = dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.config
                jarvisConfig.enabled = jarvisEnabled
                jarvisConfig.wakeWord = store.loadJarvisWakeWord()
                jarvisConfig.autoWhisperConfirm = store.loadJarvisAutoConfirm()
                jarvisConfig.notifyOnTaskFinished = store.loadJarvisNotifyFinished()
                jarvisConfig.bluetoothScoEnabled = store.loadJarvisBluetoothSco()
                jarvisConfig.asrEngineMode = store.loadJarvisAsrMode()
                jarvisConfig.targetHostId = store.loadJarvisTargetHostId()
                jarvisConfig.targetAgentCommand = store.loadJarvisTargetAgentCommand()
                jarvisConfig.targetModel = store.loadJarvisModel()
                jarvisConfig.targetEffort = store.loadJarvisEffort()
                if (jarvisEnabled) dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.start()
                autoSyncEnabled = store.loadAutoSyncEnabled()
                syncIntervalSeconds = store.loadSyncIntervalSeconds()
                offlineMode = false
                store.saveOfflineMode(false)
                syncToken = token
                route = AppRoute.HOME
            }
        }

        fun recordOperationLog(task: TerminalTask, action: String = "open") {
            val account = store.loadSyncUsername().trim().lowercase()
            val entry = OperationLogEntry(
                id = UUID.randomUUID().toString().replace("-", ""),
                createdAt = System.currentTimeMillis(),
                hostId = task.host.id,
                hostName = task.host.name,
                sshUsername = task.host.username,
                directoryId = task.directory.id,
                directoryName = task.directory.name,
                directoryPath = task.directory.path,
                agentId = task.agent.id,
                agentName = task.agent.name,
                agentCommand = task.agent.command,
                sessionId = task.id,
                sessionName = task.displayName,
                client = "android",
                action = action,
                account = account,
                agentIcon = task.agent.icon,
                titleSource = task.titleSource,
            )
            val merged = store.appendOperationLog(entry)
            operationLogs.clear()
            operationLogs.addAll(merged)
            if (!offlineMode && syncUrl.isNotBlank() && syncToken.isNotBlank()) {
                scope.launch {
                    runCatching {
                        val remote = withContext(SyncClient.dispatcher) { SyncClient.pushOperationLogs(listOf(entry)) }
                        val synced = store.mergeOperationLogs(remote, account)
                        if (store.loadSyncUsername().trim().lowercase() == account) {
                            operationLogs.clear()
                            operationLogs.addAll(synced)
                        }
                    }
                }
            }
        }

        suspend fun syncOperationLogs() {
            if (offlineMode || syncUrl.isBlank() || syncToken.isBlank()) return
            val account = store.loadSyncUsername().trim().lowercase()
            val local = store.loadOperationLogs(account)
            val remote = withContext(SyncClient.dispatcher) {
                if (local.isNotEmpty()) SyncClient.pushOperationLogs(local.take(50))
                else SyncClient.fetchOperationLogs(200)
            }
            val merged = store.mergeOperationLogs(remote, account)
            if (store.loadSyncUsername().trim().lowercase() == account) {
                operationLogs.clear()
                operationLogs.addAll(merged)
            }
        }

        fun uniqueTaskTitle(
            host: HostProfile,
            directory: ProjectDirectory,
            agent: AgentPreset,
            sessionId: String,
            title: String,
        ): String {
            val siblings = sessions.filter {
                it.task.id != sessionId && it.task.host.id == host.id &&
                    it.task.directory.path.equals(directory.path, true) && it.task.agent.command == agent.command
            }.map { it.task.displayName }.toSet()
            if (title !in siblings) return title
            val suffix = sessionId.replace("-", "").takeLast(6).ifBlank { "session" }
            var candidate = "$title · $suffix"
            var length = 8
            while (candidate in siblings && length <= sessionId.length) {
                candidate = "$title · ${sessionId.replace("-", "").takeLast(length)}"
                length += 2
            }
            return candidate
        }

        fun applySessionTitle(session: TerminalSessionState, title: String, source: String) {
            val cleanTitle = title.trim().replace(Regex("[\\u0000-\\u001f\\u007f]"), " ").take(512)
            val uniqueTitle = uniqueTaskTitle(session.task.host, session.task.directory, session.task.agent, session.task.id, cleanTitle)
            if (uniqueTitle.isBlank()
                || (session.task.titleSource == "manual" && source != "manual")
                || (session.task.titleSource == "agent" && source == "default")) return
            if (uniqueTitle == session.task.displayName && source == session.task.titleSource) return
            val updated = session.task.copy(displayName = uniqueTitle, titleSource = source)
            session.task = updated
            sessionStore.save(updated)
            if (!offlineMode) store.enqueueSessionSync(updated, "PUT", SyncClient.sessionItem(updated))
            if (!offlineMode && autoSyncEnabled && syncUrl.isNotBlank() && syncToken.isNotBlank()) {
                scope.launch {
                    runCatching {
                        val account = store.loadSyncUsername()
                        val pending = store.loadPendingSessionSync(account, updated.host)
                        withContext(SyncClient.dispatcher) { SyncClient.syncSessions(updated.host, pending) }
                    }
                }
            }
            val updatedLogs = store.updateOperationLogSessionTitle(updated.id, uniqueTitle, source)
            operationLogs.clear()
            operationLogs.addAll(store.loadOperationLogs())
            if (!offlineMode && syncUrl.isNotBlank() && syncToken.isNotBlank() && updatedLogs.isNotEmpty()) {
                val account = store.loadSyncUsername().trim().lowercase()
                scope.launch {
                    runCatching {
                        val remote = withContext(SyncClient.dispatcher) { SyncClient.pushOperationLogs(updatedLogs.filter { it.sessionId.replace("-", "").equals(updated.id.replace("-", ""), true) }) }
                        val synced = store.mergeOperationLogs(remote)
                        if (store.loadSyncUsername().trim().lowercase() == account) {
                            operationLogs.clear()
                            operationLogs.addAll(synced)
                        }
                    }
                }
            }
        }

        fun openTask(
            host: HostProfile,
            directory: ProjectDirectory,
            agent: AgentPreset,
            restoredTask: TerminalTask? = null,
            attachOrCreate: Boolean = false,
            navigateToTerminal: Boolean = true,
            reuseExisting: Boolean = false,
        ) {
            val existingIndex = findOpenWorkspaceSessionIndex(sessions, host.id, directory, agent)
            if (existingIndex >= 0) {
                sessions[existingIndex].let {
                    it.isMinimized = false
                    it.unread = false
                }
                if (navigateToTerminal) {
                    activePage = existingIndex
                    route = AppRoute.TERMINAL
                }
                return
            }
            runCatching { TerminalKeepAliveService.start(appContext) }
                .onFailure { error ->
                    Toast.makeText(appContext, "后台 SSH 保活未能启动：${error.message ?: "系统拒绝启动服务"}", Toast.LENGTH_SHORT).show()
                }
            val same = sessions.count { it.task.host.id == host.id && it.task.directory.id == directory.id && it.task.agent.id == agent.id }
            val agentLabel = if (same == 0) agent.name else "${agent.name} ${same + 1}"
            val baseDisplayName = if (directory.name.isNotBlank()) "${directory.name} · $agentLabel" else agentLabel
            val taskHost = if (host.password.isNotBlank()) host else host.copy(password = store.loadHostPassword(host.id))
            val sessionId = restoredTask?.id ?: UUID.randomUUID().toString().replace("-", "")
            val displayName = uniqueTaskTitle(host, directory, agent, sessionId, restoredTask?.displayName ?: baseDisplayName)
            val task = (restoredTask?.copy(displayName = displayName)
                ?: TerminalTask(sessionId, taskHost, directory, agent, displayName))
                .let { if (it.host.password.isBlank() && taskHost.password.isNotBlank()) it.copy(host = taskHost) else it }
            if (restoredTask == null || attachOrCreate) {
                sessionStore.save(task)
                if (!offlineMode) {
                    store.enqueueSessionSync(task, "PUT", SyncClient.sessionItem(task))
                    refreshShared(taskHost)
                }
                if (restoredTask == null) recordOperationLog(task, "open")
            }
            val state = TerminalSessionState(task, mainHandler, appContext) { sessionTask ->
                quotaKey(sessionTask.host, sessionTask.agent.command)?.let(quotas::get)
            }
            state.buffer.onAgentTitle = { title -> mainHandler.post { applySessionTitle(state, title, "agent") } }
            state.buffer.onJarvisCommand = { cmd, payload ->
                mainHandler.post {
                    when (cmd.lowercase()) {
                        "speak" -> dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.speakWithState(payload)
                        "vibrate" -> alertConfirmation(appContext)
                        "tile" -> {
                            val tiled = payload.equals("true", true) || payload == "1"
                            tiledMode = tiled
                            store.saveTiledMode(tiled)
                        }
                        "focus" -> {
                            val idx = payload.toIntOrNull()
                            if (idx != null && idx in sessions.indices) {
                                activePage = idx
                            }
                        }
                    }
                }
            }
            state.controller = SshTerminalController(
                task = task, store = store, restoreOnly = restoredTask != null && !attachOrCreate,
                onStatus = { value ->
                    mainHandler.post {
                        state.isSessionConnected = value.startsWith("已连接")
                        state.status = value
                        if (value.contains("重连") || value.contains("恢复 SSH") || value == "已断开" || value.startsWith("远端终端已结束")) {
                            state.onConnectionUnavailable()
                        }
                        state.sampleWorkspaceTask(notifyCompletion = true)
                        if (value.startsWith("已连接")) state.resumeAutoEnter(autoEnterDelaySeconds, autoEnterEnabled)
                    }
                },
                onBytes = { bytes ->
                    state.buffer.feed(bytes)
                    AutoConfirmEngine.onOutputReceived(task.id)
                    mainHandler.post {
                        state.noteOutputChunk()
                        if (route != AppRoute.TERMINAL || sessions.getOrNull(activePage) !== state) {
                            state.unread = true
                        }
                    }
                },
                onHostKey = { address, port, fingerprint, resolver -> mainHandler.post {
                    state.hostKeyAddress = address; state.hostKeyPort = port; state.hostFingerprint = fingerprint; state.resolveHostKey = resolver
                    state.sampleWorkspaceTask()
                    if (!JarvisWatchOverseer.isWatching(task.id)) alertConfirmation(appContext)
                } },
            )
            TerminalConnectionRegistry.register(task.id, state.controller)
            AutoConfirmEngine.registerSession(task.id, state)
            sessions.add(state)
            if (navigateToTerminal && (restoredTask == null || attachOrCreate)) {
                activePage = sessions.lastIndex
                route = AppRoute.TERMINAL
            }
            state.controller.start()
        }

        fun restoreFromLog(entry: OperationLogEntry) {
            val existingIndex = sessions.indexOfFirst {
                it.task.id == entry.sessionId || it.task.id.replace("-", "") == entry.sessionId.replace("-", "")
            }
            if (existingIndex >= 0) {
                activePage = existingIndex
                sessions[existingIndex].unread = false
                route = AppRoute.TERMINAL
                return
            }
            val host = hosts.firstOrNull { it.id == entry.hostId }
                ?: hosts.firstOrNull { it.name == entry.hostName }
            if (host == null) {
                Toast.makeText(appContext, "未找到主机 ${entry.hostName}，请先添加主机", Toast.LENGTH_SHORT).show()
                return
            }
            val dir = host.directories.firstOrNull { it.path == entry.directoryPath || it.id == entry.directoryId }
                ?: ProjectDirectory(
                    entry.directoryId.ifBlank { UUID.randomUUID().toString() },
                    entry.directoryName.ifBlank { entry.directoryPath },
                    entry.directoryPath,
                )
            val agent = agents.firstOrNull { it.command == entry.agentCommand || it.id == entry.agentId }
                ?: AgentPreset(
                    entry.agentId.ifBlank { UUID.randomUUID().toString() },
                    entry.agentName.ifBlank { entry.agentCommand },
                    entry.agentCommand,
                    "✳",
                )
            val targetId = entry.sessionId.ifBlank { UUID.randomUUID().toString() }
            val displayName = entry.sessionName.ifBlank { "${dir.name} · ${agent.name}" }
            val task = TerminalTask(targetId, host, dir, agent, displayName, entry.titleSource)
            recordOperationLog(task, "resume")
            openTask(host, dir, agent, restoredTask = task, attachOrCreate = true)
        }

        fun openSharedSession(host: HostProfile, item: org.json.JSONObject, activate: Boolean = true) {
            val id = item.getString("id").replace("-", "")
            val path = item.getString("directory_path")
            val command = item.getString("agent_command")
            val existing = sessions.indexOfFirst {
                it.task.id.replace("-", "") == id
            }
            if (existing >= 0) {
                val remoteName = item.optString("display_name")
                val remoteSource = item.optString("title_source", "default").takeIf { it in setOf("default", "agent", "manual") } ?: "default"
                if (remoteName.isNotBlank()) applySessionTitle(sessions[existing], remoteName, remoteSource)
                if (activate) { activePage = existing; route = AppRoute.TERMINAL }
                return
            }
            val currentHost = hosts.firstOrNull { it.id == host.id } ?: run {
                Toast.makeText(appContext, "找不到远端实例对应的主机，请先同步或重新添加主机", Toast.LENGTH_SHORT).show()
                return
            }
            val effectiveHost = if (currentHost.password.isNotBlank()) currentHost else currentHost.copy(password = store.loadHostPassword(currentHost.id))
            val directory = effectiveHost.directories.firstOrNull { it.path == path }
                ?: ProjectDirectory(UUID.randomUUID().toString(), item.getString("directory_name"), path)
            val updatedHost = if (directory in effectiveHost.directories) effectiveHost else effectiveHost.copy(directories = effectiveHost.directories + directory)
            if (updatedHost != currentHost) saveHosts(hosts.map { if (it.id == currentHost.id) updatedHost else it })
            val agent = agents.firstOrNull { it.command == command }
                ?: AgentPreset(UUID.randomUUID().toString(), item.getString("agent_name"), command, "✳").also { agents.add(it); store.saveAgents(agents) }
            val sameWorkspaceAgent = findOpenWorkspaceSessionIndex(sessions, updatedHost.id, directory, agent)
            if (sameWorkspaceAgent >= 0) {
                sessions[sameWorkspaceAgent].let {
                    it.isMinimized = false
                    it.unread = false
                }
                if (activate) { activePage = sameWorkspaceAgent; route = AppRoute.TERMINAL }
                return
            }
            val baseDisplayName = item.optString("display_name").ifBlank {
                if (directory.name.isNotBlank()) "${directory.name} · ${agent.name}" else agent.name
            }
            val displayName = uniqueTaskTitle(updatedHost, directory, agent, id, baseDisplayName)
            val titleSource = item.optString("title_source", "default").takeIf { it in setOf("default", "agent", "manual") } ?: "default"
            val task = TerminalTask(id, updatedHost, directory, agent, displayName, titleSource)
            sessionStore.save(task)
            openTask(updatedHost, directory, agent, task, navigateToTerminal = activate)
        }

        suspend fun syncSharedSessions(host: HostProfile) {
            val account = store.loadSyncUsername()
            val pendingBeforePull = store.loadPendingSessionSync(account, host)
            val batch = withContext(SyncClient.dispatcher) { SyncClient.syncSessions(host, pendingBeforePull) }
            store.clearPendingSessionSync(batch.completedMutationIds)
            val pendingAfterPush = store.loadPendingSessionSync(account, host)
            val items = SyncClient.mergeSessionItems(batch.remoteItems, pendingAfterPush)
            startupShared = startupShared.filterNot { it.first.id == host.id } + items.map { host to it }
            val remoteIds = items.map { it.optString("id").replace("-", "") }.toSet()
            sessions.toList().filter { session ->
                session.task.host.id == host.id && session.task.id.replace("-", "") !in remoteIds &&
                    android.os.SystemClock.elapsedRealtime() - session.startedAt > 15_000L
            }.forEach { closeSession(it, syncDeletion = false) }
            // Keep the remote list visible without attaching every remote tmux session automatically.
            // The user can choose an instance from HomeScreen when they want to take it over.
            if (sharedHost?.id == host.id && sharedSessions != null) sharedSessions = items
        }

        refreshShared = { host ->
            if (!offlineMode && autoSyncEnabled) {
                scope.launch {
                    runCatching { syncSharedSessions(host) }
                        .onFailure { android.util.Log.w("SyncShared", "${host.name} 同步失败：${it.message}") }
                }
            }
        }

        fun renameTask(session: TerminalSessionState, newName: String) {
            val trimmed = newName.trim()
            if (trimmed.isNotBlank() && trimmed != session.task.displayName) {
                applySessionTitle(session, trimmed, "manual")
                refreshShared(session.task.host)
            }
        }

        LaunchedEffect(Unit) {
            sessionStore.load(hosts, agents).forEach { task ->
                if (offlineMode || !autoSyncEnabled || syncUrl.isBlank() || syncToken.isBlank()) openTask(task.host, task.directory, task.agent, task)
            }
            activePage = activePage.coerceIn(0, (sessions.size - 1).coerceAtLeast(0))
            sessionsRestored = true
        }

        LaunchedEffect(Unit) {
            fun resolveSessionMatch(selector: dev.remote.terminal.jarvis.mcp.SessionSelector): TerminalSessionState? {
                if (sessions.isEmpty()) return null
                if (!selector.hasAnyFilter()) {
                    return sessions.getOrNull(activePage) ?: sessions.firstOrNull()
                }
                selector.sessionId?.let { sid ->
                    val normalized = sid.replace("-", "").lowercase()
                    sessions.firstOrNull {
                        it.task.id.equals(sid, true) ||
                            it.task.id.replace("-", "").equals(normalized, true) ||
                            it.task.id.replace("-", "").startsWith(normalized, true)
                    }?.let { return it }
                }
                selector.sessionIndex?.let { idx ->
                    sessions.getOrNull(idx)?.let { return it }
                }

                val wsKey = (selector.workspaceName ?: selector.query ?: selector.sessionId)?.trim().orEmpty()
                val pathKey = selector.workspacePath?.trim().orEmpty()
                val hostKey = selector.hostName?.trim().orEmpty()
                val agentKey = selector.agentName?.trim().orEmpty()

                val exactPathMatches = if (pathKey.isNotEmpty()) sessions.filter { s ->
                    s.task.directory.path.equals(pathKey, true) &&
                        (hostKey.isEmpty() || s.task.host.id.equals(hostKey, true) || s.task.host.name.equals(hostKey, true)) &&
                        (agentKey.isEmpty() || s.task.agent.name.equals(agentKey, true) || s.task.agent.command.equals(agentKey, true))
                } else emptyList()
                if (exactPathMatches.size > 1) return null
                if (exactPathMatches.size == 1) return exactPathMatches.single()
                val exactWorkspaceMatches = if (wsKey.isNotEmpty()) sessions.filter { s ->
                    (s.task.directory.name.equals(wsKey, true) || s.task.directory.path.equals(wsKey, true) || s.task.displayName.equals(wsKey, true)) &&
                        (hostKey.isEmpty() || s.task.host.id.equals(hostKey, true) || s.task.host.name.equals(hostKey, true)) &&
                        (agentKey.isEmpty() || s.task.agent.name.equals(agentKey, true) || s.task.agent.command.equals(agentKey, true))
                } else emptyList()
                if (exactWorkspaceMatches.size > 1) return null
                if (exactWorkspaceMatches.size == 1) return exactWorkspaceMatches.single()

                val scored = sessions.mapIndexed { idx, s ->
                    var score = 0
                    val dirName = s.task.directory.name
                    val dirPath = s.task.directory.path
                    val disp = s.task.displayName
                    val labelTitle = sessionDisplayLabel(s.task)
                    val hName = s.task.host.name
                    val hId = s.task.host.id
                    val aName = s.task.agent.name
                    val aCmd = s.task.agent.command

                    if (pathKey.isNotEmpty()) {
                        if (dirPath.equals(pathKey, true)) score += 100
                        else if (dirPath.contains(pathKey, true)) score += 50
                        else score -= 40
                    }
                    if (wsKey.isNotEmpty()) {
                        val wsScore = dev.remote.terminal.jarvis.intent.JarvisEntityResolver.scoreCandidate(
                            wsKey,
                            listOf(dirName, disp, labelTitle, dirPath)
                        )
                        if (wsScore != null) score += wsScore
                        else score -= 25
                    }
                    if (hostKey.isNotEmpty()) {
                        val hScore = dev.remote.terminal.jarvis.intent.JarvisEntityResolver.scoreCandidate(
                            hostKey,
                            listOf(hId, hName)
                        )
                        if (hScore != null) score += (hScore * 0.65).toInt()
                        else score -= 35
                    }
                    if (agentKey.isNotEmpty()) {
                        val matchedAgent = dev.remote.terminal.jarvis.intent.JarvisEntityResolver.resolveAgent(
                            agentKey,
                            listOf(s.task.agent)
                        )
                        if (matchedAgent != null) score += 60
                        else score -= 30
                    }
                    if (s.isSessionConnected) score += 8
                    if (idx == activePage) score += 5
                    Triple(score, idx, s)
                }
                val best = scored.maxByOrNull { it.first }
                return if (best != null && best.first >= 25) best.third else null
            }

            fun openSessionsHint(): String {
                if (sessions.isEmpty()) return "当前没有已打开的工作区终端实例"
                return sessions.mapIndexed { i, s -> "${i}:${s.task.directory.name}(${s.task.agent.name},${s.task.id.takeLast(6)})" }.joinToString(", ")
            }

            fun formatExecResult(
                res: dev.remote.terminal.ssh.SshTerminalController.CommandExecResult,
                workspaceLabel: String
            ): dev.remote.terminal.jarvis.mcp.ToolOpResult {
                val json = org.json.JSONObject().apply {
                    put("ok", res.ok)
                    put("exit_code", res.exitCode)
                    put("timed_out", res.timedOut)
                    put("duration_ms", res.durationMs)
                    put("mode", res.mode)
                    put("workspace", workspaceLabel)
                    put("working_dir", res.workingDir)
                    put("stdout", res.stdout)
                    put("stderr", res.stderr)
                    put("truncated", res.truncated)
                    if (!res.error.isNullOrBlank()) put("error", res.error)
                }
                val preview = res.stdout.lines().lastOrNull { it.isNotBlank() }
                    ?: res.stderr.lines().lastOrNull { it.isNotBlank() }
                    ?: ""
                val voice = when {
                    res.timedOut -> "$workspaceLabel 命令执行超时（耗时 ${res.durationMs / 1000.0} 秒）。"
                    res.ok && preview.isNotBlank() -> "$workspaceLabel 执行完成，退出码 0，输出：${preview.take(45)}"
                    res.ok -> "$workspaceLabel 命令执行完成，退出码 0。"
                    else -> "$workspaceLabel 命令执行失败，退出码 ${res.exitCode}${if (preview.isNotBlank()) "，${preview.take(40)}" else ""}。"
                }
                return dev.remote.terminal.jarvis.mcp.ToolOpResult(
                    ok = res.ok,
                    detail = json.toString(),
                    voiceSummary = voice,
                    expectsFollowUp = true
                )
            }

            suspend fun dispatchTextToSession(
                target: TerminalSessionState,
                text: String,
                pressEnter: Boolean,
                sync: Boolean = false,
                timeoutMs: Long = dev.remote.terminal.ssh.SshTerminalController.DEFAULT_SYNC_TIMEOUT_MS,
                mode: String? = null
            ): dev.remote.terminal.jarvis.mcp.ToolOpResult {
                val label = "${target.task.directory.name}（${target.task.agent.name}）"
                val ctrl = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Main) {
                    val c = dev.remote.terminal.ssh.TerminalConnectionRegistry.get(target.task.id) ?: target.controller
                    if (target.status.startsWith("已断开") || target.status.startsWith("远端终端已结束")) {
                        c.start()
                    }
                    c
                }
                if (sync && pressEnter) {
                    val execRes = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
                        val effectiveMode = mode ?: if (ctrl.isShellSession()) "pty" else "pty_wait"
                        when (effectiveMode) {
                            "ssh_exec" -> ctrl.execCommandSync(text.trimEnd('\r', '\n'), timeoutMs)
                            "pty" -> if (ctrl.isShellSession()) {
                                ctrl.execInPtySync(text.trimEnd('\r', '\n'), timeoutMs)
                            } else {
                                ctrl.sendTextAndWaitSync(text, pressEnter = true, timeoutMs = timeoutMs, terminalBuffer = target.buffer)
                            }
                            else -> ctrl.sendTextAndWaitSync(text, pressEnter = true, timeoutMs = timeoutMs, terminalBuffer = target.buffer)
                        }
                    }
                    kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Main) { target.clearAttention() }
                    return formatExecResult(execRes, label)
                }

                val cleanText = text.trimEnd('\r', '\n')
                val outgoing = if (cleanText.contains('\n')) target.buffer.pasteSequence(cleanText) else cleanText
                if (outgoing.isNotEmpty()) {
                    ctrl.send(outgoing)
                }
                if (pressEnter) {
                    android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({
                        ctrl.send("\r")
                        target.clearAttention()
                    }, 120L)
                }
                return dev.remote.terminal.jarvis.mcp.ToolOpResult(
                    ok = true,
                    detail = "Sent command to session ${target.task.id} [$label]: ${cleanText.take(120)}",
                    voiceSummary = "已向工作区 $label 发送指令。"
                )
            }

            fun resolveHostBy(hostId: String?, hostName: String?): HostProfile? {
                if (!hostId.isNullOrBlank()) {
                    hosts.firstOrNull { it.id == hostId }?.let { return it }
                    dev.remote.terminal.jarvis.intent.JarvisEntityResolver.resolveHost(hostId, hosts)?.let { return it }
                }
                if (!hostName.isNullOrBlank()) {
                    dev.remote.terminal.jarvis.intent.JarvisEntityResolver.resolveHost(hostName, hosts)?.let { return it }
                }
                return hosts.firstOrNull { it.id == selectedHostId } ?: hosts.firstOrNull()
            }

            fun resolveDirectoryAcrossHosts(
                hostId: String?,
                hostName: String?,
                wsPath: String?,
                wsName: String?
            ): Pair<HostProfile, ProjectDirectory>? {
                if (!hostId.isNullOrBlank() || !hostName.isNullOrBlank()) {
                    val host = resolveHostBy(hostId, hostName) ?: return null
                    val dir = dev.remote.terminal.jarvis.intent.JarvisEntityResolver.resolveDirectory(wsName, wsPath, host.directories)
                        ?: if (wsName.isNullOrBlank() && wsPath.isNullOrBlank()) host.directories.firstOrNull() else null
                    return dir?.let { host to it }
                }
                val prioritizedHosts = buildList {
                    hosts.firstOrNull { it.id == selectedHostId }?.let { add(it) }
                    hosts.filterNot { it.id == selectedHostId }.forEach { add(it) }
                }
                for (host in prioritizedHosts) {
                    val dir = dev.remote.terminal.jarvis.intent.JarvisEntityResolver.resolveDirectory(wsName, wsPath, host.directories)
                    if (dir != null) return host to dir
                }
                if (wsName.isNullOrBlank() && wsPath.isNullOrBlank()) {
                    val fallbackHost = prioritizedHosts.firstOrNull() ?: return null
                    val fallbackDir = fallbackHost.directories.firstOrNull() ?: return null
                    return fallbackHost to fallbackDir
                }
                return null
            }

            dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.appStateProvider = {
                org.json.JSONObject().apply {
                    put("current_screen", route.name.lowercase())
                    put("selected_host_id", selectedHostId)
                    put("selected_host_name", hosts.firstOrNull { it.id == selectedHostId }?.name.orEmpty())
                    put("selected_agent_id", selectedAgentId)
                    put("tiled_mode", tiledMode)
                    put("active_page", activePage)
                    put("auto_confirm_enabled", autoEnterEnabled)
                    put("sessions", org.json.JSONArray().apply {
                        sessions.forEachIndexed { idx, s ->
                            val tailLine = s.buffer.visibleTextTail(6)
                                .lineSequence()
                                .map { it.trim() }
                                .filter { it.isNotBlank() }
                                .lastOrNull()
                                .orEmpty()
                            put(org.json.JSONObject().apply {
                                put("index", idx)
                                put("id", s.task.id)
                                put("workspace", s.task.directory.name)
                                put("path", s.task.directory.path)
                                put("host", s.task.host.name)
                                put("host_id", s.task.host.id)
                                put("agent", s.task.agent.name)
                                put("agent_command", s.task.agent.command)
                                put("title", sessionDisplayLabel(s.task))
                                put("display_name", s.task.displayName)
                                put("status", s.status)
                                put("connected", s.isSessionConnected)
                                put("focused", idx == activePage && route == AppRoute.TERMINAL)
                                put("minimized", s.isMinimized)
                                put("is_streaming", s.isStreaming)
                                put("auto_enter_pending", s.autoEnterDeadline != null)
                                put("pending_host_key", s.hostFingerprint != null)
                                put("needs_action", s.hasPendingConfirmation())
                                quotaKey(s.task.host, s.task.agent.command)?.let { qKey ->
                                    quotas[qKey]?.let { qList ->
                                        put("quotas", org.json.JSONArray().apply {
                                            qList.forEach { q ->
                                                put(org.json.JSONObject().apply {
                                                    put("minutes", q.minutes)
                                                    put("remaining_percent", q.remainingPercent)
                                                })
                                            }
                                        })
                                    }
                                }
                                if (tailLine.isNotBlank()) put("last_line", tailLine.take(60))
                            })
                        }
                    })
                    val attachedIds = sessions.map { it.task.id.replace("-", "") }.toSet()
                    put("shared_tasks", org.json.JSONArray().apply {
                        startupShared.forEach { (h, item) ->
                            val sid = item.optString("id")
                            if (sid.replace("-", "") !in attachedIds) {
                                put(org.json.JSONObject().apply {
                                    put("id", sid)
                                    put("host", h.name)
                                    put("host_id", h.id)
                                    put("workspace", item.optString("directory_name"))
                                    put("path", item.optString("directory_path"))
                                    put("agent", item.optString("agent_name"))
                                    put("agent_command", item.optString("agent_command"))
                                    put("display_name", item.optString("display_name"))
                                    put("status", item.optString("status"))
                                })
                            }
                        }
                    })
                    put("settings", org.json.JSONObject().apply {
                        put("device_layout_mode", deviceLayoutMode)
                        put("tiled_mode", tiledMode)
                        put("auto_confirm_enabled", autoEnterEnabled)
                        put("auto_confirm_delay", autoEnterDelaySeconds)
                        put("offline_mode", offlineMode)
                        put("auto_sync_enabled", autoSyncEnabled)
                        put("sync_interval", syncIntervalSeconds)
                        put("quota_interval", quotaIntervalSeconds)
                        put("jarvis_model", store.loadJarvisModel())
                        put("jarvis_effort", store.loadJarvisEffort())
                        put("jarvis_wake_word", store.loadJarvisWakeWord())
                        put("jarvis_notify_finished", store.loadJarvisNotifyFinished())
                        put("jarvis_bluetooth_sco", store.loadJarvisBluetoothSco())
                    })
                    put("hosts", org.json.JSONArray().apply {
                        hosts.forEach { h ->
                            put(org.json.JSONObject().apply {
                                put("id", h.id)
                                put("name", h.name)
                                put("lan_address", h.lanAddress)
                                put("external_address", h.externalAddress)
                                put("workspaces", org.json.JSONArray().apply {
                                    h.directories.forEach { d ->
                                        put(org.json.JSONObject().apply {
                                            put("id", d.id)
                                            put("name", d.name)
                                            put("path", d.path)
                                        })
                                    }
                                })
                                put("agents", org.json.JSONArray().apply {
                                    dev.remote.terminal.data.hostAgents(h, agents).forEach { a ->
                                        put(org.json.JSONObject().apply {
                                            put("id", a.id)
                                            put("name", a.name)
                                            put("command", a.command)
                                        })
                                    }
                                })
                            })
                        }
                    })
                    put("agents", org.json.JSONArray().apply {
                        agents.forEach { a ->
                            put(org.json.JSONObject().apply {
                                put("id", a.id)
                                put("name", a.name)
                                put("command", a.command)
                            })
                        }
                    })
                }
            }

            dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.selectHostHandler = { id, index, name ->
                val target = when {
                    id != null -> hosts.firstOrNull { it.id == id }
                        ?: dev.remote.terminal.jarvis.intent.JarvisEntityResolver.resolveHost(id, hosts)
                    index != null -> hosts.getOrNull(index)
                    name != null -> dev.remote.terminal.jarvis.intent.JarvisEntityResolver.resolveHost(name, hosts)
                    else -> null
                }
                if (target != null) {
                    selectHost(target)
                    true
                } else false
            }

            dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.selectAgentHandler = { id, name ->
                val activeAgents = hostAgents(hosts.firstOrNull { it.id == selectedHostId }, agents)
                val target = when {
                    id != null -> activeAgents.firstOrNull { it.id == id } ?: agents.firstOrNull { it.id == id }
                    name != null -> dev.remote.terminal.jarvis.intent.JarvisEntityResolver.resolveAgent(name, activeAgents)
                        ?: dev.remote.terminal.jarvis.intent.JarvisEntityResolver.resolveAgent(name, agents)
                    else -> null
                }
                if (target != null) {
                    selectAgent(target)
                    true
                } else false
            }

            dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.openTerminalHandler = { hostId, hostName, wsPath, wsName, cmd, agentName, reuseExisting, initialCommand, focus ->
                val resolvedPair = resolveDirectoryAcrossHosts(hostId, hostName, wsPath, wsName)
                val targetHost = resolvedPair?.first ?: resolveHostBy(hostId, hostName)
                if (targetHost == null) {
                    dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "No host found", "未找到可用主机。")
                } else {
                    val targetDir = resolvedPair?.second
                    val hostScopedAgents = dev.remote.terminal.data.hostAgents(targetHost, agents)
                    val targetAgent = when {
                        cmd != null -> dev.remote.terminal.jarvis.intent.JarvisEntityResolver.resolveAgent(cmd, hostScopedAgents)
                            ?: dev.remote.terminal.jarvis.intent.JarvisEntityResolver.resolveAgent(cmd, agents)
                        agentName != null -> dev.remote.terminal.jarvis.intent.JarvisEntityResolver.resolveAgent(agentName, hostScopedAgents)
                            ?: dev.remote.terminal.jarvis.intent.JarvisEntityResolver.resolveAgent(agentName, agents)
                        else -> null
                    } ?: dev.remote.terminal.data.hostSelectedAgent(targetHost, hostScopedAgents, store) ?: agents.firstOrNull()

                    if (targetDir == null) {
                        dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Workspace not found on ${targetHost.name}", "在主机 ${targetHost.name} 上未找到工作区 ${wsName ?: wsPath}。")
                    } else if (targetAgent == null) {
                        dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "No agent configured", "未配置可用开发者预设。")
                    } else {
                        val sameAgentIdx = findOpenWorkspaceSessionIndex(sessions, targetHost.id, targetDir, targetAgent)
                        val existingMatches = when {
                            sameAgentIdx >= 0 -> listOf(IndexedValue(sameAgentIdx, sessions[sameAgentIdx]))
                            reuseExisting && cmd == null && agentName == null -> sessions.withIndex().filter { (_, s) ->
                                s.task.host.id == targetHost.id &&
                                    normalizeWorkspacePath(s.task.directory.path) == normalizeWorkspacePath(targetDir.path)
                            }
                            else -> emptyList()
                        }
                        val existingIdx = existingMatches.singleOrNull()?.index ?: -1

                        if (reuseExisting && existingMatches.size > 1) {
                            val choices = existingMatches.joinToString("、") { (_, s) -> "${s.task.displayName}(${s.task.id})" }
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(
                                false,
                                "Multiple matching sessions: $choices",
                                "同一工作区有多个实例，请指定 session_id 或开发者。"
                            )
                        } else if (existingIdx >= 0) {
                            val existing = sessions[existingIdx]
                            existing.isMinimized = false
                            existing.unread = false
                            if (focus) {
                                activePage = existingIdx
                                route = AppRoute.TERMINAL
                            }
                            if (!initialCommand.isNullOrBlank()) {
                                val ctrl = dev.remote.terminal.ssh.TerminalConnectionRegistry.get(existing.task.id) ?: existing.controller
                                val cleanCmd = initialCommand.trimEnd('\r', '\n')
                                ctrl.send(if (cleanCmd.contains('\n')) existing.buffer.pasteSequence(cleanCmd) else cleanCmd)
                                android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({
                                    ctrl.send("\r")
                                    existing.clearAttention()
                                }, 120L)
                                dev.remote.terminal.jarvis.mcp.ToolOpResult(
                                    true,
                                    "Sent initial command to existing session ${existing.task.id}",
                                    "已向进行中的 ${targetDir.name} 任务发送指令。"
                                )
                            } else {
                                dev.remote.terminal.jarvis.mcp.ToolOpResult(
                                    true,
                                    "Focused existing session ${existing.task.id}",
                                    if (focus) "已为您切换到已打开的 ${targetDir.name} 终端。" else "工作区 ${targetDir.name} 正在运行中。"
                                )
                            }
                        } else {
                            openTask(targetHost, targetDir, targetAgent, navigateToTerminal = focus)
                            val opened = sessions.lastOrNull()
                            if (opened != null && !initialCommand.isNullOrBlank()) {
                                val ctrl = dev.remote.terminal.ssh.TerminalConnectionRegistry.get(opened.task.id) ?: opened.controller
                                val cleanCmd = initialCommand.trimEnd('\r', '\n')
                                ctrl.send(if (cleanCmd.contains('\n')) opened.buffer.pasteSequence(cleanCmd) else cleanCmd)
                                android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({
                                    ctrl.send("\r")
                                    opened.clearAttention()
                                }, 120L)
                                dev.remote.terminal.jarvis.mcp.ToolOpResult(
                                    true,
                                    "Opened session ${opened.task.id} and queued command",
                                    "已为您在后台启动 ${targetDir.name}（${targetAgent.name}）并发送指令。"
                                )
                            } else {
                                dev.remote.terminal.jarvis.mcp.ToolOpResult(
                                    true,
                                    "Opened ${targetDir.name} on ${targetHost.name}",
                                    "已为您打开 ${targetDir.name}（${targetAgent.name}）终端。"
                                )
                            }
                        }
                    }
                }
            }

            dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.dispatchTaskHandler = dispatch@{ args ->
                val taskPrompt = args.optString("task_prompt").ifBlank { args.optString("prompt") }.trim()
                if (taskPrompt.isBlank()) {
                    return@dispatch dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Missing task_prompt", "没有提供要派发的任务内容。")
                }

                val requestedHostId = args.optString("host_id").trim().takeIf { it.isNotBlank() }
                val requestedHostName = args.optString("host_name").ifBlank { args.optString("host") }.trim().takeIf { it.isNotBlank() }
                val requestedWorkspacePath = args.optString("workspace_path").ifBlank { args.optString("directory_path") }.trim().takeIf { it.isNotBlank() }
                val requestedWorkspaceName = args.optString("workspace_name").ifBlank { args.optString("directory_name") }.ifBlank { args.optString("workspace") }.trim().takeIf { it.isNotBlank() }
                val requestedAgentId = args.optString("agent_id").trim().takeIf { it.isNotBlank() }
                val requestedAgentName = args.optString("agent_name").ifBlank { args.optString("agent") }.trim().takeIf { it.isNotBlank() }
                val requestedSessionId = args.optString("session_id").trim().takeIf { it.isNotBlank() }
                val focus = args.optBoolean("focus", false)

                val resolution = withContext(kotlinx.coroutines.Dispatchers.Main) {
                    fun failure(message: String, voice: String) = Triple<TerminalSessionState?, dev.remote.terminal.jarvis.mcp.ToolOpResult?, Boolean>(
                        null, dev.remote.terminal.jarvis.mcp.ToolOpResult(false, message, voice), false
                    )

                    if (requestedSessionId != null) {
                        val exactId = requestedSessionId.replace("-", "")
                        var forced = sessions.firstOrNull { it.task.id.replace("-", "").equals(exactId, true) }
                        if (forced == null) {
                            val shared = startupShared.firstOrNull { (_, item) -> item.optString("id").replace("-", "").equals(exactId, true) }
                            if (shared != null) {
                                openSharedSession(shared.first, shared.second, activate = focus)
                                forced = sessions.firstOrNull { it.task.id.replace("-", "").equals(exactId, true) }
                            }
                        }
                        if (forced == null) return@withContext failure("Task session not found: $requestedSessionId", "没有找到任务会话 $requestedSessionId。")
                        if (requestedHostId != null && forced.task.host.id != requestedHostId) return@withContext failure("session_id does not match host_id", "会话与指定主机不匹配。")
                        if (requestedWorkspacePath != null && !forced.task.directory.path.equals(requestedWorkspacePath, true)) return@withContext failure("session_id does not match workspace_path", "会话与指定工作区不匹配。")
                        if (requestedWorkspaceName != null && !forced.task.directory.name.equals(requestedWorkspaceName, true)) return@withContext failure("session_id does not match workspace_name", "会话与指定工作区不匹配。")
                        if (requestedAgentId != null && forced.task.agent.id != requestedAgentId) return@withContext failure("session_id does not match agent_id", "会话与指定开发者不匹配。")
                        if (focus) {
                            activePage = sessions.indexOf(forced).coerceAtLeast(0)
                            route = AppRoute.TERMINAL
                        }
                        return@withContext Triple(forced, null, false)
                    }

                    val activeSession = sessions.getOrNull(activePage)
                    val hasWorkspaceTarget = requestedWorkspacePath != null || requestedWorkspaceName != null
                    val hostCandidates = when {
                        requestedHostId != null -> hosts.filter { it.id.equals(requestedHostId, true) }
                        requestedHostName != null -> {
                            val exact = hosts.filter { it.name.equals(requestedHostName, true) }
                            if (exact.isNotEmpty()) exact
                            else listOfNotNull(dev.remote.terminal.jarvis.intent.JarvisEntityResolver.resolveHost(requestedHostName, hosts))
                        }
                        hasWorkspaceTarget -> hosts
                        activeSession != null -> listOf(activeSession.task.host)
                        hosts.firstOrNull { it.id == selectedHostId } != null -> listOf(hosts.first { it.id == selectedHostId })
                        hosts.size == 1 -> hosts
                        else -> emptyList()
                    }
                    if (hostCandidates.isEmpty()) {
                        return@withContext failure("Host not found or missing", "请指定有效主机，或先查看当前主机与工作区列表。")
                    }
                    if ((requestedHostId != null || requestedHostName != null) && hostCandidates.size > 1) {
                        val options = hostCandidates.joinToString("、") { "${it.name}(${it.id})" }
                        return@withContext failure("Ambiguous host: $options", "主机名称有多个匹配项，请指定主机 ID。")
                    }

                    val directoryCandidates = hostCandidates.flatMap { host -> host.directories.map { host to it } }
                    fun disambiguateDir(matches: List<Pair<dev.remote.terminal.data.HostProfile, dev.remote.terminal.data.ProjectDirectory>>): Pair<dev.remote.terminal.data.HostProfile, dev.remote.terminal.data.ProjectDirectory>? {
                        if (matches.size <= 1) return matches.singleOrNull()
                        matches.firstOrNull { (h, d) ->
                            sessions.any { s -> s.task.host.id == h.id && s.task.directory.path.equals(d.path, true) }
                        }?.let { return it }
                        matches.firstOrNull { (h, _) -> h.id == activeSession?.task?.host?.id }?.let { return it }
                        matches.firstOrNull { (h, _) -> h.id == selectedHostId }?.let { return it }
                        return null
                    }
                    val matchedDirectory: Pair<dev.remote.terminal.data.HostProfile, dev.remote.terminal.data.ProjectDirectory>? = when {
                        requestedWorkspacePath != null -> {
                            val exact = directoryCandidates.filter { (_, dir) -> dir.path.equals(requestedWorkspacePath, true) }
                            val partial = if (exact.isEmpty()) directoryCandidates.filter { (_, dir) -> dir.path.contains(requestedWorkspacePath, true) } else exact
                            disambiguateDir(partial)
                        }
                        requestedWorkspaceName != null -> {
                            val scored = directoryCandidates.mapNotNull { pair ->
                                val dir = pair.second
                                val dirBase = dir.path.trimEnd('/', '\\').substringAfterLast('/').substringAfterLast('\\')
                                val sc = dev.remote.terminal.jarvis.intent.JarvisEntityResolver.scoreCandidate(
                                    requestedWorkspaceName,
                                    listOf(dir.name, dirBase, dir.path)
                                )
                                sc?.let { pair to it }
                            }.sortedByDescending { it.second }
                            val topScore = scored.firstOrNull()?.second
                            val topMatches = if (topScore != null) scored.filter { it.second == topScore }.map { it.first } else emptyList()
                            disambiguateDir(topMatches)
                        }
                        activeSession != null && hostCandidates.any { it.id == activeSession.task.host.id } ->
                            activeSession.task.host to activeSession.task.directory
                        hostCandidates.size == 1 && hostCandidates.first().directories.size == 1 -> directoryCandidates.singleOrNull()
                        else -> null
                    }
                    val ephemeralDirectory = if (
                        matchedDirectory == null && requestedWorkspacePath != null && requestedWorkspacePath.startsWith("/") &&
                        (requestedHostId != null || requestedHostName != null) && hostCandidates.size == 1 &&
                        directoryCandidates.none { (_, dir) -> dir.path.equals(requestedWorkspacePath, true) }
                    ) {
                        hostCandidates.single() to dev.remote.terminal.data.ProjectDirectory(
                            UUID.randomUUID().toString(),
                            requestedWorkspaceName ?: requestedWorkspacePath.substringAfterLast('/').ifBlank { requestedWorkspacePath },
                            requestedWorkspacePath
                        )
                    } else null
                    val resolvedDirectory = matchedDirectory ?: ephemeralDirectory
                    val targetHost = resolvedDirectory?.first
                    val effectiveDirectory = resolvedDirectory?.second
                    if (effectiveDirectory == null) {
                        val choices = directoryCandidates.map { (host, dir) -> "${host.name}/${dir.name}(${dir.path})" }
                        val hostLabel = hostCandidates.joinToString("、") { it.name }.ifBlank { "目标主机" }
                        val detail = if (choices.isEmpty()) "No configured workspaces on $hostLabel" else "Workspace is ambiguous or missing. Candidates: ${choices.joinToString(", ")}"
                        return@withContext failure(detail, "请指定唯一的主机和工作区名称或绝对路径。")
                    }
                    if (targetHost == null) return@withContext failure("Workspace host could not be resolved", "无法确定目标工作区所属主机。")

                    val availableAgents = dev.remote.terminal.data.hostAgents(targetHost, agents)
                    val targetAgent = when {
                        requestedAgentId != null -> availableAgents.firstOrNull { it.id == requestedAgentId }
                        requestedAgentName != null -> dev.remote.terminal.jarvis.intent.JarvisEntityResolver.resolveAgent(requestedAgentName, availableAgents)
                        else -> dev.remote.terminal.data.hostSelectedAgent(targetHost, availableAgents, store)
                    }
                    if ((requestedAgentId != null || requestedAgentName != null) && targetAgent == null) {
                        val options = availableAgents.joinToString("、") { "${it.name}(${it.command})" }
                        return@withContext failure("Developer not found or ambiguous. Available: $options", "目标主机上没有找到指定开发者。")
                    }
                    if (targetAgent == null) return@withContext failure("No developer configured for ${targetHost.name}", "目标主机没有配置可用开发者。")

                    val hadExisting = findOpenWorkspaceSessionIndex(sessions, targetHost.id, effectiveDirectory, targetAgent) >= 0
                    openTask(targetHost, effectiveDirectory, targetAgent, navigateToTerminal = focus)
                    val opened = sessions.getOrNull(findOpenWorkspaceSessionIndex(sessions, targetHost.id, effectiveDirectory, targetAgent))
                    if (opened == null) failure("Could not open developer session", "无法在目标工作区启动开发者。")
                    else Triple(opened, null, !hadExisting)
                }

                val target = resolution.first
                if (target == null) return@dispatch resolution.second
                    ?: dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "No task session resolved", "未能确定任务会话。")

                val connected = kotlinx.coroutines.withTimeoutOrNull(30_000L) {
                    while (true) {
                        val snapshot = withContext(kotlinx.coroutines.Dispatchers.Main) {
                            Triple(target.isSessionConnected, target.hostFingerprint != null, target.status)
                        }
                        if (snapshot.first) return@withTimeoutOrNull true
                        if (snapshot.second || snapshot.third.startsWith("远端终端已结束") || snapshot.third.startsWith("连接失败")) return@withTimeoutOrNull false
                        kotlinx.coroutines.delay(200L)
                    }
                    false
                } ?: false
                if (!connected) {
                    val pendingKey = withContext(kotlinx.coroutines.Dispatchers.Main) { target.hostFingerprint != null }
                    val payload = org.json.JSONObject().apply {
                        put("dispatched", false)
                        put("session_id", target.task.id)
                        put("host", target.task.host.name)
                        put("workspace", target.task.directory.name)
                        put("workspace_path", target.task.directory.path)
                        put("agent", target.task.agent.name)
                        put("pending_host_key", pendingKey)
                    }
                    return@dispatch dev.remote.terminal.jarvis.mcp.ToolOpResult(
                        false,
                        payload.toString(),
                        if (pendingKey) "目标主机需要确认 SSH 指纹，尚未派发任务。" else "开发者实例尚未连接，任务暂未派发。",
                        expectsFollowUp = true
                    )
                }

                val taskRevision = withContext(kotlinx.coroutines.Dispatchers.Main) { target.beginWorkspaceTask() }
                val sent = dispatchTextToSession(target, taskPrompt, pressEnter = true, sync = false)
                if (!sent.ok) {
                    return@dispatch dev.remote.terminal.jarvis.mcp.ToolOpResult(
                        false,
                        "Task dispatch failed: ${sent.detail.take(180)}",
                        sent.voiceSummary ?: "任务派发失败。"
                    )
                }
                val watch = JarvisWatchOverseer.startWatching(
                    selector = dev.remote.terminal.jarvis.mcp.SessionSelector(
                        sessionId = target.task.id,
                        workspaceName = target.task.directory.name,
                        agentName = target.task.agent.name
                    ),
                    afterRevision = taskRevision
                )
                val payload = org.json.JSONObject().apply {
                    put("dispatched", true)
                    put("is_watching", watch.first)
                    put("session_id", target.task.id)
                    put("host_id", target.task.host.id)
                    put("host", target.task.host.name)
                    put("workspace", target.task.directory.name)
                    put("workspace_path", target.task.directory.path)
                    put("agent_id", target.task.agent.id)
                    put("agent", target.task.agent.name)
                    put("opened_new_session", resolution.third)
                }
                dev.remote.terminal.jarvis.mcp.ToolOpResult(
                    true,
                    payload.toString(),
                    "已将任务派发给 ${target.task.agent.name}，工作区 ${target.task.directory.name}，会话 ID ${target.task.id}。${watch.second}",
                    expectsFollowUp = true
                )
            }

            dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.runCommandHandler = { selector, command, timeoutMs, workingDir, mode ->
                val resolved = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Main) {
                    val existing = resolveSessionMatch(selector)
                    if (existing != null) {
                        Triple(existing, existing.task.host, workingDir ?: existing.task.directory.path)
                    } else {
                        val wsQuery = selector.workspaceName ?: selector.query ?: selector.sessionId
                        val dirPair = resolveDirectoryAcrossHosts(selector.hostName, selector.hostName, selector.workspacePath, wsQuery)
                        Triple(null, dirPair?.first, workingDir ?: dirPair?.second?.path)
                    }
                }
                val session = resolved.first
                val host = resolved.second
                val targetDir = resolved.third
                if (session == null && (host == null || targetDir.isNullOrBlank())) {
                    val hint = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Main) { openSessionsHint() }
                    val errJson = org.json.JSONObject().apply {
                        put("ok", false)
                        put("exit_code", -1)
                        put("timed_out", false)
                        put("error", "Workspace/session not found. Open sessions: [$hint]")
                    }.toString()
                    dev.remote.terminal.jarvis.mcp.ToolOpResult(false, errJson, "未找到对应工作区，当前已打开：$hint。", expectsFollowUp = true)
                } else {
                    val wsLabel = session?.let { "${it.task.directory.name}（${it.task.agent.name}）" }
                        ?: "${targetDir?.substringAfterLast('/').orEmpty()}（${host?.name.orEmpty()}）"
                    val execRes = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
                        when {
                            mode == "pty" && session != null -> {
                                val ctrl = dev.remote.terminal.ssh.TerminalConnectionRegistry.get(session.task.id) ?: session.controller
                                ctrl.execInPtySync(command, timeoutMs, workingDir)
                            }
                            session != null -> {
                                val ctrl = dev.remote.terminal.ssh.TerminalConnectionRegistry.get(session.task.id) ?: session.controller
                                ctrl.execCommandSync(command, timeoutMs, workingDir)
                            }
                            else -> {
                                dev.remote.terminal.ssh.SshTerminalController.execOnHostSync(host!!, store, command, targetDir!!, timeoutMs)
                            }
                        }
                    }
                    formatExecResult(execRes, wsLabel)
                }
            }

            dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.runInWorkspaceHandler = { selector, text, pressEnter, agentName, sync, timeoutMs, mode, focus ->
                val resolved = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Main) {
                    val existing = resolveSessionMatch(selector)
                    if (existing != null) {
                        val idx = sessions.indexOf(existing)
                        if (focus && idx >= 0) {
                            activePage = idx
                            route = AppRoute.TERMINAL
                        }
                        existing to null
                    } else {
                        val wsQuery = selector.workspaceName ?: selector.query ?: selector.sessionId
                        val dirPair = resolveDirectoryAcrossHosts(selector.hostName, selector.hostName, selector.workspacePath, wsQuery)
                        val targetHost = dirPair?.first
                        val targetDir = dirPair?.second
                        val hostScopedAgents = targetHost?.let { dev.remote.terminal.data.hostAgents(it, agents) }.orEmpty()
                        val targetAgent = (if (agentName != null) {
                            dev.remote.terminal.jarvis.intent.JarvisEntityResolver.resolveAgent(agentName, hostScopedAgents)
                                ?: dev.remote.terminal.jarvis.intent.JarvisEntityResolver.resolveAgent(agentName, agents)
                        } else null) ?: targetHost?.let { dev.remote.terminal.data.hostSelectedAgent(it, hostScopedAgents, store) }
                            ?: agents.firstOrNull { it.id == selectedAgentId } ?: agents.firstOrNull()
                        if (targetHost != null && targetDir != null && targetAgent != null) {
                            openTask(targetHost, targetDir, targetAgent, navigateToTerminal = focus)
                            sessions.getOrNull(findOpenWorkspaceSessionIndex(sessions, targetHost.id, targetDir, targetAgent)) to null
                        } else {
                            null to openSessionsHint()
                        }
                    }
                }
                val target = resolved.first
                if (target != null) {
                    dispatchTextToSession(target, text, pressEnter, sync = sync, timeoutMs = timeoutMs, mode = mode)
                } else {
                    val hint = resolved.second ?: ""
                    dev.remote.terminal.jarvis.mcp.ToolOpResult(
                        false,
                        "Session/workspace not found. Open sessions: [$hint]",
                        "未找到匹配的工作区实例。当前已打开：$hint。"
                    )
                }
            }

            suspend fun resolveOrAttachShared(selector: dev.remote.terminal.jarvis.mcp.SessionSelector, waitMs: Long = 450L): TerminalSessionState? {
                resolveSessionMatch(selector)?.let { return it }
                if (!selector.hasAnyFilter()) return null
                val wsQuery = selector.workspacePath ?: selector.workspaceName ?: selector.query ?: selector.sessionId ?: selector.agentName
                val matches = startupShared.filter { (host, item) ->
                    val hostMatches = selector.hostName.isNullOrBlank() ||
                        host.id.equals(selector.hostName, true) || host.name.contains(selector.hostName, true)
                    val id = item.optString("id")
                    val directoryName = item.optString("directory_name")
                    val directoryPath = item.optString("directory_path")
                    val displayName = item.optString("display_name")
                    val agentName = item.optString("agent_name")
                    val queryMatches = wsQuery != null && listOf(id, directoryName, directoryPath, displayName, agentName)
                        .filter { it.isNotBlank() }
                        .any { candidate ->
                            candidate.equals(wsQuery, true) ||
                                candidate.contains(wsQuery, true) ||
                                (candidate == id && id.replace("-", "").startsWith(wsQuery.replace("-", ""), true))
                        }
                    hostMatches && queryMatches
                }
                val sharedMatch = matches.singleOrNull() ?: return null
                openSharedSession(sharedMatch.first, sharedMatch.second, activate = false)
                if (waitMs > 0) kotlinx.coroutines.delay(waitMs)
                return resolveSessionMatch(selector)
            }

            dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.focusTerminalHandler = { selector ->
                val target = resolveOrAttachShared(selector, waitMs = 650L)
                val index = if (target != null) sessions.indexOf(target) else -1
                if (target != null && index in sessions.indices) {
                    activePage = index
                    target.unread = false
                    route = AppRoute.TERMINAL
                    dev.remote.terminal.jarvis.mcp.ToolOpResult(
                        true,
                        "Attached and focused session ${target.task.id} (${target.task.displayName})",
                        "已接入并打开实例 ${sessionDisplayLabel(target.task)}（${target.task.host.name}）。"
                    )
                } else {
                    dev.remote.terminal.jarvis.mcp.ToolOpResult(
                        false,
                        "No unique local or shared session matched the selector. Open sessions: [${openSessionsHint()}]",
                        "没有找到唯一匹配的本地或远端实例。请提供更具体的实例名称或主机名。当前已打开：${openSessionsHint()}。"
                    )
                }
            }

            dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.closeTerminalHandler = close@{ selector ->
                var target = if (!selector.hasAnyFilter()) resolveSessionMatch(selector) else null
                var attachedForClose = false
                if (selector.hasAnyFilter()) {
                    val requestedId = selector.sessionId?.replace("-", "")?.lowercase()
                    val query = selector.workspaceName ?: selector.query
                    data class CloseCandidate(
                        val score: Int,
                        val name: String,
                        val host: HostProfile,
                        val session: TerminalSessionState? = null,
                        val shared: org.json.JSONObject? = null
                    )
                    fun score(host: HostProfile, sessionId: String, titles: List<String>, workspace: String,
                              path: String, agent: String, command: String): Int? {
                        if (!selector.hostName.isNullOrBlank() &&
                            !host.id.equals(selector.hostName, true) && !host.name.contains(selector.hostName, true)
                        ) return null
                        if (!selector.workspacePath.isNullOrBlank() && !path.equals(selector.workspacePath, true)) return null
                        if (!selector.agentName.isNullOrBlank() &&
                            !agent.contains(selector.agentName, true) && !command.contains(selector.agentName, true)
                        ) return null
                        val id = sessionId.replace("-", "").lowercase()
                        return when {
                            requestedId?.isBlank() == true -> null
                            requestedId != null && id == requestedId -> 130
                            requestedId != null && id.startsWith(requestedId) -> 120
                            requestedId != null -> null
                            query.isNullOrBlank() -> 50
                            titles.any { it.equals(query, true) } -> 100
                            workspace.equals(query, true) -> 90
                            titles.any { it.contains(query, true) } || workspace.contains(query, true) ||
                                path.contains(query, true) -> 60
                            else -> null
                        }
                    }
                    val local = sessions.mapIndexedNotNull { index, session ->
                        if (selector.sessionIndex != null && selector.sessionIndex != index) return@mapIndexedNotNull null
                        val task = session.task
                        val title = sessionDisplayLabel(task)
                        val rank = score(task.host, task.id, listOf(title, task.displayName), task.directory.name,
                            task.directory.path, task.agent.name, task.agent.command) ?: return@mapIndexedNotNull null
                        CloseCandidate(rank, title, task.host, session = session)
                    }
                    val localIds = sessions.map { it.task.id.replace("-", "").lowercase() }.toSet()
                    val shared = if (selector.sessionIndex != null) emptyList() else startupShared.mapNotNull { (host, item) ->
                        val id = item.optString("id")
                        if (id.isBlank() || id.replace("-", "").lowercase() in localIds) return@mapNotNull null
                        val workspace = item.optString("directory_name")
                        val title = item.optString("display_name").ifBlank { workspace }
                        val rank = score(host, id, listOf(title), workspace, item.optString("directory_path"),
                            item.optString("agent_name"), item.optString("agent_command")) ?: return@mapNotNull null
                        CloseCandidate(rank, title, host, shared = item)
                    }
                    val candidates = local + shared
                    val bestScore = candidates.maxOfOrNull { it.score }
                    val best = candidates.filter { it.score == bestScore }
                    if (best.size > 1) {
                        val names = best.joinToString("、") {
                            "${it.name}（${it.host.name}）"
                        }
                        return@close dev.remote.terminal.jarvis.mcp.ToolOpResult(
                            false,
                            "Ambiguous instance: $names",
                            "找到多个匹配实例：$names，请指定主机或实例 ID。"
                        )
                    }
                    val match = best.singleOrNull()
                    target = match?.session
                    val sharedItem = match?.shared
                    if (sharedItem != null) {
                        openSharedSession(match.host, sharedItem, activate = false)
                        val id = sharedItem.optString("id").replace("-", "")
                        target = sessions.firstOrNull { it.task.id.replace("-", "").equals(id, true) }
                        attachedForClose = target != null
                    }
                }
                if (target == null) {
                    return@close dev.remote.terminal.jarvis.mcp.ToolOpResult(
                        false,
                        "Session or shared instance not found",
                        "没有找到可关闭的本地或远端实例，请先核对实例名称。"
                    )
                }

                val connected = if (target!!.isSessionConnected) true else kotlinx.coroutines.withTimeoutOrNull(20_000L) {
                    while (true) {
                        val state = Triple(target!!.isSessionConnected, target!!.hostFingerprint != null, target!!.status)
                        if (state.first) return@withTimeoutOrNull true
                        if (state.second || state.third.startsWith("远端终端已结束") || state.third.startsWith("连接失败")) {
                            return@withTimeoutOrNull false
                        }
                        kotlinx.coroutines.delay(200L)
                    }
                    false
                } ?: false
                if (!connected) {
                    val pendingHostKey = target!!.hostFingerprint != null
                    if (attachedForClose && !pendingHostKey) {
                        closeSession(target!!, syncDeletion = false, terminateRemote = false)
                    }
                    val message = if (pendingHostKey) {
                        "实例需要先确认 SSH 主机指纹，尚未关闭。"
                    } else {
                        "未能连接到该实例，尚未关闭远端会话。"
                    }
                    return@close dev.remote.terminal.jarvis.mcp.ToolOpResult(false, message, message)
                }

                val label = sessionDisplayLabel(target!!.task)
                val id = target!!.task.id
                closeSession(target!!)
                dev.remote.terminal.jarvis.mcp.ToolOpResult(true, "Close requested for session $id", "已发起关闭实例 $label。")
            }

            dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.reconnectTerminalHandler = { selector ->
                val target = resolveSessionMatch(selector)
                if (target != null) {
                    target.controller.start()
                    val label = "${target.task.directory.name}（${target.task.agent.name}）"
                    dev.remote.terminal.jarvis.mcp.ToolOpResult(true, "Reconnecting ${target.task.id}", "已为工作区 $label 发起重连。")
                } else {
                    dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Session not found", "未找到需要重连的终端会话。")
                }
            }

            dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.renameTerminalHandler = { selector, newName ->
                val target = resolveSessionMatch(selector)
                if (target != null) {
                    renameTask(target, newName)
                    dev.remote.terminal.jarvis.mcp.ToolOpResult(true, "Renamed session to $newName", "已将终端标签重命名为 $newName。")
                } else {
                    dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Session not found", "未找到需要重命名的终端会话。")
                }
            }

            dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.scrollTerminalHandler = { selector, direction ->
                val target = resolveSessionMatch(selector)
                if (target != null) {
                    val ctrl = dev.remote.terminal.ssh.TerminalConnectionRegistry.get(target.task.id) ?: target.controller
                    when (direction) {
                        "up", "pageup" -> ctrl.scrollTmuxPage(up = true)
                        "down", "pagedown", "bottom" -> ctrl.scrollTmuxPage(up = false)
                        else -> ctrl.scrollTmuxPage(up = true)
                    }
                    dev.remote.terminal.jarvis.mcp.ToolOpResult(
                        true,
                        "Scrolled ${target.task.directory.name} $direction",
                        "已将 ${target.task.directory.name} 终端${if (direction == "up" || direction == "pageup") "向上" else "向下"}翻页。"
                    )
                } else {
                    dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Session not found", "未找到目标终端会话。")
                }
            }

            dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.confirmTerminalHandler = confirm@{ selector, approve ->
                val pendingFingerprint = if (!selector.hasAnyFilter()) sessions.firstOrNull { it.hostFingerprint != null } else null
                if (pendingFingerprint != null && pendingFingerprint.hostFingerprint != null) {
                    val fp = pendingFingerprint.hostFingerprint!!
                    val addr = pendingFingerprint.hostKeyAddress
                    val port = pendingFingerprint.hostKeyPort
                    if (approve) {
                        store.trustHostKey(addr, port, fp)
                        val trustedHost = pendingFingerprint.task.host.copy(syncFingerprint = fp)
                        saveHosts(hosts.map { if (it.id == trustedHost.id) trustedHost else it })
                        sessions.filter { it.hostKeyAddress == addr && it.hostKeyPort == port }.forEach {
                            it.task = it.task.copy(host = trustedHost)
                            it.resolveHostKey?.invoke(true)
                            it.hostFingerprint = null
                        }
                        return@confirm dev.remote.terminal.jarvis.mcp.ToolOpResult(true, "Trusted host key $addr:$port", "已信任主机并继续连接。")
                    } else {
                        sessions.filter { it.hostKeyAddress == addr && it.hostKeyPort == port }.forEach {
                            it.resolveHostKey?.invoke(false)
                            it.hostFingerprint = null
                        }
                        return@confirm dev.remote.terminal.jarvis.mcp.ToolOpResult(true, "Rejected host key $addr:$port", "已取消连接该主机。")
                    }
                }
                val pending = if (selector.hasAnyFilter()) emptyList() else sessions.filter { it.hostFingerprint == null && it.hasPendingConfirmation() }
                if (pending.size > 1) {
                    return@confirm dev.remote.terminal.jarvis.mcp.ToolOpResult(
                        false, "Multiple sessions are awaiting confirmation", "有多个实例等待确认，请指定实例名称。"
                    )
                }
                val target = pending.singleOrNull() ?: resolveSessionMatch(selector)
                if (target != null) {
                    val ctrl = dev.remote.terminal.ssh.TerminalConnectionRegistry.get(target.task.id) ?: target.controller
                    ctrl.send(if (approve) "\r" else "\u0003")
                    target.clearAttention()
                    val label = "${target.task.directory.name}（${target.task.agent.name}）"
                    dev.remote.terminal.jarvis.mcp.ToolOpResult(
                        true,
                        "Confirmed=$approve for ${target.task.id}",
                        "已在 $label ${if (approve) "确认继续执行" else "发送中止"}。"
                    )
                } else {
                    dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Session not found", "当前没有等待确认的工作区。")
                }
            }

            dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.sendTextHandler = { text, selector, pressEnter, sync, timeoutMs, mode ->
                val resolved = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Main) {
                    val existing = resolveSessionMatch(selector)
                    if (existing != null) {
                        existing to null
                    } else if (selector.hasAnyFilter()) {
                        // 在首页尚未进入某个任务时，尝试匹配首页共享/已同步进行中任务或工作区并在后台直接附加发送（不跳转页面）
                        val wsQuery = selector.workspacePath ?: selector.workspaceName ?: selector.query ?: selector.sessionId
                        val sharedMatch = startupShared.firstOrNull { (_, item) ->
                            val sid = item.optString("id")
                            val dName = item.optString("directory_name")
                            val dPath = item.optString("directory_path")
                            val disp = item.optString("display_name")
                            wsQuery != null && (
                                sid.equals(wsQuery, true) ||
                                    sid.replace("-", "").startsWith(wsQuery.replace("-", ""), true) ||
                                    dName.contains(wsQuery, true) ||
                                    dPath.contains(wsQuery, true) ||
                                    disp.contains(wsQuery, true)
                                )
                        }
                        if (sharedMatch != null) {
                            val (sHost, sItem) = sharedMatch
                            openSharedSession(sHost, sItem, activate = false)
                            resolveSessionMatch(selector) to null
                        } else {
                            null to openSessionsHint()
                        }
                    } else {
                        null to openSessionsHint()
                    }
                }
                val target = resolved.first
                if (target != null) {
                    dispatchTextToSession(target, text, pressEnter, sync = sync, timeoutMs = timeoutMs, mode = mode)
                } else {
                    val hint = resolved.second ?: ""
                    dev.remote.terminal.jarvis.mcp.ToolOpResult(
                        ok = false,
                        detail = "Target workspace/session not found. Open sessions: [$hint]. Use open_terminal or run_in_workspace if it needs to be opened.",
                        voiceSummary = if (sessions.isEmpty()) "当前没有打开的工作区终端，请先打开终端。" else "未找到对应工作区会话，当前已打开：$hint。"
                    )
                }
            }

            dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.sendKeysHandler = { keys, selector, sync, waitMs ->
                val target = resolveOrAttachShared(selector)
                val ctrl = target?.let { dev.remote.terminal.ssh.TerminalConnectionRegistry.get(it.task.id) ?: it.controller }
                if (target != null && ctrl != null) {
                    val sentSeqs = mutableListOf<String>()
                    withContext(Dispatchers.IO) {
                        keys.forEachIndexed { idx, keyName ->
                            val seq = dev.remote.terminal.jarvis.mcp.McpKeyMap.resolveKey(keyName) ?: keyName
                            ctrl.send(seq)
                            sentSeqs.add(keyName)
                            if (idx + 1 < keys.size) kotlinx.coroutines.delay(70L)
                        }
                    }
                    target.clearAttention()
                    val payload = org.json.JSONObject().apply {
                        put("session_id", target.task.id)
                        put("workspace", target.task.directory.name)
                        put("keys", org.json.JSONArray(sentSeqs))
                        if (sync) {
                            withContext(Dispatchers.IO) {
                                kotlinx.coroutines.delay(waitMs.coerceIn(100L, 10_000L))
                            }
                            val tail = target.buffer.visibleTextTail(30)
                                .lines()
                                .filter { it.isNotBlank() }
                                .takeLast(30)
                                .joinToString("\n")
                            put("screen_tail", tail)
                        }
                    }
                    dev.remote.terminal.jarvis.mcp.ToolOpResult(
                        ok = true,
                        detail = payload.toString(),
                        voiceSummary = "已向 ${target.task.directory.name} 发送按键 $keys。",
                        expectsFollowUp = sync
                    )
                } else {
                    dev.remote.terminal.jarvis.mcp.ToolOpResult(
                        ok = false,
                        detail = "Target session not found. Open sessions: [${openSessionsHint()}]",
                        voiceSummary = "未找到目标终端会话，按键发送失败。"
                    )
                }
            }

            dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.readScreenHandler = { selector, lines ->
                val target = resolveOrAttachShared(selector, waitMs = 550L)
                if (target == null) {
                    false to "未找到对应工作区会话。当前已打开：[${openSessionsHint()}]"
                } else {
                    val full = target.buffer.visibleTextTail(lines.coerceIn(1, 100))
                    val lineList = full.lines().filter { it.isNotBlank() }
                    true to lineList.takeLast(lines.coerceIn(1, 100)).joinToString("\n").ifBlank { "终端屏幕当前无输出" }
                }
            }

            dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.watchSnapshotHandler = { selector, attach ->
                val id = selector.sessionId?.replace("-", "")
                val target = if (attach) {
                    resolveOrAttachShared(if (id == null) selector else selector.copy(
                        sessionIndex = null, workspaceName = null, workspacePath = null, query = null, agentName = null
                    ), waitMs = 550L)
                } else {
                    sessions.firstOrNull { it.task.id.replace("-", "").equals(id, true) }
                }
                target?.let { session ->
                    dev.remote.terminal.jarvis.mcp.WatchSessionSnapshot(
                        sessionId = session.task.id,
                        workspace = session.task.directory.name,
                        agent = session.task.agent.name,
                        taskStatus = session.sampleWorkspaceTask(),
                        terminalEnded = session.status.startsWith("远端终端已结束"),
                        autoEnterPending = session.autoEnterDeadline?.let { it >= android.os.SystemClock.elapsedRealtime() } == true,
                        pendingHostKey = session.hostFingerprint != null
                    )
                }
            }

            dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.setViewModeHandler = { tiled ->
                tiledMode = tiled
                store.saveTiledMode(tiled)
                true
            }

            dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.autoConfirmHandler = { enabled, delaySeconds ->
                val nextEnabled = enabled ?: autoEnterEnabled
                val nextDelay = (delaySeconds ?: autoEnterDelaySeconds).coerceIn(1, 30)
                autoEnterEnabled = nextEnabled
                autoEnterDelaySeconds = nextDelay
                store.saveAutoEnterEnabled(nextEnabled)
                store.saveAutoEnterDelaySeconds(nextDelay)
                AutoConfirmEngine.globalEnabled = nextEnabled
                AutoConfirmEngine.globalDelaySeconds = nextDelay
                dev.remote.terminal.jarvis.mcp.ToolOpResult(
                    true,
                    "Auto-confirm enabled=$nextEnabled delay=${nextDelay}s",
                    "已${if (nextEnabled) "开启" else "关闭"}自动确认，延迟 ${nextDelay} 秒。"
                )
            }

            dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.triggerSyncHandler = {
                val host = hosts.firstOrNull { it.id == selectedHostId }
                if (host != null) {
                    refreshShared(host)
                }
            }

            dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.publicKeyProvider = {
                store.sshPublicKey()
            }

            dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.addWorkspaceHandler = { path, name, hostId, hostName ->
                val host = resolveHostBy(hostId, hostName)
                if (host != null) {
                    val newDir = ProjectDirectory(java.util.UUID.randomUUID().toString(), name, path)
                    val updatedHost = host.copy(directories = host.directories + newDir)
                    saveHosts(hosts.map { if (it.id == host.id) updatedHost else it })
                    true
                } else false
            }

            dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.deleteWorkspaceHandler = { path, hostId, hostName ->
                val host = resolveHostBy(hostId, hostName)
                if (host != null) {
                    val updatedHost = host.copy(directories = host.directories.filterNot { it.path == path || it.name.equals(path, true) })
                    saveHosts(hosts.map { if (it.id == host.id) updatedHost else it })
                    true
                } else false
            }

            dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.vibrateHandler = { _ ->
                alertConfirmation(appContext)
            }

            dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.deviceStateProvider = {
                val batteryManager = appContext.getSystemService(Context.BATTERY_SERVICE) as? android.os.BatteryManager
                val battery = batteryManager?.getIntProperty(android.os.BatteryManager.BATTERY_PROPERTY_CAPACITY) ?: -1
                val isCharging = batteryManager?.isCharging == true
                org.json.JSONObject().apply {
                    put("battery_level", battery)
                    put("is_charging", isCharging)
                    put("sessions_count", sessions.size)
                    put("tiled_mode", tiledMode)
                }
            }

            dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.navigateScreenHandler = { screen ->
                val nextRoute = AppRoute.entries.firstOrNull {
                    it.name.equals(screen, true) && (it != AppRoute.TERMINAL || sessions.isNotEmpty())
                }
                if (nextRoute != null) {
                    focusManager.clearFocus()
                    keyboard?.hide()
                    route = nextRoute
                    true
                } else false
            }

            dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.taskStatusHandler = { selector, lines ->
                fun buildSessionJson(idx: Int, s: TerminalSessionState): org.json.JSONObject {
                    val tail = s.buffer.visibleTextTail(lines)
                        .lines()
                        .filter { it.isNotBlank() }
                        .takeLast(lines)
                        .joinToString("\n")
                    return org.json.JSONObject().apply {
                        put("index", idx)
                        put("id", s.task.id)
                        put("title", sessionDisplayLabel(s.task))
                        put("workspace", s.task.directory.name)
                        put("path", s.task.directory.path)
                        put("host", s.task.host.name)
                        put("agent", s.task.agent.name)
                        put("agent_command", s.task.agent.command)
                        put("status", s.status)
                        val taskStatus = s.sampleWorkspaceTask()
                        put("task_phase", taskStatus.phase.name.lowercase())
                        put("task_summary", taskStatus.phase.summary)
                        put("connected", s.isSessionConnected)
                        put("is_streaming", s.isStreaming)
                        put("needs_action", s.hasPendingConfirmation())
                        put("auto_enter_pending", s.autoEnterDeadline != null)
                        put("minimized", s.isMinimized)
                        put("pending_host_key", s.hostFingerprint != null)
                        quotaKey(s.task.host, s.task.agent.command)?.let { key ->
                            quotas[key]?.let { qList ->
                                put("quotas", org.json.JSONArray().apply {
                                    qList.forEach { q ->
                                        put(org.json.JSONObject().put("minutes", q.minutes).put("remaining_percent", q.remainingPercent))
                                    }
                                })
                            }
                        }
                        if (tail.isNotBlank()) put("screen_tail", tail)
                    }
                }

                if (!selector.hasAnyFilter()) {
                    val attachedIds = sessions.map { it.task.id.replace("-", "") }.toSet()
                    val tasksArr = org.json.JSONArray().apply {
                        sessions.forEachIndexed { idx, s -> put(buildSessionJson(idx, s)) }
                    }
                    val sharedArr = org.json.JSONArray().apply {
                        startupShared.forEach { (h, item) ->
                            val sid = item.optString("id")
                            if (sid.replace("-", "") !in attachedIds) {
                                put(org.json.JSONObject().apply {
                                    put("id", sid)
                                    put("host", h.name)
                                put("host_id", h.id)
                                put("title", item.optString("display_name").ifBlank { item.optString("directory_name") })
                                put("display_name", item.optString("display_name"))
                                    put("workspace", item.optString("directory_name"))
                                    put("path", item.optString("directory_path"))
                                    put("agent", item.optString("agent_name"))
                                    put("status", item.optString("status"))
                                })
                            }
                        }
                    }
                    val root = org.json.JSONObject().apply {
                        put("current_screen", route.name.lowercase())
                        put("sessions", tasksArr)
                        put("shared_tasks", sharedArr)
                    }
                    dev.remote.terminal.jarvis.mcp.ToolOpResult(
                        ok = true,
                        detail = root.toString(),
                        voiceSummary = dev.remote.terminal.jarvis.mcp.workspaceStatusSummary(tasksArr, sharedArr),
                        expectsFollowUp = true
                    )
                } else {
                    val target = resolveOrAttachShared(selector, waitMs = 500L)
                    if (target == null) {
                        dev.remote.terminal.jarvis.mcp.ToolOpResult(
                            ok = false,
                            detail = "Target task not found. Open sessions: [${openSessionsHint()}]",
                            voiceSummary = "未找到对应进行中任务。"
                        )
                    } else {
                        val idx = sessions.indexOf(target)
                        val info = buildSessionJson(idx, target)
                        dev.remote.terminal.jarvis.mcp.ToolOpResult(
                            ok = true,
                            detail = info.toString(),
                            voiceSummary = dev.remote.terminal.jarvis.mcp.workspaceStatusPhrase(info) + "。",
                            expectsFollowUp = true
                        )
                    }
                }
            }

            dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.manageHostHandler = { action, args ->
                val hostId = args.optString("host_id", "").trim().takeIf { it.isNotBlank() }
                val name = args.optString("name", "").trim()
                fun matchHost(): HostProfile? = when {
                    hostId != null -> hosts.firstOrNull { it.id == hostId || it.name.equals(hostId, true) }
                    name.isNotBlank() -> hosts.firstOrNull { it.name.equals(name, true) || it.name.contains(name, true) }
                    else -> hosts.firstOrNull { it.id == selectedHostId }
                }

                when (action) {
                    "add" -> {
                        val lanAddr = args.optString("lan_address", "").trim()
                        val extAddr = args.optString("external_address", "").trim()
                        val primaryAddr = extAddr.ifBlank { lanAddr }
                        if (primaryAddr.isBlank()) {
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Missing lan_address or external_address", "添加主机需要提供内网或外网地址。")
                        } else {
                            val lanPort = args.optInt("lan_port", 22).coerceIn(1, 65535)
                            val extPort = args.optInt("external_port", 22).coerceIn(1, 65535)
                            val username = args.optString("username", "").trim().ifBlank { store.loadSyncUsername().ifBlank { "root" } }
                            val password = args.optString("password", "")
                            val icon = args.optString("icon", "⌘").ifBlank { "⌘" }
                            val newId = java.util.UUID.randomUUID().toString()
                            val newHost = HostProfile(
                                id = newId,
                                name = name.ifBlank { primaryAddr },
                                address = primaryAddr,
                                port = if (extAddr.isNotBlank()) extPort else lanPort,
                                username = username,
                                password = password,
                                icon = icon,
                                lanAddress = lanAddr,
                                externalAddress = extAddr,
                                legacyAddress = primaryAddr,
                                lanPort = lanPort,
                                externalPort = extPort,
                            )
                            saveHosts(hosts + newHost)
                            dirtyHostProfiles.add(newHost.id)
                            store.saveDirtyHostProfiles(dirtyHostProfiles)
                            syncHostProfile(newHost)
                            if (selectedHostId.isBlank()) selectHost(newHost)
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(
                                true,
                                org.json.JSONObject().put("id", newHost.id).put("name", newHost.name).toString(),
                                "已添加主机 ${newHost.name}。"
                            )
                        }
                    }
                    "update" -> {
                        val target = matchHost()
                        if (target == null) {
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Host not found", "未找到要修改的主机。")
                        } else {
                            val lanAddr = if (args.has("lan_address")) args.optString("lan_address", "").trim() else target.lanAddress
                            val extAddr = if (args.has("external_address")) args.optString("external_address", "").trim() else target.externalAddress
                            val lanPort = if (args.has("lan_port")) args.optInt("lan_port", target.lanPort).coerceIn(1, 65535) else target.lanPort
                            val extPort = if (args.has("external_port")) args.optInt("external_port", target.externalPort).coerceIn(1, 65535) else target.externalPort
                            val nextName = if (args.has("name") && name.isNotBlank()) name else target.name
                            val nextUser = args.optString("username", "").trim().ifBlank { target.username }
                            val nextPass = args.optString("password", "").ifBlank { target.password }
                            val nextIcon = args.optString("icon", "").ifBlank { target.icon }
                            val primaryAddr = extAddr.ifBlank { lanAddr }.ifBlank { target.address }
                            val updated = target.copy(
                                name = nextName,
                                address = primaryAddr,
                                port = if (extAddr.isNotBlank()) extPort else lanPort,
                                username = nextUser,
                                password = nextPass,
                                icon = nextIcon,
                                lanAddress = lanAddr,
                                externalAddress = extAddr,
                                legacyAddress = primaryAddr,
                                lanPort = lanPort,
                                externalPort = extPort,
                            )
                            HostRouteResolver.invalidate(updated.id)
                            saveHosts(hosts.map { if (it.id == updated.id) updated else it })
                            sessions.forEach { s -> if (s.task.host.id == updated.id) s.task = s.task.copy(host = updated) }
                            dirtyHostProfiles.add(updated.id)
                            store.saveDirtyHostProfiles(dirtyHostProfiles)
                            syncHostProfile(updated)
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(true, "Updated host ${updated.name}", "已更新主机 ${updated.name}。")
                        }
                    }
                    "delete" -> {
                        val target = matchHost()
                        if (target == null) {
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Host not found", "未找到要删除的主机。")
                        } else {
                            dirtyHostProfiles.remove(target.id)
                            store.saveDirtyHostProfiles(dirtyHostProfiles)
                            store.removeHostPassword(target.id)
                            saveHosts(hosts.filterNot { it.id == target.id })
                            if (!offlineMode && syncUrl.isNotBlank() && syncToken.isNotBlank()) {
                                scope.launch { runCatching { withContext(SyncClient.dispatcher) { SyncClient.deleteHostProfile(target.id) } } }
                            }
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(true, "Deleted host ${target.name}", "已删除主机 ${target.name}。")
                        }
                    }
                    "select" -> {
                        val target = matchHost()
                        if (target == null) {
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Host not found", "未找到主机。")
                        } else {
                            selectHost(target)
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(true, "Selected host ${target.name}", "已选中主机 ${target.name}。")
                        }
                    }
                    "probe" -> {
                        val target = matchHost()
                        if (target == null) {
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Host not found", "未找到主机。")
                        } else {
                            val chosen = HostRouteResolver.resolveHostRoute(target, force = true)
                            val (lanOk, extOk) = withContext(Dispatchers.IO) {
                                val l = if (target.lanAddress.isNotBlank()) HostRouteResolver.isPortReachable(target.lanAddress.trim(), target.lanPort, 1500) else false
                                val e = if (target.externalAddress.isNotBlank()) HostRouteResolver.isPortReachable(target.externalAddress.trim(), target.externalPort, 2000) else false
                                l to e
                            }
                            val info = org.json.JSONObject().apply {
                                put("host", target.name)
                                put("selected_address", chosen.address)
                                put("selected_port", chosen.port)
                                put("is_lan", chosen.isLan)
                                put("reachable", chosen.reachable)
                                put("lan_reachable", lanOk)
                                put("external_reachable", extOk)
                            }
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(
                                true,
                                info.toString(),
                                if (chosen.reachable) "主机 ${target.name} 可达（${chosen.address}:${chosen.port}）。" else "主机 ${target.name} 当前不可达。",
                                expectsFollowUp = true
                            )
                        }
                    }
                    "move" -> {
                        val target = matchHost()
                        val toIdx = args.optInt("to_index", -1)
                        val fromIdx = if (target != null) hosts.indexOfFirst { it.id == target.id } else -1
                        if (target == null || fromIdx < 0 || toIdx !in hosts.indices) {
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Invalid host or to_index", "无法移动主机顺序。")
                        } else {
                            val reordered = hosts.toMutableList().apply { add(toIdx, removeAt(fromIdx)) }
                            saveHosts(reordered)
                            dirtyHostProfiles.add(target.id)
                            store.saveDirtyHostProfiles(dirtyHostProfiles)
                            syncHostProfile(target)
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(true, "Moved host ${target.name} to index $toIdx", "已将主机 ${target.name} 移至第 ${toIdx + 1} 位。")
                        }
                    }
                    else -> dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Unknown host action: $action", "不支持的主机操作。")
                }
            }

            dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.manageAgentHandler = { action, args ->
                val agentId = args.optString("agent_id", "").trim().takeIf { it.isNotBlank() }
                val name = args.optString("name", "").trim()
                val cmd = args.optString("command", "").trim()
                val icon = args.optString("icon", "✳").ifBlank { "✳" }
                val activeList = currentAgents
                fun matchAgent(): AgentPreset? = when {
                    agentId != null -> activeList.firstOrNull { it.id == agentId }
                    name.isNotBlank() -> activeList.firstOrNull { it.name.equals(name, true) || it.name.contains(name, true) || it.command.equals(name, true) }
                    cmd.isNotBlank() -> activeList.firstOrNull { it.command.equals(cmd, true) || it.command.contains(cmd, true) }
                    else -> activeList.firstOrNull { it.id == selectedAgentId }
                }

                when (action) {
                    "select" -> {
                        val target = matchAgent()
                        if (target == null) {
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Agent not found", "未找到对应 AI 开发者。")
                        } else {
                            selectAgent(target)
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(true, "Selected agent ${target.name}", "已切换开发者为 ${target.name}。")
                        }
                    }
                    "add" -> {
                        if (name.isBlank() && cmd.isBlank()) {
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Missing name or command", "添加开发者需要名称或启动命令。")
                        } else {
                            val newAgent = AgentPreset(
                                id = java.util.UUID.randomUUID().toString(),
                                name = name.ifBlank { cmd },
                                command = cmd.ifBlank { name },
                                icon = icon
                            )
                            val updated = agents.toList() + newAgent
                            replaceAgents(updated)
                            selectedHost?.let { syncAgentList(it, hostAgents(it, updated)) }
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(true, "Added agent ${newAgent.name}", "已添加开发者 ${newAgent.name}。")
                        }
                    }
                    "update" -> {
                        val target = matchAgent()
                        if (target == null) {
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Agent not found", "未找到要修改的开发者。")
                        } else {
                            val nextAgent = target.copy(
                                name = name.ifBlank { target.name },
                                command = cmd.ifBlank { target.command },
                                icon = if (args.has("icon")) icon else target.icon
                            )
                            val updated = agents.map { if (it.id == target.id) nextAgent else it }
                            replaceAgents(updated)
                            selectedHost?.let { syncAgentList(it, hostAgents(it, updated)) }
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(true, "Updated agent ${nextAgent.name}", "已更新开发者 ${nextAgent.name}。")
                        }
                    }
                    "delete" -> {
                        val target = matchAgent()
                        if (target == null) {
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Agent not found", "未找到要删除的开发者。")
                        } else {
                            val updated = agents.filterNot { it.id == target.id }
                            replaceAgents(updated)
                            selectedHost?.let { syncAgentList(it, hostAgents(it, updated)) }
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(true, "Deleted agent ${target.name}", "已删除开发者 ${target.name}。")
                        }
                    }
                    "move" -> {
                        val target = matchAgent()
                        val toIdx = args.optInt("to_index", -1)
                        val fromIdx = if (target != null) agents.indexOfFirst { it.id == target.id } else -1
                        if (target == null || fromIdx < 0 || toIdx !in agents.indices) {
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Invalid agent or to_index", "无法调整开发者排序。")
                        } else {
                            val updated = agents.toMutableList().apply { add(toIdx, removeAt(fromIdx)) }
                            replaceAgents(updated)
                            selectedHost?.let { syncAgentList(it, hostAgents(it, updated)) }
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(true, "Moved agent ${target.name} to $toIdx", "已将开发者 ${target.name} 移至第 ${toIdx + 1} 位。")
                        }
                    }
                    else -> dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Unknown agent action: $action", "不支持的开发者操作。")
                }
            }

            dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.manageWorkspaceHandler = { action, args ->
                val hostId = args.optString("host_id", "").trim().takeIf { it.isNotBlank() }
                val hostName = args.optString("host_name", "").trim().takeIf { it.isNotBlank() }
                val host = resolveHostBy(hostId, hostName)
                val path = args.optString("path", "").trim()
                val newPath = args.optString("new_path", "").trim()
                val name = args.optString("name", "").trim()
                val icon = args.optString("icon", "").trim()
                if (host == null) {
                    dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "No host found", "未找到对应主机。")
                } else when (action) {
                    "list_remote" -> {
                        runCatching {
                            val listing = withContext(Dispatchers.IO) {
                                dev.remote.terminal.ssh.RemoteDirectoryBrowser.listDirectories(host, store, path.ifBlank { "~" })
                            }
                            val payload = org.json.JSONObject().apply {
                                put("host", host.name)
                                put("path", listing.path)
                                put("directories", org.json.JSONArray().apply {
                                    listing.directories.forEach { d ->
                                        put(org.json.JSONObject().put("name", d.name).put("path", d.path))
                                    }
                                })
                            }
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(
                                true,
                                payload.toString(),
                                "在 ${listing.path} 找到 ${listing.directories.size} 个子目录。",
                                expectsFollowUp = true
                            )
                        }.getOrElse { err ->
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(
                                false,
                                "Remote directory listing failed: ${err.message}",
                                "浏览远端目录失败：${err.message ?: "连接异常"}。"
                            )
                        }
                    }
                    "add" -> {
                        if (path.isBlank()) {
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Missing path", "添加工作区需要指定目录路径。")
                        } else {
                            val dirName = name.ifBlank { path.trimEnd('/').substringAfterLast('/').ifBlank { path } }
                            val newDir = ProjectDirectory(java.util.UUID.randomUUID().toString(), dirName, path, icon.ifBlank { "📁" })
                            val updatedDirs = host.directories + newDir
                            val updatedHost = host.copy(directories = updatedDirs)
                            saveHosts(hosts.map { if (it.id == host.id) updatedHost else it })
                            syncWorkspaceList(updatedHost, updatedDirs)
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(true, "Added workspace ${newDir.name} (${newDir.path})", "已为 ${host.name} 添加工作区 ${newDir.name}。")
                        }
                    }
                    "update" -> {
                        val targetIdx = host.directories.indexOfFirst {
                            (path.isNotBlank() && (it.path == path || it.name.equals(path, true))) ||
                                (name.isNotBlank() && it.name.equals(name, true))
                        }
                        if (targetIdx < 0) {
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Workspace not found on ${host.name}", "未找到要修改的工作区目录。")
                        } else {
                            val cur = host.directories[targetIdx]
                            val nextDir = cur.copy(
                                name = name.ifBlank { cur.name },
                                path = newPath.ifBlank { cur.path },
                                icon = icon.ifBlank { cur.icon }
                            )
                            val updatedDirs = host.directories.toMutableList().apply { this[targetIdx] = nextDir }
                            val updatedHost = host.copy(directories = updatedDirs)
                            saveHosts(hosts.map { if (it.id == host.id) updatedHost else it })
                            syncWorkspaceList(updatedHost, updatedDirs)
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(true, "Updated workspace ${nextDir.name}", "已更新工作区 ${nextDir.name}。")
                        }
                    }
                    "delete" -> {
                        val updatedDirs = host.directories.filterNot {
                            (path.isNotBlank() && (it.path == path || it.name.equals(path, true))) ||
                                (name.isNotBlank() && it.name.equals(name, true))
                        }
                        if (updatedDirs.size == host.directories.size) {
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Workspace not found on ${host.name}", "未找到要删除的工作区目录。")
                        } else {
                            val updatedHost = host.copy(directories = updatedDirs)
                            saveHosts(hosts.map { if (it.id == host.id) updatedHost else it })
                            syncWorkspaceList(updatedHost, updatedDirs)
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(true, "Deleted workspace", "已删除工作区目录。")
                        }
                    }
                    "move" -> {
                        val fromIdx = host.directories.indexOfFirst {
                            (path.isNotBlank() && (it.path == path || it.name.equals(path, true))) ||
                                (name.isNotBlank() && it.name.equals(name, true))
                        }
                        val toIdx = args.optInt("to_index", -1)
                        if (fromIdx < 0 || toIdx !in host.directories.indices) {
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Invalid workspace or to_index", "无法调整工作区排序。")
                        } else {
                            moveDirectory(host, fromIdx, toIdx - fromIdx)
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(true, "Moved workspace to index $toIdx", "已调整工作区排序。")
                        }
                    }
                    else -> dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Unknown workspace action: $action", "不支持的工作区操作。")
                }
            }

            dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.manageRemoteFilesHandler = fileAction@{ action, args ->
                val hostId = args.optString("host_id", "").trim().takeIf { it.isNotBlank() }
                val hostName = args.optString("host_name", "").trim().takeIf { it.isNotBlank() }
                val host = resolveHostBy(hostId, hostName)
                    ?: return@fileAction dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "No SSH host found", "没有可用的 SSH 主机。")
                val path = args.optString("path", "").trim()
                try {
                    when (action) {
                        "list" -> {
                            val listing = withContext(Dispatchers.IO) {
                                RemoteDirectoryBrowser.listEntries(host, store, path.ifBlank { "~" })
                            }
                            val filter = args.optString("name_filter", "").trim()
                            val matches = listing.entries.filter { filter.isBlank() || it.name.contains(filter, ignoreCase = true) }
                            val payload = org.json.JSONObject().apply {
                                put("host", host.name)
                                put("directory", listing.path)
                                put("count", matches.size)
                                put("entries", org.json.JSONArray().apply {
                                    matches.take(200).forEach { entry ->
                                        put(org.json.JSONObject().apply {
                                            put("name", entry.name)
                                            put("path", entry.path)
                                            put("type", if (entry.isDirectory) "directory" else "file")
                                            put("size_bytes", entry.size)
                                        })
                                    }
                                })
                            }
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(
                                true,
                                payload.toString(),
                                "${listing.path} 下找到 ${matches.size} 项${if (filter.isNotBlank()) "匹配 $filter" else ""}，已列出名称和路径；可以告诉我需要下载的绝对路径。",
                                expectsFollowUp = true,
                            )
                        }
                        "download", "share" -> {
                            if (!path.startsWith("/")) {
                                return@fileAction dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Remote file path must be absolute", "请提供主机上的文件绝对路径。")
                            }
                            val recipient = if (action == "share") args.optString("recipient", "").trim() else ""
                            if (action == "share" && recipient.isBlank()) {
                                return@fileAction dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Missing recipient", "请先告诉我这份文件准备发给哪位微信好友。")
                            }
                            val remoteFile = withContext(Dispatchers.IO) { RemoteDirectoryBrowser.statEntry(host, store, path) }
                            if (remoteFile.isDirectory) {
                                return@fileAction dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Remote path is a directory", "这个路径是目录，请先列出目录并指定一个文件。")
                            }
                            val saved = downloadRemoteFileToPhone(appContext, host, store, remoteFile)
                            val previewMime = previewMimeType(saved.displayName, remoteFile.size)
                            val json = org.json.JSONObject().apply {
                                put("host", host.name)
                                put("remote_path", remoteFile.path)
                                put("local_path", saved.absolutePath)
                                put("display_name", saved.displayName)
                                put("size_bytes", remoteFile.size)
                                put("preview_available", previewMime != null)
                            }
                            if (action == "share") {
                                withContext(Dispatchers.Main.immediate) {
                                    openWechatShare(appContext, fileUri = saved.uri, mimeType = previewMime
                                        ?: android.webkit.MimeTypeMap.getSingleton().getMimeTypeFromExtension(saved.displayName.substringAfterLast('.', "").lowercase())
                                        ?: "application/octet-stream", recipient = recipient)
                                }
                                dev.remote.terminal.jarvis.mcp.ToolOpResult(
                                    true,
                                    json.put("wechat_share", "handoff_opened").toString(),
                                    "文件已完整下载到手机 ${saved.absolutePath}，并已打开微信分享界面。请核对并选择 $recipient 的会话后点击发送；当前入口只能用好友称呼提示，无法凭昵称定位微信联系人。",
                                )
                            } else {
                                if (previewMime != null) {
                                    val previewCopy = cacheDownloadedFileForPreview(appContext, saved)
                                    withContext(Dispatchers.Main.immediate) {
                                        previewingFile?.file?.delete()
                                        previewingFile = DownloadPreviewFile(previewCopy, previewMime, saved.displayName, saved.uri, saved.absolutePath)
                                    }
                                }
                                dev.remote.terminal.jarvis.mcp.ToolOpResult(
                                    true,
                                    json.toString(),
                                    "已从 ${host.name} 下载 ${saved.displayName} 到手机，路径是 ${saved.absolutePath}。${if (previewMime != null) "我已经在应用内打开预览。" else "此文件类型不支持内置预览。"}",
                                )
                            }
                        }
                        else -> dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Unknown action: $action", "文件操作仅支持列出目录、下载或分享到微信。")
                    }
                } catch (error: Exception) {
                    dev.remote.terminal.jarvis.mcp.ToolOpResult(
                        false,
                        "Remote file operation failed: ${error.message}",
                        when (error) {
                            is HostKeyApprovalRequiredException -> "这台主机的 SSH 指纹尚未确认，请先在主机页确认指纹后再试。"
                            else -> "主机文件操作失败：${error.message ?: "连接异常"}。"
                        },
                    )
                }
            }

            dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.sendWechatMessageHandler = { args ->
                val text = args.optString("text", "").trim()
                val recipient = args.optString("recipient", "").trim()
                when {
                    text.isBlank() -> dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Missing text", "请告诉我想发送的文字内容。")
                    recipient.isBlank() -> dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Missing recipient", "请告诉我这条消息准备发给哪位微信好友。")
                    else -> runCatching {
                        withContext(Dispatchers.Main.immediate) {
                            openWechatShare(appContext, text = text, recipient = recipient)
                        }
                        dev.remote.terminal.jarvis.mcp.ToolOpResult(
                            true,
                            "WeChat share composer opened for recipient hint '$recipient'; user confirmation is required.",
                            "已打开微信并预填消息，目标提示是 $recipient。请在微信里核对并选择该好友后点发送；当前入口无法凭昵称直接定位联系人。",
                        )
                    }.getOrElse { error ->
                        dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Unable to open WeChat share: ${error.message}", "无法打开微信分享界面：${error.message ?: "请确认已安装微信"}。")
                    }
                }
            }

            dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.manageLogsHandler = { action, args ->
                if (!offlineMode && syncUrl.isNotBlank() && syncToken.isNotBlank()) {
                    runCatching { syncOperationLogs() }
                }
                val sessionId = args.optString("session_id", "").trim()
                val query = args.optString("query", "").trim()
                val limit = args.optInt("limit", 15).coerceIn(1, 50)
                when (action) {
                    "list" -> {
                        val filtered = operationLogs.filter { entry ->
                            if (query.isBlank() && sessionId.isBlank()) true
                            else (sessionId.isNotBlank() && (entry.sessionId.equals(sessionId, true) || entry.sessionId.replace("-", "").startsWith(sessionId.replace("-", ""), true))) ||
                                (query.isNotBlank() && (
                                    entry.sessionName.contains(query, true) ||
                                        entry.directoryName.contains(query, true) ||
                                        entry.directoryPath.contains(query, true) ||
                                        entry.hostName.contains(query, true) ||
                                        entry.agentName.contains(query, true)
                                    ))
                        }.take(limit)
                        val arr = org.json.JSONArray().apply {
                            filtered.forEach { e ->
                                put(org.json.JSONObject().apply {
                                    put("id", e.id)
                                    put("session_id", e.sessionId)
                                    put("session_name", e.sessionName)
                                    put("host", e.hostName)
                                    put("workspace", e.directoryName)
                                    put("path", e.directoryPath)
                                    put("agent", e.agentName)
                                    put("agent_command", e.agentCommand)
                                    put("updated_at", e.updatedAt)
                                })
                            }
                        }
                        dev.remote.terminal.jarvis.mcp.ToolOpResult(
                            true,
                            arr.toString(),
                            "共检索到 ${filtered.size} 条历史操作日志。",
                            expectsFollowUp = true
                        )
                    }
                    "restore" -> {
                        val target = operationLogs.firstOrNull { e ->
                            (sessionId.isNotBlank() && (e.sessionId.equals(sessionId, true) || e.id == sessionId || e.sessionId.replace("-", "").startsWith(sessionId.replace("-", ""), true))) ||
                                (query.isNotBlank() && (
                                    e.sessionName.contains(query, true) ||
                                        e.directoryName.contains(query, true) ||
                                        e.directoryPath.contains(query, true) ||
                                        e.agentName.contains(query, true)
                                    ))
                        }
                        if (target == null) {
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "No matching history log found", "未找到匹配的历史记录。")
                        } else {
                            val focus = args.optBoolean("focus", false)
                            val prevRoute = route
                            restoreFromLog(target)
                            if (!focus) route = prevRoute
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(
                                true,
                                "Restored session ${target.sessionName.ifBlank { target.directoryName }} (${target.sessionId}), focus=$focus",
                                "已从历史记录恢复 ${target.directoryName}（${target.agentName}）。"
                            )
                        }
                    }
                    else -> dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Unknown logs action: $action", "不支持的日志操作。")
                }
            }

            dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.updateSettingsHandler = { args ->
                val changed = mutableListOf<String>()
                var generatedPubKey: String? = null
                if (args.has("device_layout_mode")) {
                    val m = args.optString("device_layout_mode", "auto").trim().lowercase()
                    if (m in setOf("auto", "phone", "pad")) {
                        deviceLayoutMode = m
                        store.saveDeviceLayoutMode(m)
                        changed.add("device_layout_mode=$m")
                    }
                }
                if (args.has("tiled_mode")) {
                    val v = args.optBoolean("tiled_mode", tiledMode)
                    tiledMode = v
                    store.saveTiledMode(v)
                    changed.add("tiled_mode=$v")
                }
                if (args.has("auto_confirm_enabled")) {
                    val v = args.optBoolean("auto_confirm_enabled", autoEnterEnabled)
                    autoEnterEnabled = v
                    store.saveAutoEnterEnabled(v)
                    changed.add("auto_confirm_enabled=$v")
                }
                if (args.has("auto_confirm_delay")) {
                    val v = args.optInt("auto_confirm_delay", autoEnterDelaySeconds).coerceIn(1, 30)
                    autoEnterDelaySeconds = v
                    store.saveAutoEnterDelaySeconds(v)
                    changed.add("auto_confirm_delay=$v")
                }
                if (args.has("offline_mode")) {
                    val v = args.optBoolean("offline_mode", offlineMode)
                    offlineMode = v
                    store.saveOfflineMode(v)
                    changed.add("offline_mode=$v")
                }
                if (args.has("auto_sync_enabled")) {
                    val v = args.optBoolean("auto_sync_enabled", autoSyncEnabled)
                    autoSyncEnabled = v
                    store.saveAutoSyncEnabled(v)
                    changed.add("auto_sync_enabled=$v")
                }
                if (args.has("sync_url")) {
                    val v = args.optString("sync_url", "").trim()
                    syncUrl = v
                    store.saveSyncSettings(v, syncToken)
                    changed.add("sync_url=$v")
                }
                if (args.has("sync_interval")) {
                    val v = args.optInt("sync_interval", syncIntervalSeconds).coerceIn(5, 600)
                    syncIntervalSeconds = v
                    store.saveSyncIntervalSeconds(v)
                    changed.add("sync_interval=$v")
                }
                if (args.has("quota_interval")) {
                    val v = args.optInt("quota_interval", quotaIntervalSeconds).coerceIn(15, 300)
                    quotaIntervalSeconds = v
                    store.saveQuotaIntervalSeconds(v)
                    changed.add("quota_interval=$v")
                }
                if (args.has("jarvis_model")) {
                    val v = args.optString("jarvis_model", "").trim()
                    if (v.isNotBlank()) {
                        store.saveJarvisModel(v)
                        dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.config.targetModel = v
                        changed.add("jarvis_model=$v")
                    }
                }
                if (args.has("jarvis_effort")) {
                    val v = args.optString("jarvis_effort", "").trim().lowercase()
                    if (v.isNotBlank()) {
                        store.saveJarvisEffort(v)
                        dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.config.targetEffort = v
                        changed.add("jarvis_effort=$v")
                    }
                }
                if (args.has("jarvis_wake_word")) {
                    val v = args.optString("jarvis_wake_word", "").trim()
                    if (v.isNotBlank()) {
                        store.saveJarvisWakeWord(v)
                        dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.config.wakeWord = v
                        changed.add("jarvis_wake_word=$v")
                    }
                }
                if (args.has("jarvis_notify_finished")) {
                    val v = args.optBoolean("jarvis_notify_finished", true)
                    store.saveJarvisNotifyFinished(v)
                    dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.config.notifyOnTaskFinished = v
                    changed.add("jarvis_notify_finished=$v")
                }
                if (args.has("jarvis_bluetooth_sco")) {
                    val v = args.optBoolean("jarvis_bluetooth_sco", true)
                    store.saveJarvisBluetoothSco(v)
                    dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.config.bluetoothScoEnabled = v
                    changed.add("jarvis_bluetooth_sco=$v")
                }
                if (args.optBoolean("generate_ssh_key", false)) {
                    generatedPubKey = withContext(Dispatchers.IO) { store.generateSshKey() }
                    changed.add("generate_ssh_key=true")
                }
                val resp = org.json.JSONObject().apply {
                    put("updated", org.json.JSONArray(changed))
                    generatedPubKey?.let { put("ssh_public_key", it) }
                }
                dev.remote.terminal.jarvis.mcp.ToolOpResult(
                    ok = changed.isNotEmpty(),
                    detail = resp.toString(),
                    voiceSummary = if (changed.isNotEmpty()) "已更新设置（${changed.size} 项）。" else "未检测到可更新的设置项。",
                    expectsFollowUp = generatedPubKey != null
                )
            }

            dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.sessionWindowHandler = { selector, action, args ->
                when (action) {
                    "minimize", "restore" -> {
                        val target = resolveSessionMatch(selector)
                        if (target == null) {
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Target session not found", "未找到目标终端会话。")
                        } else {
                            val minimize = action == "minimize"
                            target.isMinimized = minimize
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(
                                true,
                                "Session ${target.task.directory.name} minimized=$minimize",
                                if (minimize) "已最小化 ${target.task.directory.name} 窗口。" else "已恢复 ${target.task.directory.name} 窗口。"
                            )
                        }
                    }
                    "approve_host_key" -> {
                        val target = resolveSessionMatch(selector) ?: sessions.firstOrNull { it.hostFingerprint != null }
                        val fingerprint = target?.hostFingerprint
                        if (target == null || fingerprint == null) {
                            dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "No pending SSH host key approval", "当前没有待确认的 SSH 主机指纹弹窗。")
                        } else {
                            val approve = args.optBoolean("approve", true)
                            val addr = target.hostKeyAddress
                            val port = target.hostKeyPort
                            if (approve) {
                                store.trustHostKey(addr, port, fingerprint)
                                val trustedHost = target.task.host.copy(syncFingerprint = fingerprint)
                                saveHosts(hosts.map { if (it.id == trustedHost.id) trustedHost else it })
                                sessions.filter { it.hostKeyAddress == addr && it.hostKeyPort == port }.forEach {
                                    it.task = it.task.copy(host = trustedHost)
                                    it.resolveHostKey?.invoke(true)
                                    it.hostFingerprint = null
                                }
                                dev.remote.terminal.jarvis.mcp.ToolOpResult(true, "Trusted host key $addr:$port ($fingerprint)", "已信任主机指纹并继续连接。")
                            } else {
                                sessions.filter { it.hostKeyAddress == addr && it.hostKeyPort == port }.forEach {
                                    it.resolveHostKey?.invoke(false)
                                    it.hostFingerprint = null
                                }
                                dev.remote.terminal.jarvis.mcp.ToolOpResult(true, "Rejected host key $addr:$port", "已拒绝该 SSH 主机指纹。")
                            }
                        }
                    }
                    else -> dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Unknown session window action: $action", "不支持的窗口控制操作。")
                }
            }
        }

        LaunchedEffect(agents.toList(), sessions.size) {
            for (session in sessions) {
                val agent = session.task.agent
                val preset = agents.firstOrNull { it.id == agent.id }
                    ?: agents.firstOrNull { it.command == agent.command && it.name == agent.name }
                if (preset != null && preset.icon != agent.icon) {
                    session.task = session.task.copy(agent = agent.copy(icon = preset.icon))
                }
            }
        }

        LaunchedEffect(syncUrl, syncToken, offlineMode, autoSyncEnabled, syncIntervalSeconds) {
            operationLogs.clear()
            operationLogs.addAll(store.loadOperationLogs(store.loadSyncUsername()))
            val syncEnabled = !offlineMode && autoSyncEnabled && syncUrl.isNotBlank() && syncToken.isNotBlank()
            syncLoading = syncEnabled && hosts.isNotEmpty()
            if (!syncEnabled) {
                startupShared = emptyList()
                sessionSyncErrors.clear()
            }
            while (true) {
                if (!syncEnabled) {
                    syncLoading = false
                    kotlinx.coroutines.delay(syncIntervalSeconds * 1_000L)
                    continue
                }
                val resolvedHosts = if (syncEnabled) runCatching {
                    withContext(SyncClient.dispatcher) { syncHostProfiles() }
                }.onSuccess {
                    sessionSyncErrors.remove("host_profiles")
                }.getOrElse { error ->
                    val message = error.message.orEmpty()
                    sessionSyncErrors["host_profiles"] = "远端主机列表同步失败：${message.ifBlank { "网络请求失败" }}"
                    if (message.contains("401") || message.contains("unauthorized", ignoreCase = true)) {
                        syncToken = ""; store.saveSyncSettings(syncUrl, "")
                    }
                    emptyList()
                } else emptyList()
                startupShared = startupShared.filter { entry -> resolvedHosts.any { it.id == entry.first.id } }
                resolvedHosts.forEach { host ->
                    val workspaceVersion = workspaceVersions[host.id] ?: 0
                    val orderChanged = host.id in dirtyWorkspaceOrders
                    if (host.id in dirtyWorkspaces) {
                        val current = hosts.firstOrNull { it.id == host.id }
                        if (current != null) {
                            val identity = SyncClient.hostIdentity(current)
                            val revisionIdentity = "${store.loadSyncUsername().lowercase()}:$identity"
                            runCatching {
                                withContext(SyncClient.dispatcher) {
                                    val storedRevision = store.loadWorkspaceRevision(revisionIdentity)
                                    val baseRevision = if (storedRevision > 0) {
                                        storedRevision
                                    } else {
                                        val remote = runCatching { SyncClient.getWorkspacesSnapshot(current) }.getOrNull()
                                        if (remote != null && remote.optBoolean("configured", false)) remote.optInt("revision", 0) else 0
                                    }
                                    val response = SyncClient.saveWorkspaces(current, current.directories, baseRevision, orderChanged)
                                    response to baseRevision
                                }
                            }.onSuccess { (response, baseRevision) ->
                                    if ((workspaceVersions[host.id] ?: 0) == workspaceVersion) {
                                        store.saveWorkspaceRevision(revisionIdentity, response.optInt("revision", baseRevision))
                                        dirtyWorkspaces.remove(host.id)
                                        dirtyWorkspaceOrders.remove(host.id)
                                        store.saveDirtyWorkspaces(dirtyWorkspaces)
                                        store.saveDirtyWorkspaceOrders(dirtyWorkspaceOrders)
                                        val array = response.optJSONArray("workspaces")
                                        if (array != null && !isDraggingDirectories) {
                                            val merged = (0 until array.length()).map { idx ->
                                                array.getJSONObject(idx).let { ProjectDirectory(it.getString("id"), it.getString("name"), it.getString("path"), it.optString("icon", "📁")) }
                                            }
                                            val latest = hosts.firstOrNull { it.id == host.id }
                                            if (latest != null && latest.directories != merged) {
                                                saveHosts(hosts.map { if (it.id == host.id) it.copy(directories = merged) else it })
                                            }
                                        }
                                    }
                                }
                        }
                    }
                    runCatching {
                        withContext(SyncClient.dispatcher) {
                        val workspaceSnapshot = SyncClient.getWorkspacesSnapshot(host)
                        val configuredWorkspaces = workspaceSnapshot.optBoolean("configured", false)
                        val agentsSnapshot = SyncClient.getAgentsSnapshot(host)
                        val configuredAgents = agentsSnapshot.optBoolean("configured", false)
                            val workspaceArray = workspaceSnapshot.getJSONArray("workspaces")
                            val remoteWorkspaces = (0 until workspaceArray.length()).map { index ->
                                workspaceArray.getJSONObject(index).let { ProjectDirectory(it.getString("id"), it.getString("name"), it.getString("path"), it.optString("icon", "📁")) }
                            }
                            val remoteAgents = SyncClient.agentsFromSnapshot(agentsSnapshot)
                        val hostState = SyncClient.getHostState(host)
                        Triple(Triple(configuredWorkspaces, remoteWorkspaces, workspaceSnapshot), Triple(configuredAgents, remoteAgents, agentsSnapshot), hostState)
                        }
                    }.onSuccess { (workspaceState, agentState, hostState) ->
                        val (configuredWorkspaces, remoteWorkspaces, workspaceSnapshot) = workspaceState
                        val (configuredAgents, remoteAgents, agentsSnapshot) = agentState
                        val localHost = hosts.firstOrNull { it.id == host.id } ?: host
                        if (host.id !in dirtyWorkspaces && !isDraggingDirectories && (workspaceVersions[host.id] ?: 0) == workspaceVersion) {
                            val identity = SyncClient.hostIdentity(localHost)
                            val revisionIdentity = "${store.loadSyncUsername().lowercase()}:$identity"
                            val localRevision = store.loadWorkspaceRevision(revisionIdentity)
                            val remoteRevision = workspaceSnapshot.optInt("revision", 0)
                            if (!configuredWorkspaces && localHost.directories.isNotEmpty()) {
                                syncWorkspaceList(localHost, localHost.directories)
                            } else if (configuredWorkspaces && localRevision < 0 && localHost.directories.isNotEmpty() && remoteRevision > 0) {
                                val remotePaths = remoteWorkspaces.mapTo(mutableSetOf()) { it.path }
                                val localOnly = localHost.directories.filter { it.path !in remotePaths }
                                if (localOnly.isEmpty()) {
                                    if (localHost.directories != remoteWorkspaces) {
                                        saveHosts(hosts.map { if (it.id == host.id) it.copy(directories = remoteWorkspaces) else it })
                                    }
                                    store.saveWorkspaceRevision(revisionIdentity, remoteRevision)
                                } else {
                                    val mergedInitial = remoteWorkspaces + localOnly
                                    val updatedHost = localHost.copy(directories = mergedInitial)
                                    saveHosts(hosts.map { if (it.id == host.id) updatedHost else it })
                                    store.saveWorkspaceRevision(revisionIdentity, remoteRevision)
                                    syncWorkspaceList(updatedHost, mergedInitial)
                                }
                            } else if (configuredWorkspaces) {
                                if (remoteRevision > localRevision || localHost.directories != remoteWorkspaces) {
                                    if (localHost.directories != remoteWorkspaces) {
                                        saveHosts(hosts.map { if (it.id == host.id) it.copy(directories = remoteWorkspaces) else it })
                                    }
                                    store.saveWorkspaceRevision(revisionIdentity, remoteRevision)
                                }
                            }
                        }
                        val agentRevisionIdentity = SyncClient.agentRevisionIdentity(store.loadSyncUsername())
                        val localAgentRevision = store.loadAgentRevision(agentRevisionIdentity)
                        val remoteAgentRevision = agentsSnapshot.optInt("revision", 0)
                        if (agentRevisionIdentity !in agentSaves) {
                            if (!configuredAgents && agents.isNotEmpty()) {
                                syncAgentList(localHost, agents.toList())
                            } else if (configuredAgents && remoteAgentRevision > localAgentRevision) {
                                replaceAgents(remoteAgents)
                                store.saveAgentRevision(agentRevisionIdentity, remoteAgentRevision)
                            }
                        }
                        if (hostState.optBoolean("configured")) {
                            val profile = hostState.optJSONObject("state") ?: JSONObject()
                            val command = profile.optString("selected_agent_command")
                            if (command.isNotBlank()) {
                                agents.firstOrNull { it.command == command }?.let { matched ->
                                    store.saveHostSelectedAgent(host.id, matched.id)
                                    if (selectedHostId == host.id) {
                                        selectedAgentId = matched.id
                                    }
                                }
                            }
                            if (localHost.name != profile.optString("name", localHost.name)
                                || localHost.icon != profile.optString("icon", localHost.icon)) {
                                val updated = localHost.copy(name = profile.optString("name", localHost.name), icon = profile.optString("icon", localHost.icon))
                                saveHosts(hosts.map { if (it.id == host.id) updated else it })
                            }
                        } else if (selectedHostId == host.id) {
                            agents.firstOrNull { it.id == selectedAgentId }?.let { agent ->
                                runCatching { withContext(SyncClient.dispatcher) { SyncClient.updateHostProfile(localHost, agent.command) } }
                            }
                        }
                    }.onFailure { error ->
                        val message = error.message.orEmpty()
                        if (message.contains("401") || message.contains("unauthorized", ignoreCase = true)) {
                            syncToken = ""
                            store.saveSyncSettings(syncUrl, "")
                        } else {
                            android.util.Log.w("SyncHosts", "${host.name} 同步失败：$message")
                        }
                    }
                    runCatching { syncSharedSessions(host) }
                        .onSuccess { sessionSyncErrors.remove(host.id) }
                        .onFailure { error ->
                            val message = error.message ?: "网络请求失败"
                            sessionSyncErrors[host.id] = "${host.name} 会话同步失败：$message"
                        }
                }
                runCatching { syncOperationLogs() }
                syncLoading = false
                kotlinx.coroutines.delay(syncIntervalSeconds * 1_000L)
            }
        }

        BackHandler(enabled = if (isPad) (route == AppRoute.SETTINGS || route == AppRoute.LOGIN || route == AppRoute.LOGS) else (route != AppRoute.HOME)) {
            route = AppRoute.HOME
        }

        Box(Modifier.fillMaxSize().background(Ink).statusBarsPadding().imePadding().navigationBarsPadding()) {
            if (!isPad) {
                when (route) {
                    AppRoute.HOME -> HomeScreen(
                        hosts = hosts, agents = currentAgents, selectedHost = selectedHost, selectedAgent = selectedAgent,
                        quotaFor = { host, agent -> quotaKey(host, agent.command)?.let(quotas::get) },
                        sessions = sessions, onSelectHost = { selectHost(it) }, onSelectAgent = ::selectAgent,
                        remoteInstances = startupShared,
                        onOpenRemoteInstance = { host, item -> openSharedSession(host, item, activate = true) },
                        syncErrors = sessionSyncErrors.values.toList(),
                        syncLoading = syncLoading,
                        onManage = { route = AppRoute.MANAGE }, onAddHost = { addingHost = true },
                        onDownloadHost = { downloadingHost = it },
                        onAddDirectory = { selectedHost?.let { editingDirectory = it.id to null } },
                        onPreviewReorderDirectories = { host, ordered ->
                            saveHosts(hosts.map { if (it.id == host.id) it.copy(directories = ordered) else it })
                        },
                        onReorderDirectories = { host, ordered ->
                            saveHosts(hosts.map { if (it.id == host.id) it.copy(directories = ordered) else it })
                            syncWorkspaceList(host, ordered, orderChanged = true)
                        },
                        onDirectoryDragStateChanged = { isDraggingDirectories = it },
                        onMoveDirectory = ::moveDirectory,
                        onOpenAgents = { route = AppRoute.AGENTS },
                        onOpenLogs = {
                            route = AppRoute.LOGS
                            scope.launch { runCatching { syncOperationLogs() } }
                        },
                        onOpenSettings = { route = AppRoute.SETTINGS },
                        jarvisEnabled = jarvisEnabled,
                        jarvisState = jarvisState,
                        onToggleJarvis = { toggleJarvisFromUi(!jarvisEnabled) },
                        onStartTask = { host, dir, agent -> openTask(host, dir, agent, reuseExisting = true) },
                        onResumeSession = { index -> activePage = index; sessions[index].unread = false; route = AppRoute.TERMINAL },
                        onRenameSession = { session -> renamingSession = session; renamingName = session.task.displayName },
                    )
                    AppRoute.MANAGE -> ManageScreen(
                        hosts = hosts, selectedHost = selectedHost,
                        onBack = { route = AppRoute.HOME }, onSelectHost = { selectHost(it) }, onAddHost = { addingHost = true },
                        onEditHost = { editingHost = it }, onDeleteHost = { deletingHost = it },
                        onAddDirectory = { selectedHost?.let { editingDirectory = it.id to null } },
                        onEditDirectory = { host, dir -> editingDirectory = host.id to dir },
                        onDeleteDirectory = { host, dir -> deletingDirectory = host.id to dir },
                        onMoveDirectory = ::moveDirectory,
                    )
                    AppRoute.AGENTS -> AgentsScreen(
                        agents = agents, onBack = { route = AppRoute.HOME }, onAdd = { addingAgent = true },
                        onEdit = { editingAgent = it }, onDelete = { deletingAgent = it },
                        onMove = { index, offset ->
                            val agent = agents.removeAt(index)
                            agents.add(index + offset, agent)
                            val ordered = agents.toList()
                            store.saveAgents(ordered)
                            selectedHost?.let { syncAgentList(it, ordered) }
                        },
                    )
                    AppRoute.LOGS -> OperationLogsScreen(
                        logs = operationLogs,
                        agents = agents,
                        openSessionIds = sessions.map { it.task.id.replace("-", "") }.toSet(),
                        liveSessionTitles = buildMap {
                            startupShared.forEach { (_, item) ->
                                val sid = item.optString("id").replace("-", "").lowercase()
                                val title = item.optString("display_name").trim()
                                if (sid.isNotBlank() && title.isNotBlank()) put(sid, title)
                            }
                            sessions.forEach { s ->
                                val sid = s.task.id.replace("-", "").lowercase()
                                val title = s.task.displayName.trim()
                                if (sid.isNotBlank() && title.isNotBlank()) put(sid, title)
                            }
                        },
                        onBack = { route = AppRoute.HOME },
                        onRefresh = {
                            scope.launch {
                                runCatching { syncOperationLogs() }
                                    .onFailure { Toast.makeText(appContext, "日志同步失败：${it.message}", Toast.LENGTH_SHORT).show() }
                            }
                        },
                        onRestore = { entry -> restoreFromLog(entry) },
                    )
                    AppRoute.SETTINGS -> SettingsScreen(
                        store = store,
                        appTheme = appTheme,
                        onAppThemeChange = { theme ->
                            appTheme = theme
                            store.saveTheme(theme)
                            if (syncToken.isNotBlank()) scope.launch {
                                withContext(Dispatchers.IO) { runCatching { SyncClient.saveThemePreference(theme) } }
                                    .onFailure { Toast.makeText(appContext, "主题已在本机应用，但同步失败：${it.message}", Toast.LENGTH_SHORT).show() }
                            }
                        },
                        appUpdateState = updateState,
                        onCheckAppUpdate = { dev.remote.terminal.update.AppUpdateController.check(appContext) },
                        onStartAppUpdate = { dev.remote.terminal.update.AppUpdateController.download(appContext) },
                        onCancelAppUpdate = { dev.remote.terminal.update.AppUpdateController.cancelDownload() },
                        onInstallAppUpdate = { file ->
                            if (dev.remote.terminal.update.AppUpdateClient.canInstallPackages(uiContext)) {
                                runCatching { uiContext.startActivity(dev.remote.terminal.update.AppUpdateClient.installerIntent(uiContext, file)) }
                            } else unknownSourcesLauncher.launch(dev.remote.terminal.update.AppUpdateClient.unknownSourcesSettingsIntent(uiContext))
                        },
                        hosts = hosts,
                        agents = agents,
                        syncUrl = syncUrl,
                        offlineMode = offlineMode,
                        autoSyncEnabled = autoSyncEnabled,
                        syncIntervalSeconds = syncIntervalSeconds,
                        onOfflineModeChange = { enabled -> offlineMode = enabled; store.saveOfflineMode(enabled) },
                        onAutoSyncEnabledChange = { enabled -> autoSyncEnabled = enabled; store.saveAutoSyncEnabled(enabled) },
                        onSyncIntervalSecondsChange = { seconds -> syncIntervalSeconds = seconds; store.saveSyncIntervalSeconds(seconds) },
                        syncUsername = store.loadSyncUsername(),
                        onSyncSettingsChange = { url, token ->
                            if (syncUrl != url) syncToken = ""
                            syncUrl = url
                            syncToken = token
                            store.saveSyncSettings(url, token)
                        },
                        onLogin = { route = AppRoute.LOGIN },
                        enabled = autoEnterEnabled,
                        delaySeconds = autoEnterDelaySeconds,
                        quotaIntervalSeconds = quotaIntervalSeconds,
                        onQuotaIntervalChange = { seconds ->
                            quotaIntervalSeconds = seconds
                            store.saveQuotaIntervalSeconds(seconds)
                        },
                        onEnabledChange = { enabled ->
                            autoEnterEnabled = enabled
                            store.saveAutoEnterEnabled(enabled)
                            AutoConfirmEngine.globalEnabled = enabled
                            sessions.forEach { session ->
                                if (enabled) session.resumeAutoEnter(autoEnterDelaySeconds, enabled)
                                else session.cancelAutoEnter()
                            }
                        },
                        onDelaySecondsChange = { seconds ->
                            autoEnterDelaySeconds = seconds
                            store.saveAutoEnterDelaySeconds(seconds)
                            AutoConfirmEngine.globalDelaySeconds = seconds
                            if (autoEnterEnabled) sessions.forEach { it.resumeAutoEnter(seconds, autoEnterEnabled) }
                        },
                        deviceLayoutMode = deviceLayoutMode,
                        onDeviceLayoutModeChange = { mode ->
                            deviceLayoutMode = mode
                            store.saveDeviceLayoutMode(mode)
                        },
                        isTablet = isTablet,
                        jarvisEnabled = jarvisEnabled,
                        onJarvisEnabledChange = ::toggleJarvisFromUi,
                        onBack = { route = if (!offlineMode && syncUrl.isNotBlank() && syncToken.isBlank()) AppRoute.LOGIN else AppRoute.HOME },
                    )
                    AppRoute.LOGIN -> SyncLoginScreen(
                        syncUrl = syncUrl,
                        initialUsername = store.loadSyncUsername(),
                        initialPassword = store.loadSyncPassword(),
                        onBack = { route = AppRoute.HOME },
                        onOfflineMode = {
                            offlineMode = true
                            store.saveOfflineMode(true)
                            route = AppRoute.HOME
                        },
                        onSuccess = { username, password, token, remember ->
                            switchToAccount(username, password, token, remember)
                        },
                    )
                    AppRoute.TERMINAL -> TerminalWorkspace(
                        sessions = sessions, initialIndex = activePage,
                        onPageSelected = { index -> activePage = index; sessions.getOrNull(index)?.let { it.unread = false } },
                        onBack = { route = AppRoute.HOME }, onNewTask = { route = AppRoute.HOME },
                        onCloseTask = { index -> sessions.getOrNull(index)?.let { closingSession = it } },
                        onRenameTask = { session -> renamingSession = session; renamingName = session.task.displayName },
                    )
                }
            } else {
                when (route) {
                    AppRoute.SETTINGS -> SettingsScreen(
                        store = store,
                        appTheme = appTheme,
                        onAppThemeChange = { theme ->
                            appTheme = theme
                            store.saveTheme(theme)
                            if (syncToken.isNotBlank()) scope.launch {
                                withContext(Dispatchers.IO) { runCatching { SyncClient.saveThemePreference(theme) } }
                                    .onFailure { Toast.makeText(appContext, "主题已在本机应用，但同步失败：${it.message}", Toast.LENGTH_SHORT).show() }
                            }
                        },
                        appUpdateState = updateState,
                        onCheckAppUpdate = { dev.remote.terminal.update.AppUpdateController.check(appContext) },
                        onStartAppUpdate = { dev.remote.terminal.update.AppUpdateController.download(appContext) },
                        onCancelAppUpdate = { dev.remote.terminal.update.AppUpdateController.cancelDownload() },
                        onInstallAppUpdate = { file ->
                            if (dev.remote.terminal.update.AppUpdateClient.canInstallPackages(uiContext)) {
                                runCatching { uiContext.startActivity(dev.remote.terminal.update.AppUpdateClient.installerIntent(uiContext, file)) }
                            } else unknownSourcesLauncher.launch(dev.remote.terminal.update.AppUpdateClient.unknownSourcesSettingsIntent(uiContext))
                        },
                        hosts = hosts,
                        agents = agents,
                        syncUrl = syncUrl,
                        offlineMode = offlineMode,
                        autoSyncEnabled = autoSyncEnabled,
                        syncIntervalSeconds = syncIntervalSeconds,
                        onOfflineModeChange = { enabled -> offlineMode = enabled; store.saveOfflineMode(enabled) },
                        onAutoSyncEnabledChange = { enabled -> autoSyncEnabled = enabled; store.saveAutoSyncEnabled(enabled) },
                        onSyncIntervalSecondsChange = { seconds -> syncIntervalSeconds = seconds; store.saveSyncIntervalSeconds(seconds) },
                        syncUsername = store.loadSyncUsername(),
                        onSyncSettingsChange = { url, token ->
                            if (syncUrl != url) syncToken = ""
                            syncUrl = url
                            syncToken = token
                            store.saveSyncSettings(url, token)
                        },
                        onLogin = { route = AppRoute.LOGIN },
                        enabled = autoEnterEnabled,
                        delaySeconds = autoEnterDelaySeconds,
                        quotaIntervalSeconds = quotaIntervalSeconds,
                        onQuotaIntervalChange = { seconds ->
                            quotaIntervalSeconds = seconds
                            store.saveQuotaIntervalSeconds(seconds)
                        },
                        onEnabledChange = { enabled ->
                            autoEnterEnabled = enabled
                            store.saveAutoEnterEnabled(enabled)
                            AutoConfirmEngine.globalEnabled = enabled
                            sessions.forEach { session ->
                                if (enabled) session.resumeAutoEnter(autoEnterDelaySeconds, enabled)
                                else session.cancelAutoEnter()
                            }
                        },
                        onDelaySecondsChange = { seconds ->
                            autoEnterDelaySeconds = seconds
                            store.saveAutoEnterDelaySeconds(seconds)
                            AutoConfirmEngine.globalDelaySeconds = seconds
                            if (autoEnterEnabled) sessions.forEach { it.resumeAutoEnter(seconds, autoEnterEnabled) }
                        },
                        deviceLayoutMode = deviceLayoutMode,
                        onDeviceLayoutModeChange = { mode ->
                            deviceLayoutMode = mode
                            store.saveDeviceLayoutMode(mode)
                        },
                        isTablet = isTablet,
                        jarvisEnabled = jarvisEnabled,
                        onJarvisEnabledChange = ::toggleJarvisFromUi,
                        onBack = { route = if (!offlineMode && syncUrl.isNotBlank() && syncToken.isBlank()) AppRoute.LOGIN else AppRoute.HOME },
                    )
                    AppRoute.LOGIN -> SyncLoginScreen(
                        syncUrl = syncUrl,
                        initialUsername = store.loadSyncUsername(),
                        initialPassword = store.loadSyncPassword(),
                        onBack = { route = AppRoute.HOME },
                        onOfflineMode = {
                            offlineMode = true
                            store.saveOfflineMode(true)
                            route = AppRoute.HOME
                        },
                        onSuccess = { username, password, token, remember ->
                            switchToAccount(username, password, token, remember)
                        },
                    )
                    AppRoute.LOGS -> OperationLogsScreen(
                        logs = operationLogs,
                        agents = agents,
                        openSessionIds = sessions.map { it.task.id.replace("-", "") }.toSet(),
                        liveSessionTitles = buildMap {
                            startupShared.forEach { (_, item) ->
                                val sid = item.optString("id").replace("-", "").lowercase()
                                val title = item.optString("display_name").trim()
                                if (sid.isNotBlank() && title.isNotBlank()) put(sid, title)
                            }
                            sessions.forEach { s ->
                                val sid = s.task.id.replace("-", "").lowercase()
                                val title = s.task.displayName.trim()
                                if (sid.isNotBlank() && title.isNotBlank()) put(sid, title)
                            }
                        },
                        onBack = { route = AppRoute.HOME },
                        onRefresh = {
                            scope.launch {
                                runCatching { syncOperationLogs() }
                                    .onFailure { Toast.makeText(appContext, "日志同步失败：${it.message}", Toast.LENGTH_SHORT).show() }
                            }
                        },
                        onRestore = { entry -> restoreFromLog(entry) },
                    )
                    else -> PadWorkspace(
                        hosts = hosts,
                        agents = currentAgents,
                        sessions = sessions,
                        selectedHost = selectedHost,
                        selectedAgent = selectedAgent,
                        activePage = activePage,
                        tiled = tiledMode,
                        onToggleTiled = { tiled ->
                            tiledMode = tiled
                            store.saveTiledMode(tiled)
                        },
                        onSelectHost = { selectHost(it) },
                        onSelectAgent = ::selectAgent,
                        onSelectSession = { index ->
                            activePage = index
                            sessions.getOrNull(index)?.let {
                                it.isMinimized = false
                                it.unread = false
                            }
                        },
                        onStartTask = { host, dir, agent -> openTask(host, dir, agent, reuseExisting = true) },
                        onCloseSession = { session -> closingSession = session },
                        onRenameSession = { session -> renamingSession = session; renamingName = session.task.displayName },
                        onOpenSettings = { route = AppRoute.SETTINGS },
                        jarvisEnabled = jarvisEnabled,
                        jarvisState = jarvisState,
                        onToggleJarvis = { toggleJarvisFromUi(!jarvisEnabled) },
                        onRefresh = {
                            scope.launch {
                                syncLoading = true
                                selectedHost?.let { refreshShared(it) }
                                syncLoading = false
                            }
                        },
                        syncLoading = syncLoading,
                        offlineMode = offlineMode,
                        autoSyncEnabled = autoSyncEnabled,
                        quotaFor = { host, agent -> quotaKey(host, agent.command)?.let(quotas::get) },
                        onAddHost = { addingHost = true },
                        onDownloadHost = { downloadingHost = it },
                        onEditHost = { editingHost = it },
                        onDeleteHost = { deletingHost = it },
                        onMoveHost = { from, offset ->
                            val to = (from + offset).coerceIn(0, hosts.lastIndex)
                            if (from != to) {
                                val item = hosts.removeAt(from)
                                hosts.add(to, item)
                                saveHosts(hosts.toList())
                            }
                        },
                        onAddDirectory = { host -> editingDirectory = host.id to null },
                        onEditDirectory = { host, dir -> editingDirectory = host.id to dir },
                        onDeleteDirectory = { host, dir -> deletingDirectory = host.id to dir },
                        onMoveDirectory = ::moveDirectory,
                        onAddAgent = { addingAgent = true },
                        onEditAgent = { editingAgent = it },
                        onDeleteAgent = { deletingAgent = it },
                        onMoveAgent = { from, offset ->
                            val to = (from + offset).coerceIn(0, agents.lastIndex)
                            if (from != to) {
                                val item = agents.removeAt(from)
                                agents.add(to, item)
                                val ordered = agents.toList()
                                store.saveAgents(ordered)
                                selectedHost?.let { syncAgentList(it, ordered) }
                            }
                        },
                    )
                }
            }
            dev.remote.terminal.jarvis.ui.JarvisVoiceprintOverlay(modifier = Modifier.align(Alignment.BottomCenter))
        }

        contactToConfirm?.let { contact ->
            AlertDialog(
                onDismissRequest = {
                    contactToConfirm = null
                    dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.cancelContactCall()
                },
                containerColor = Panel,
                title = { Text("确认呼叫联系人？", color = White, fontWeight = FontWeight.SemiBold) },
                text = {
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text(contact.displayName, color = White, fontSize = 16.sp, fontWeight = FontWeight.Medium)
                        Text(contact.number, color = Muted, fontSize = 14.sp, fontFamily = FontFamily.Monospace)
                        Text("也可以直接对 Jarvis 说“确认”或“取消”。", color = Muted, fontSize = 12.sp)
                    }
                },
                confirmButton = {
                    TextButton(onClick = {
                        contactToConfirm = null
                        dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.confirmContactCall(contact)
                    }) { Text("确认呼叫", color = Mint) }
                },
                dismissButton = {
                    TextButton(onClick = {
                        contactToConfirm = null
                        dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.cancelContactCall()
                    }) { Text("取消", color = Muted) }
                },
            )
        }

        sharedSessions?.let { items ->
            AlertDialog(
                onDismissRequest = { sharedSessions = null },
                title = { Text("共享会话") },
                text = {
                    Column(Modifier.verticalScroll(rememberScrollState())) {
                        if (items.isEmpty()) Text("暂无共享会话")
                        items.forEach { item ->
                            TextButton(onClick = {
                                val host = sharedHost ?: return@TextButton
                                openSharedSession(host, item)
                                sharedSessions = null
                            }) { Text("${item.optString("display_name")} · ${item.optString("directory_name")}") }
                        }
                    }
                },
                confirmButton = { TextButton(onClick = { sharedSessions = null }) { Text("关闭") } },
            )
        }

        if (addingHost || editingHost != null) HostEditorDialog(
            initial = editingHost,
            onDismiss = { addingHost = false; editingHost = null },
            onSave = { host ->
                val wasNew = hosts.none { it.id == host.id }
                HostRouteResolver.invalidate(host.id)
                saveHosts(if (wasNew) hosts.toList() + host else hosts.map { if (it.id == host.id) host else it })
                selectedHostId = host.id
                syncHostProfile(host)
                scope.launch(Dispatchers.IO) { HostRouteResolver.resolveHostRoute(host, force = true) }
                if (!offlineMode && autoSyncEnabled && syncUrl.isNotBlank() && syncToken.isNotBlank()) refreshShared(host)
                addingHost = false; editingHost = null
            },
        )
        downloadingHost?.let { host ->
            RemoteFileDownloadDialog(
                host = host,
                store = store,
                onDismiss = { downloadingHost = null },
                onPreview = { file -> downloadingHost = null; previewingFile = file },
            )
        }
        previewingFile?.let { file ->
                    RemoteFilePreviewDialog(file = file, onDismiss = { file.file.delete(); previewingFile = null })
        }
        editingDirectory?.let { (hostId, initial) ->
            val owner = hosts.firstOrNull { it.id == hostId }
            if (owner != null) DirectoryEditorDialog(owner, store, initial, onDismiss = { editingDirectory = null }) { dir ->
                val updatedDirectories = if (initial == null) owner.directories + dir else owner.directories.map { if (it.id == dir.id) dir else it }
                saveHosts(hosts.map { host -> if (host.id == hostId) host.copy(directories = updatedDirectories) else host })
                syncWorkspaceList(owner, updatedDirectories)
                editingDirectory = null
            }
        }
        if (addingAgent || editingAgent != null) AgentEditorDialog(
            initial = editingAgent, onDismiss = { addingAgent = false; editingAgent = null },
            onSave = { agent ->
                if (agents.any { it.id == agent.id }) agents.indices.forEach { i -> if (agents[i].id == agent.id) agents[i] = agent }
                else agents.add(agent)
                store.saveAgents(agents.toList())
                selectedHost?.let { syncAgentList(it, agents.toList()) }
                if (selectedAgentId.isBlank()) selectedAgentId = agent.id
                addingAgent = false; editingAgent = null
            },
        )
        deletingHost?.let { host -> ConfirmDeleteDialog(
            title = "删除主机？", detail = "${host.name} 及其目录配置将从本机移除。",
            onConfirm = {
                dirtyHostProfiles.remove(host.id)
                store.saveDirtyHostProfiles(dirtyHostProfiles)
                if (!offlineMode && syncUrl.isNotBlank() && syncToken.isNotBlank()) scope.launch { runCatching { withContext(SyncClient.dispatcher) { SyncClient.deleteHostProfile(host.id) } } }
                store.removeHostPassword(host.id)
                saveHosts(hosts.filterNot { it.id == host.id }); deletingHost = null
            },
            onDismiss = { deletingHost = null },
        ) }
        deletingDirectory?.let { (hostId, dir) -> ConfirmDeleteDialog(
            title = "移除开发目录？", detail = dir.path,
            onConfirm = {
                val owner = hosts.firstOrNull { it.id == hostId }
                val updatedDirectories = owner?.directories?.filterNot { it.id == dir.id }.orEmpty()
                saveHosts(hosts.map { if (it.id == hostId) it.copy(directories = updatedDirectories) else it })
                owner?.let { syncWorkspaceList(it, updatedDirectories) }
                deletingDirectory = null
            },
            onDismiss = { deletingDirectory = null },
        ) }
        deletingAgent?.let { agent -> ConfirmDeleteDialog(
            title = "删除开发者？", detail = "${agent.name} 的自定义配置将被移除。",
            onConfirm = {
                agents.removeAll { it.id == agent.id }; store.saveAgents(agents.toList())
                selectedHost?.let { syncAgentList(it, agents.toList()) }
                selectedAgentId = agents.firstOrNull()?.id.orEmpty(); deletingAgent = null
            },
            onDismiss = { deletingAgent = null },
        ) }
        closingSession?.let { session -> ConfirmDeleteDialog(
            title = "关闭会话？", detail = "${sessionDisplayLabel(session.task)} 的 SSH 连接将断开。",
            confirmLabel = "关闭",
            onConfirm = { closeSession(session); closingSession = null },
            onDismiss = { closingSession = null },
        ) }
        renamingSession?.let { session ->
            AlertDialog(
                onDismissRequest = { renamingSession = null },
                containerColor = Panel,
                title = { Text("修改实例名称", color = White, fontWeight = FontWeight.SemiBold) },
                text = {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text("请输入新的实例名称：", color = Muted, fontSize = 12.sp)
                        OutlinedTextField(
                            value = renamingName,
                            onValueChange = { renamingName = it },
                            label = { Text("实例名称") },
                            singleLine = true,
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                },
                confirmButton = {
                    TextButton(
                        onClick = {
                            val target = session
                            val newName = renamingName
                            renamingSession = null
                            renameTask(target, newName)
                        },
                        enabled = renamingName.isNotBlank(),
                    ) {
                        Text("确定", color = Mint)
                    }
                },
                dismissButton = {
                    TextButton(onClick = { renamingSession = null }) {
                        Text("取消", color = Muted)
                    }
                },
            )
        }

        val pendingKeySession = sessions.firstOrNull { it.hostFingerprint != null }
        pendingKeySession?.let { session ->
            session.hostFingerprint?.let { fingerprint ->
                AlertDialog(
                    onDismissRequest = {
                        val addr = session.hostKeyAddress
                        val port = session.hostKeyPort
                        sessions.filter { it.hostKeyAddress == addr && it.hostKeyPort == port }.forEach {
                            it.resolveHostKey?.invoke(false)
                            it.hostFingerprint = null
                        }
                    },
                    containerColor = Panel,
                    title = { Text("首次连接这台主机？", color = White, fontWeight = FontWeight.SemiBold) },
                    text = { Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text("请核对 SSH 主机指纹。接受后会保存在本机，后续连接会自动校验。", color = Muted)
                        Text("${session.hostKeyAddress}:${session.hostKeyPort}", color = White, fontWeight = FontWeight.Medium)
                        Text(fingerprint, color = Mint, fontFamily = FontFamily.Monospace, fontSize = 12.sp)
                    } },
                    confirmButton = { TextButton(onClick = {
                        val addr = session.hostKeyAddress
                        val port = session.hostKeyPort
                        store.trustHostKey(addr, port, fingerprint)
                        val trustedHost = session.task.host.copy(syncFingerprint = fingerprint)
                        saveHosts(hosts.map { if (it.id == trustedHost.id) trustedHost else it })
                        sessions.filter { it.hostKeyAddress == addr && it.hostKeyPort == port }.forEach {
                            it.task = it.task.copy(host = trustedHost)
                            it.resolveHostKey?.invoke(true)
                            it.hostFingerprint = null
                        }
                    }) { Text("信任并连接", color = Mint) } },
                    dismissButton = { TextButton(onClick = {
                        val addr = session.hostKeyAddress
                        val port = session.hostKeyPort
                        sessions.filter { it.hostKeyAddress == addr && it.hostKeyPort == port }.forEach {
                            it.resolveHostKey?.invoke(false)
                            it.hostFingerprint = null
                        }
                    }) { Text("取消", color = Muted) } },
                )
            }
        }
    }
}

private val homeCardGridGap = 8.dp

@Composable
private fun HomeScreen(
    hosts: List<HostProfile>, agents: List<AgentPreset>, selectedHost: HostProfile?, selectedAgent: AgentPreset?,
    quotaFor: (HostProfile, AgentPreset) -> List<QuotaWindow>?,
    sessions: List<TerminalSessionState>, onSelectHost: (HostProfile) -> Unit, onSelectAgent: (AgentPreset) -> Unit,
    remoteInstances: List<Pair<HostProfile, org.json.JSONObject>>,
    onOpenRemoteInstance: (HostProfile, org.json.JSONObject) -> Unit,
    syncErrors: List<String>,
    onManage: () -> Unit, onAddHost: () -> Unit, onDownloadHost: (HostProfile) -> Unit,
    onAddDirectory: () -> Unit, onOpenAgents: () -> Unit, onOpenLogs: () -> Unit, onOpenSettings: () -> Unit,
    jarvisEnabled: Boolean,
    jarvisState: dev.remote.terminal.jarvis.api.JarvisState,
    onToggleJarvis: () -> Unit,
    onStartTask: (HostProfile, ProjectDirectory, AgentPreset) -> Unit, onResumeSession: (Int) -> Unit,
    onRenameSession: (TerminalSessionState) -> Unit,
    syncLoading: Boolean,
    onPreviewReorderDirectories: (HostProfile, List<ProjectDirectory>) -> Unit,
    onReorderDirectories: (HostProfile, List<ProjectDirectory>) -> Unit,
    onDirectoryDragStateChanged: (Boolean) -> Unit,
    onMoveDirectory: (HostProfile, Int, Int) -> Unit,
) {
    var draggingDirectoryId by remember(selectedHost?.id) { mutableStateOf<String?>(null) }
    var dragOffsetY by remember(selectedHost?.id) { mutableStateOf(0f) }
    var dragReordered by remember(selectedHost?.id) { mutableStateOf(false) }
    var sortMode by remember(selectedHost?.id) { mutableStateOf(false) }
    val haptic = LocalHapticFeedback.current

    val hostEndpointsKey = remember(hosts.map { it.id to it.endpoints() }) {
        hosts.joinToString(";") { "${it.id}:${it.endpoints().joinToString(",") { ep -> "${ep.address}:${ep.port}" }}" }
    }
    LaunchedEffect(hostEndpointsKey) {
        hosts.forEach { host ->
            launch(Dispatchers.IO) {
                HostRouteResolver.resolveHostRoute(host)
            }
        }
    }
    Column(Modifier.fillMaxSize()) {
        Row(
            Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 14.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Column(Modifier.weight(1f).padding(end = 6.dp)) {
                NeonGlowBrandLogo(fontSize = 18.sp, letterSpacing = 1.1.sp)
                Text("v${BuildConfig.VERSION_NAME}", color = Muted, fontSize = 12.sp)
            }
            IconButton(onClick = onManage, modifier = Modifier.size(36.dp)) {
                Icon(Icons.Default.Dns, contentDescription = "管理主机和目录", tint = Muted, modifier = Modifier.size(21.dp))
            }
            IconButton(onClick = onOpenAgents, modifier = Modifier.size(36.dp)) {
                Icon(AgentCyberVector, contentDescription = "编辑开发者", tint = Muted, modifier = Modifier.size(21.dp))
            }
            IconButton(onClick = onOpenLogs, modifier = Modifier.size(36.dp)) {
                Icon(Icons.Default.History, contentDescription = "历史记录", tint = Muted, modifier = Modifier.size(21.dp))
            }
            IconButton(onClick = onOpenSettings, modifier = Modifier.size(36.dp)) {
                Icon(Icons.Default.Settings, contentDescription = "设置", tint = Muted, modifier = Modifier.size(21.dp))
            }
            Spacer(Modifier.width(4.dp))
            JarvisQuickToggleButton(
                enabled = jarvisEnabled,
                jarvisState = jarvisState,
                onClick = onToggleJarvis,
                buttonSize = 36.dp,
                iconSize = 21.dp,
            )
        }
        Column(
            Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp)
        ) {

        if (syncLoading) Text("正在同步共享会话…", color = Muted, fontSize = 12.sp)
        syncErrors.forEach { message ->
            Text(message, color = Coral, fontSize = 11.sp, modifier = Modifier.padding(top = 3.dp, bottom = 3.dp))
        }

        val hostSessions = remember(sessions.toList(), selectedHost?.id) {
            if (selectedHost == null) sessions
            else sessions.filter { it.task.host.id == selectedHost.id }
        }
        // Match desktop: list sessions from every synchronized host by default.
        var filterByCurrentHost by remember { mutableStateOf(false) }
        val displayedSessions = if (filterByCurrentHost && selectedHost != null) hostSessions else sessions

        if (sessions.isNotEmpty()) {
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(bottom = 10.dp)) {
                Text("进行中的任务", color = White, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                Spacer(Modifier.width(8.dp))
                Text("${displayedSessions.size}", color = Mint, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                if (selectedHost != null && sessions.size > hostSessions.size) {
                    Spacer(Modifier.weight(1f))
                    Surface(
                        onClick = { filterByCurrentHost = !filterByCurrentHost },
                        color = if (filterByCurrentHost) PanelRaised else SelectedSurface,
                        shape = RoundedCornerShape(10.dp),
                        border = androidx.compose.foundation.BorderStroke(1.dp, if (filterByCurrentHost) Edge else Mint.copy(alpha = 0.5f)),
                    ) {
                        Text(
                            if (filterByCurrentHost) "当前主机 (${hostSessions.size}/${sessions.size})" else "全部主机 (${sessions.size})",
                            color = if (filterByCurrentHost) Muted else Mint,
                            fontSize = 11.sp,
                            modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp),
                        )
                    }
                }
            }
            if (displayedSessions.isEmpty()) {
                Surface(
                    onClick = { filterByCurrentHost = false },
                    color = Panel, shape = RoundedCornerShape(12.dp),
                    border = androidx.compose.foundation.BorderStroke(1.dp, Edge),
                    modifier = Modifier.fillMaxWidth().padding(bottom = 18.dp),
                ) {
                    Row(Modifier.padding(horizontal = 14.dp, vertical = 11.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text("当前主机暂无任务", color = Muted, fontSize = 12.sp, modifier = Modifier.weight(1f))
                        Text("查看其他 ${sessions.size} 个任务 →", color = Mint, fontSize = 11.sp)
                    }
                }
            } else {
                Column(
                    Modifier.fillMaxWidth().padding(bottom = 18.dp),
                    verticalArrangement = Arrangement.spacedBy(homeCardGridGap),
                ) {
                    displayedSessions.chunked(2).forEach { rowSessions ->
                        Row(
                            Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(homeCardGridGap),
                        ) {
                            rowSessions.forEach { session ->
                                val originalIndex = sessions.indexOf(session).coerceAtLeast(0)
                                Surface(
                                    onClick = { onResumeSession(originalIndex) },
                                    color = Panel,
                                    shape = RoundedCornerShape(12.dp),
                                    border = BorderStroke(1.dp, if (session.needsAction) Coral.copy(alpha = 0.7f) else Edge),
                                    modifier = Modifier.weight(1f),
                                ) {
                                    Column(
                                        Modifier.fillMaxWidth().padding(horizontal = 10.dp, vertical = 9.dp),
                                        verticalArrangement = Arrangement.spacedBy(4.dp),
                                    ) {
                                        Row(
                                            Modifier.fillMaxWidth(),
                                            verticalAlignment = Alignment.CenterVertically,
                                        ) {
                                            AgentMark(session.task.agent.icon, 16.dp)
                                            Spacer(Modifier.width(6.dp))
                                            Text(
                                                sessionDisplayLabel(session.task),
                                                color = White,
                                                fontSize = 12.sp,
                                                fontWeight = FontWeight.Medium,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                                modifier = Modifier.weight(1f),
                                            )
                                            IconButton(
                                                onClick = { onRenameSession(session) },
                                                modifier = Modifier.size(18.dp),
                                            ) {
                                                Icon(
                                                    Icons.Default.Edit,
                                                    contentDescription = "编辑实例名称",
                                                    tint = Muted,
                                                    modifier = Modifier.size(11.dp),
                                                )
                                            }
                                            if (session.needsAction) {
                                                Spacer(Modifier.width(3.dp))
                                                Text("!", color = Coral, fontWeight = FontWeight.Bold, fontSize = 12.sp)
                                            } else if (session.unread) {
                                                Spacer(Modifier.width(3.dp))
                                                Box(Modifier.size(6.dp).background(Blue, CircleShape))
                                            }
                                        }
                                        Row(
                                            Modifier.fillMaxWidth(),
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.SpaceBetween,
                                        ) {
                                            Text(
                                                if (session.needsAction) "需要确认" else "${session.task.host.name} · ${session.task.directory.name}",
                                                color = if (session.needsAction) Coral else Muted,
                                                fontSize = 10.sp,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                                modifier = Modifier.weight(1f, fill = false),
                                            )
                                            if (quotaExecutable(session.task.agent.command) != null) {
                                                Spacer(Modifier.width(4.dp))
                                                HourlyQuotaLabel(session.quota)
                                            }
                                        }
                                    }
                                }
                            }
                            if (rowSessions.size == 1) {
                                Spacer(Modifier.weight(1f))
                            }
                        }
                    }
                }
            }
        }

        val openSessionIds = sessions.mapTo(mutableSetOf()) { it.task.id.replace("-", "").lowercase() }
        val remoteOnlyInstances = remoteInstances.filter { (_, item) ->
            item.optString("id").replace("-", "").lowercase() !in openSessionIds
        }
        if (remoteOnlyInstances.isNotEmpty()) {
            Row(
                Modifier.fillMaxWidth().padding(bottom = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text("远端实例", color = White, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                Spacer(Modifier.width(8.dp))
                Text("${remoteOnlyInstances.size}", color = Blue, fontSize = 12.sp, fontWeight = FontWeight.Bold)
            }
            Column(
                Modifier.fillMaxWidth().padding(bottom = 18.dp),
                verticalArrangement = Arrangement.spacedBy(homeCardGridGap),
            ) {
                remoteOnlyInstances.chunked(2).forEach { rowInstances ->
                    Row(
                        Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(homeCardGridGap),
                    ) {
                        rowInstances.forEach { (host, item) ->
                            val workspace = item.optString("directory_name").ifBlank { item.optString("directory_path") }
                            val agent = item.optString("agent_name")
                            val agentCmd = item.optString("agent_command")
                            val matchedAgent = agents.firstOrNull {
                                (agentCmd.isNotBlank() && it.command.equals(agentCmd, true)) ||
                                    (agent.isNotBlank() && it.name.equals(agent, true))
                            }
                            val title = item.optString("display_name").ifBlank {
                                listOf(workspace, agent).filter { it.isNotBlank() }.joinToString(" · ").ifBlank { "远端工作实例" }
                            }
                            Surface(
                                onClick = { onOpenRemoteInstance(host, item) },
                                color = Panel,
                                shape = RoundedCornerShape(12.dp),
                                border = BorderStroke(1.dp, Blue.copy(alpha = 0.45f)),
                                modifier = Modifier.weight(1f),
                            ) {
                                Column(
                                    Modifier.fillMaxWidth().padding(horizontal = 10.dp, vertical = 9.dp),
                                    verticalArrangement = Arrangement.spacedBy(4.dp),
                                ) {
                                    Row(
                                        Modifier.fillMaxWidth(),
                                        verticalAlignment = Alignment.CenterVertically,
                                    ) {
                                        AgentMark(matchedAgent?.icon ?: "", 16.dp)
                                        Spacer(Modifier.width(6.dp))
                                        Text(
                                            title,
                                            color = White,
                                            fontSize = 12.sp,
                                            fontWeight = FontWeight.Medium,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                            modifier = Modifier.weight(1f),
                                        )
                                        Spacer(Modifier.width(4.dp))
                                        Box(Modifier.size(6.dp).background(Blue, CircleShape))
                                    }
                                    Row(
                                        Modifier.fillMaxWidth(),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                    ) {
                                        Text(
                                            listOf(host.name, workspace).filter { it.isNotBlank() }.joinToString(" · "),
                                            color = Muted,
                                            fontSize = 10.sp,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                            modifier = Modifier.weight(1f, fill = false),
                                        )
                                        Spacer(Modifier.width(4.dp))
                                        Text("点按接入", color = Blue, fontSize = 10.sp, fontWeight = FontWeight.SemiBold)
                                    }
                                }
                            }
                        }
                        if (rowInstances.size == 1) {
                            Spacer(Modifier.weight(1f))
                        }
                    }
                }
            }
        }

        Row(Modifier.fillMaxWidth().padding(bottom = 10.dp), verticalAlignment = Alignment.CenterVertically) {
            SectionTitle("连接主机", "${hosts.size} 台")
            Spacer(Modifier.weight(1f))
            TextButton(onClick = onAddHost) { Icon(Icons.Default.Add, null, tint = Mint, modifier = Modifier.size(18.dp)); Spacer(Modifier.width(4.dp)); Text("添加", color = Mint) }
        }
        if (hosts.isEmpty()) {
            Surface(color = Panel, shape = RoundedCornerShape(20.dp), border = androidx.compose.foundation.BorderStroke(1.dp, Edge)) {
                Column(Modifier.fillMaxWidth().padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text("把开发环境放进口袋", color = White, fontWeight = FontWeight.SemiBold, fontSize = 17.sp)
                    Text("点击右上角“添加”，配置 SSH 主机并保存常用目录。", color = Muted, fontSize = 13.sp, lineHeight = 19.sp)
                }
            }
        } else {
            val hostRoutes by HostRouteResolver.routes.collectAsState()
            Column(
                modifier = Modifier.fillMaxWidth().padding(bottom = 17.dp),
                verticalArrangement = Arrangement.spacedBy(homeCardGridGap),
            ) {
                hosts.chunked(2).forEach { rowHosts ->
                    Row(
                        Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(homeCardGridGap),
                    ) {
                        rowHosts.forEach { host ->
                            val selected = selectedHost?.id == host.id
                            val route = hostRoutes[host.id]
                            val hasLan = host.lanAddress.isNotBlank()
                            val hasExt = host.externalAddress.isNotBlank()
                            val isSingle = !hasLan || !hasExt || host.lanAddress.trim() == host.externalAddress.trim()
                            val routeText = when {
                                route != null && route.reachable -> if (isSingle) "${route.address}:${route.port}" else "${if (route.isLan) "内网" else "外网"} ${route.address}:${route.port}"
                                route != null && !route.reachable -> "离线 ${route.address}:${route.port}"
                                isSingle -> "${host.address.ifBlank { host.lanAddress.ifBlank { host.externalAddress } }}:${host.port}"
                                else -> "优先内网 ${host.lanAddress}:${host.lanPort}"
                            }
                            val routeColor = when {
                                route?.reachable == true -> if (route.isLan) Mint else Blue
                                else -> Muted
                            }
                            Surface(
                                onClick = { onSelectHost(host) },
                                color = if (selected) SelectedSurface else Panel,
                                shape = RoundedCornerShape(12.dp),
                                border = BorderStroke(1.dp, if (selected) Mint.copy(alpha = .7f) else Edge),
                                modifier = Modifier.weight(1f),
                            ) {
                                Column(
                                    Modifier.fillMaxWidth().padding(horizontal = 10.dp, vertical = 9.dp),
                                    verticalArrangement = Arrangement.spacedBy(5.dp),
                                ) {
                                    Row(verticalAlignment = Alignment.CenterVertically) {
                                        Text(host.icon.ifBlank { "⌘" }, fontSize = 19.sp)
                                        Spacer(Modifier.width(6.dp))
                                        Text(
                                            host.name,
                                            color = White,
                                            fontWeight = FontWeight.SemiBold,
                                            fontSize = 12.sp,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                            modifier = Modifier.weight(1f),
                                        )
                                        IconButton(onClick = { onDownloadHost(host) }, modifier = Modifier.size(27.dp)) {
                                            Icon(Icons.Default.Download, contentDescription = "下载 ${host.name} 的文件", tint = Mint, modifier = Modifier.size(17.dp))
                                        }
                                        Spacer(Modifier.width(5.dp))
                                        Box(
                                            Modifier.size(7.dp).clip(CircleShape)
                                                .background(if (selected) Mint else Edge),
                                        )
                                    }
                                    Text(
                                        routeText,
                                        color = routeColor,
                                        fontSize = 10.sp,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                            }
                        }
                        if (rowHosts.size == 1) Spacer(Modifier.weight(1f))
                    }
                }
            }
            selectedHost?.let { host ->
                Divider(color = Edge.copy(alpha = .8f))
                Row(Modifier.fillMaxWidth().padding(top = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                    SectionTitle("开发者", "")
                    Spacer(Modifier.weight(1f))
                    TextButton(onClick = onOpenAgents) { Text("编辑", color = Mint) }
                }
                if (agents.isEmpty()) {
                    EmptyRow("还没有开发者", "添加一个启动命令，例如 codex 或 opencode。", onOpenAgents, "添加")
                } else {
                    AgentSelectorGrid(
                        agents = agents,
                        selectedAgent = selectedAgent,
                        host = host,
                        quotaFor = quotaFor,
                        onSelectAgent = onSelectAgent,
                    )
                }
                Row(Modifier.fillMaxWidth().padding(top = 14.dp, bottom = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                    SectionTitle("开发目录", "${host.directories.size} 个")
                    Spacer(Modifier.weight(1f))
                    if (host.directories.size > 1) {
                        TextButton(onClick = { sortMode = !sortMode }) {
                            Icon(Icons.Default.SwapVert, null, tint = if (sortMode) Blue else Muted, modifier = Modifier.size(16.dp))
                            Spacer(Modifier.width(3.dp))
                            Text(if (sortMode) "完成" else "排序", color = if (sortMode) Blue else Muted, fontSize = 12.sp)
                        }
                    }
                    TextButton(onClick = onAddDirectory) { Icon(Icons.Default.Add, null, tint = Mint, modifier = Modifier.size(18.dp)); Spacer(Modifier.width(3.dp)); Text("添加目录", color = Mint) }
                }
                if (host.directories.isEmpty()) {
                    EmptyRow("保存你的第一个项目目录", "例如 /workspace/my-app", onAddDirectory, "添加目录")
                } else {
                    if (host.directories.size <= 1 && sortMode) sortMode = false
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.padding(bottom = 20.dp)) {
                        val latestHost by rememberUpdatedState(host)
                        val latestDirectories by rememberUpdatedState(host.directories)
                        val rowHeights = remember(host.id) { mutableStateMapOf<String, Int>() }
                        var pendingDraggedList by remember(host.id) { mutableStateOf<List<ProjectDirectory>?>(null) }
                        val rowSpacingPx = with(LocalDensity.current) { 8.dp.toPx() }
                        val fallbackRowHeightPx = with(LocalDensity.current) { 84.dp.toPx() }
                        host.directories.forEachIndexed { index, dir ->
                            key(dir.id) {
                                val isDragging = draggingDirectoryId == dir.id
                                val stepSpan = ((rowHeights[dir.id]?.toFloat() ?: fallbackRowHeightPx) + rowSpacingPx).coerceAtLeast(48f)
                                val dragModifier = Modifier
                                    .zIndex(if (isDragging) 1f else 0f)
                                    .onSizeChanged { rowHeights[dir.id] = it.height }
                                    .graphicsLayer {
                                        translationY = if (isDragging) dragOffsetY else 0f
                                        scaleX = if (isDragging) 1.025f else 1f
                                        scaleY = if (isDragging) 1.025f else 1f
                                        shadowElevation = if (isDragging) 14.dp.toPx() else 0f
                                    }
                                    .pointerInput(host.id, dir.id) {
                                        detectDragGesturesAfterLongPress(
                                            onDragStart = {
                                                draggingDirectoryId = dir.id
                                                dragOffsetY = 0f
                                                dragReordered = false
                                                pendingDraggedList = null
                                                onDirectoryDragStateChanged(true)
                                                haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                                            },
                                            onDrag = { change, amount ->
                                                change.consume()
                                                dragOffsetY += amount.y
                                                val currentList = pendingDraggedList ?: latestDirectories
                                                val currentIndex = currentList.indexOfFirst { it.id == dir.id }
                                                if (currentIndex >= 0) {
                                                    var moved = false
                                                    val nextList = currentList.toMutableList()
                                                    var curIdx = currentIndex
                                                    while (dragOffsetY > stepSpan * 0.55f && curIdx < nextList.lastIndex) {
                                                        val nextStep = ((rowHeights[nextList[curIdx + 1].id]?.toFloat() ?: fallbackRowHeightPx) + rowSpacingPx).coerceAtLeast(48f)
                                                        if (dragOffsetY < nextStep * 0.55f) break
                                                        val item = nextList.removeAt(curIdx)
                                                        nextList.add(curIdx + 1, item)
                                                        curIdx += 1
                                                        dragOffsetY -= nextStep
                                                        moved = true
                                                    }
                                                    while (dragOffsetY < -stepSpan * 0.55f && curIdx > 0) {
                                                        val prevStep = ((rowHeights[nextList[curIdx - 1].id]?.toFloat() ?: fallbackRowHeightPx) + rowSpacingPx).coerceAtLeast(48f)
                                                        if (-dragOffsetY < prevStep * 0.55f) break
                                                        val item = nextList.removeAt(curIdx)
                                                        nextList.add(curIdx - 1, item)
                                                        curIdx -= 1
                                                        dragOffsetY += prevStep
                                                        moved = true
                                                    }
                                                    if (moved) {
                                                        dragReordered = true
                                                        pendingDraggedList = nextList
                                                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                                        onPreviewReorderDirectories(latestHost, nextList)
                                                    }
                                                }
                                            },
                                            onDragEnd = {
                                                val finalOrder = pendingDraggedList ?: latestDirectories.takeIf { dragReordered }
                                                pendingDraggedList = null
                                                draggingDirectoryId = null
                                                dragOffsetY = 0f
                                                dragReordered = false
                                                onDirectoryDragStateChanged(false)
                                                if (finalOrder != null) onReorderDirectories(latestHost, finalOrder)
                                            },
                                            onDragCancel = {
                                                val finalOrder = pendingDraggedList ?: latestDirectories.takeIf { dragReordered }
                                                pendingDraggedList = null
                                                draggingDirectoryId = null
                                                dragOffsetY = 0f
                                                dragReordered = false
                                                onDirectoryDragStateChanged(false)
                                                if (finalOrder != null) onReorderDirectories(latestHost, finalOrder)
                                            },
                                        )
                                    }
                                if (sortMode) {
                                    Surface(
                                        modifier = dragModifier,
                                        color = if (isDragging) PanelRaised else Panel,
                                        shape = RoundedCornerShape(15.dp),
                                        border = BorderStroke(1.dp, if (isDragging) Blue else Edge),
                                    ) {
                                        Row(
                                            Modifier.fillMaxWidth().padding(start = 10.dp, end = 4.dp, top = 8.dp, bottom = 8.dp),
                                            verticalAlignment = Alignment.CenterVertically,
                                        ) {
                                            Icon(Icons.Default.DragHandle, "长按拖动排序", tint = Muted, modifier = Modifier.size(20.dp))
                                            Spacer(Modifier.width(8.dp))
                                            Text(dir.icon, fontSize = 18.sp)
                                            Spacer(Modifier.width(8.dp))
                                            Column(Modifier.weight(1f)) {
                                                Text(dir.name, color = White, fontWeight = FontWeight.Medium, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                                Text(dir.path, color = Muted, fontFamily = FontFamily.Monospace, fontSize = 10.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                            }
                                            IconButton(enabled = index > 0, onClick = { onMoveDirectory(latestHost, index, -index) }, modifier = Modifier.size(32.dp)) {
                                                Icon(Icons.Default.VerticalAlignTop, "置顶 ${dir.name}", tint = if (index > 0) Mint else Muted.copy(alpha = 0.35f), modifier = Modifier.size(18.dp))
                                            }
                                            IconButton(enabled = index > 0, onClick = { onMoveDirectory(latestHost, index, -1) }, modifier = Modifier.size(32.dp)) {
                                                Icon(Icons.Default.KeyboardArrowUp, "上移 ${dir.name}", tint = if (index > 0) White else Muted.copy(alpha = 0.35f))
                                            }
                                            IconButton(enabled = index < host.directories.lastIndex, onClick = { onMoveDirectory(latestHost, index, 1) }, modifier = Modifier.size(32.dp)) {
                                                Icon(Icons.Default.KeyboardArrowDown, "下移 ${dir.name}", tint = if (index < host.directories.lastIndex) White else Muted.copy(alpha = 0.35f))
                                            }
                                        }
                                    }
                                } else {
                                    ProjectRow(
                                        directory = dir, selectedAgent = selectedAgent,
                                        alreadyOpen = selectedAgent != null && findOpenWorkspaceSessionIndex(sessions, latestHost.id, dir, selectedAgent) >= 0,
                                        enabled = selectedAgent != null,
                                        onClick = { if (selectedAgent != null) onStartTask(latestHost, dir, selectedAgent) },
                                        modifier = dragModifier,
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
        Spacer(Modifier.height(24.dp))
        }
    }
}

@Composable
private fun NeonGlowBrandLogo(
    text: String = "REMOTE DEV",
    fontSize: TextUnit = 19.sp,
    letterSpacing: TextUnit = 1.4.sp,
    modifier: Modifier = Modifier,
) {
    val accent = Color(0xFF00F0FF)
    val highlight = Color(0xFFF4EAFF)
    val brand = Color(0xFFFF2EEC)
    val brush = remember {
        Brush.linearGradient(
            colors = listOf(accent, highlight, brand, accent)
        )
    }
    val shadow = remember {
        Shadow(
            color = accent.copy(alpha = 0.65f),
            offset = Offset.Zero,
            blurRadius = 6f,
        )
    }
    val style = remember(fontSize, letterSpacing) {
        TextStyle(
            brush = brush,
            fontSize = fontSize,
            fontWeight = FontWeight.ExtraBold,
            letterSpacing = letterSpacing,
            shadow = shadow,
        )
    }
    Text(
        text = text,
        maxLines = 1,
        modifier = modifier,
        style = style,
    )
}

@Composable
private fun ManageScreen(
    hosts: List<HostProfile>, selectedHost: HostProfile?, onBack: () -> Unit,
    onSelectHost: (HostProfile) -> Unit, onAddHost: () -> Unit,
    onEditHost: (HostProfile) -> Unit, onDeleteHost: (HostProfile) -> Unit,
    onAddDirectory: () -> Unit, onEditDirectory: (HostProfile, ProjectDirectory) -> Unit,
    onDeleteDirectory: (HostProfile, ProjectDirectory) -> Unit,
    onMoveDirectory: (HostProfile, Int, Int) -> Unit,
) {
    var visibleHostId by remember { mutableStateOf(selectedHost?.id.orEmpty()) }
    LaunchedEffect(selectedHost?.id) {
        if (selectedHost != null) visibleHostId = selectedHost.id
        else if (visibleHostId !in hosts.map { it.id }) visibleHostId = hosts.firstOrNull()?.id.orEmpty()
    }
    val visibleHost = hosts.firstOrNull { it.id == visibleHostId }
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp)) {
        Row(Modifier.fillMaxWidth().padding(top = 15.dp, bottom = 20.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onBack) { Icon(Icons.Default.ArrowBack, null, tint = White) }
            Column(Modifier.weight(1f)) {
                Text("主机与目录", color = White, fontSize = 18.sp, fontWeight = FontWeight.SemiBold)
                Text("编辑连接信息和常用开发路径", color = Muted, fontSize = 12.sp)
            }
        }
        Row(Modifier.fillMaxWidth().padding(bottom = 10.dp), verticalAlignment = Alignment.CenterVertically) {
            SectionTitle("主机列表", "${hosts.size} 台")
            Spacer(Modifier.weight(1f))
            IconButton(onClick = onAddHost, modifier = Modifier.size(36.dp)) { Icon(Icons.Default.Add, "添加主机", tint = Mint) }
        }
        if (hosts.isEmpty()) {
            Surface(color = Panel.copy(alpha = .7f), shape = RoundedCornerShape(15.dp), border = androidx.compose.foundation.BorderStroke(1.dp, Edge)) {
                Column(Modifier.fillMaxWidth().padding(15.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text("还没有主机", color = White, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                    Text("点击主机列表右上角的 + 添加 SSH 主机。", color = Muted, fontSize = 11.sp)
                }
            }
        } else {
            val hostRoutes by HostRouteResolver.routes.collectAsState()
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                hosts.forEach { host ->
                    val selected = visibleHostId == host.id
                    Surface(onClick = { visibleHostId = host.id; onSelectHost(host) }, color = if (selected) SelectedSurface else Panel,
                        shape = RoundedCornerShape(14.dp), border = androidx.compose.foundation.BorderStroke(1.dp, if (selected) Mint.copy(alpha = .65f) else Edge)) {
                        Row(Modifier.fillMaxWidth().padding(start = 12.dp, end = 5.dp, top = 7.dp, bottom = 7.dp), verticalAlignment = Alignment.CenterVertically) {
                            Text(if (selected) "◉" else "○", color = if (selected) Mint else Muted, fontSize = 17.sp)
                            Spacer(Modifier.width(6.dp))
                            Text(host.icon, fontSize = 20.sp, modifier = Modifier.padding(horizontal = 5.dp))
                            Column(Modifier.weight(1f).padding(start = 8.dp)) {
                                Text(host.name, color = White, fontWeight = FontWeight.Medium, fontSize = 13.sp)
                                val route = hostRoutes[host.id]
                                val hasLan = host.lanAddress.isNotBlank()
                                val hasExt = host.externalAddress.isNotBlank()
                                val isSingle = !hasLan || !hasExt || host.lanAddress.trim() == host.externalAddress.trim()
                                val routeDesc = when {
                                    route != null && route.reachable -> "${host.username} · ${if (isSingle) "" else if (route.isLan) "内网 " else "外网 "}${route.address}:${route.port}"
                                    route != null && !route.reachable -> "${host.username} · 离线 (${route.address}:${route.port})"
                                    isSingle -> "${host.username}@${host.address.ifBlank { host.lanAddress.ifBlank { host.externalAddress } }}:${host.port}"
                                    else -> "${host.username} · 优先内网 ${host.lanAddress}:${host.lanPort}"
                                }
                                val routeColor = when {
                                    route?.reachable == true -> if (route.isLan) Mint else Blue
                                    else -> Muted
                                }
                                Text(routeDesc, color = routeColor, fontFamily = FontFamily.Monospace, fontSize = 10.sp, maxLines = 1)
                            }
                            IconButton(onClick = { onEditHost(host) }) { Icon(Icons.Default.Edit, "编辑主机", tint = Muted, modifier = Modifier.size(18.dp)) }
                            IconButton(onClick = { onDeleteHost(host) }) { Icon(Icons.Default.DeleteOutline, "删除主机", tint = Muted, modifier = Modifier.size(19.dp)) }
                        }
                    }
                }
            }
        }
        visibleHost?.let { host ->
            Divider(color = Edge, modifier = Modifier.padding(top = 20.dp, bottom = 15.dp))
            Row(Modifier.fillMaxWidth().padding(bottom = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                SectionTitle("${host.name} · 开发目录", "${host.directories.size} 个")
                Spacer(Modifier.weight(1f))
                TextButton(onClick = onAddDirectory) {
                    Icon(Icons.Default.Add, null, tint = Mint, modifier = Modifier.size(17.dp))
                    Text("添加", color = Mint, fontSize = 12.sp)
                }
            }
            if (host.directories.isEmpty()) {
                EmptyRow("这个主机还没有目录", "保存项目路径后，就能从首页直接启动任务。", onAddDirectory, "添加目录")
            } else {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    host.directories.forEachIndexed { index, dir ->
                        key(dir.id) {
                            Surface(color = Panel, shape = RoundedCornerShape(14.dp), border = androidx.compose.foundation.BorderStroke(1.dp, Edge)) {
                                Row(Modifier.fillMaxWidth().padding(start = 13.dp, end = 4.dp, top = 7.dp, bottom = 7.dp), verticalAlignment = Alignment.CenterVertically) {
                                    Text(dir.icon, fontSize = 19.sp, modifier = Modifier.padding(horizontal = 4.dp))
                                    Column(Modifier.weight(1f).padding(start = 9.dp)) {
                                        Text(dir.name, color = White, fontWeight = FontWeight.Medium, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                        Text(dir.path, color = Muted, fontFamily = FontFamily.Monospace, fontSize = 10.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    }
                                    IconButton(enabled = index > 0, onClick = { onMoveDirectory(host, index, -index) }, modifier = Modifier.size(32.dp)) {
                                        Icon(Icons.Default.VerticalAlignTop, "置顶 ${dir.name}", tint = if (index > 0) Mint else Muted.copy(alpha = 0.35f), modifier = Modifier.size(18.dp))
                                    }
                                    IconButton(enabled = index > 0, onClick = { onMoveDirectory(host, index, -1) }, modifier = Modifier.size(32.dp)) {
                                        Icon(Icons.Default.KeyboardArrowUp, "上移 ${dir.name}", tint = if (index > 0) White else Muted.copy(alpha = 0.35f))
                                    }
                                    IconButton(enabled = index < host.directories.lastIndex, onClick = { onMoveDirectory(host, index, 1) }, modifier = Modifier.size(32.dp)) {
                                        Icon(Icons.Default.KeyboardArrowDown, "下移 ${dir.name}", tint = if (index < host.directories.lastIndex) White else Muted.copy(alpha = 0.35f))
                                    }
                                    IconButton(onClick = { onEditDirectory(host, dir) }) { Icon(Icons.Default.Edit, "编辑目录", tint = Muted, modifier = Modifier.size(17.dp)) }
                                    IconButton(onClick = { onDeleteDirectory(host, dir) }) { Icon(Icons.Default.DeleteOutline, "删除目录", tint = Muted, modifier = Modifier.size(18.dp)) }
                                }
                            }
                        }
                    }
                }
            }
        }
        Spacer(Modifier.height(26.dp))
    }
}

@Composable
private fun SectionTitle(title: String, trailing: String) {
    Text(title, color = White, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
    Spacer(Modifier.width(8.dp)); Text(trailing, color = Muted, fontSize = 11.sp)
}

@Composable
private fun ProjectRow(
    directory: ProjectDirectory,
    selectedAgent: AgentPreset?,
    alreadyOpen: Boolean = false,
    enabled: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Surface(onClick = onClick, enabled = enabled, modifier = modifier, color = Panel, shape = RoundedCornerShape(15.dp), border = androidx.compose.foundation.BorderStroke(1.dp, Edge)) {
        Row(Modifier.fillMaxWidth().padding(start = 13.dp, end = 12.dp, top = 12.dp, bottom = 12.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(40.dp).clip(RoundedCornerShape(12.dp)).background(PanelRaised), contentAlignment = Alignment.Center) { Text(directory.icon, fontSize = 20.sp) }
            Spacer(Modifier.width(11.dp))
            Column(Modifier.weight(1f)) {
                Text(directory.name, color = White, fontWeight = FontWeight.Medium, fontSize = 13.sp, maxLines = 1)
                Text(directory.path, color = Muted, fontFamily = FontFamily.Monospace, fontSize = 10.sp, maxLines = 1)
                if (selectedAgent != null) {
                    Row(
                        modifier = Modifier.padding(top = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        AgentMark(selectedAgent.icon, 12.dp)
                        Text(
                            if (alreadyOpen) "${selectedAgent.name} · 已打开" else "${selectedAgent.name} · 新建任务",
                            color = (if (alreadyOpen) Blue else Mint).copy(alpha = .88f),
                            fontSize = 10.sp,
                        )
                    }
                }
            }
            Icon(Icons.Default.ArrowForward, null, tint = if (enabled) Mint else Muted, modifier = Modifier.padding(start = 8.dp).size(18.dp))
        }
    }
}

@Composable
private fun EmptyRow(title: String, detail: String, action: () -> Unit, label: String) {
    Surface(color = Panel.copy(alpha = .7f), shape = RoundedCornerShape(15.dp), border = androidx.compose.foundation.BorderStroke(1.dp, Edge)) {
        Row(Modifier.fillMaxWidth().padding(15.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) { Text(title, color = White, fontSize = 13.sp, fontWeight = FontWeight.Medium); Text(detail, color = Muted, fontSize = 11.sp, modifier = Modifier.padding(top = 3.dp)) }
            TextButton(onClick = action) { Text(label, color = Mint, fontSize = 12.sp) }
        }
    }
}

@Composable
private fun OperationLogsScreen(
    logs: List<OperationLogEntry>,
    agents: List<AgentPreset>,
    openSessionIds: Set<String>,
    liveSessionTitles: Map<String, String> = emptyMap(),
    onBack: () -> Unit,
    onRefresh: () -> Unit,
    onRestore: (OperationLogEntry) -> Unit,
) {
    val formatter = remember { java.text.SimpleDateFormat("MM-dd HH:mm:ss", java.util.Locale.getDefault()) }
    Column(Modifier.fillMaxSize().padding(horizontal = 20.dp)) {
        Row(Modifier.fillMaxWidth().padding(top = 18.dp, bottom = 14.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onBack) {
                Icon(Icons.Default.ArrowBack, contentDescription = "返回", tint = White)
            }
            Text("历史记录", color = White, fontSize = 18.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            IconButton(onClick = onRefresh) {
                Icon(Icons.Default.Refresh, contentDescription = "同步日志", tint = Mint)
            }
        }
        if (logs.isEmpty()) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Text("暂无操作记录\n打开任意工作区会话后会自动记录并同步", color = Muted, textAlign = TextAlign.Center, fontSize = 13.sp)
            }
        } else {
            LazyColumn(verticalArrangement = Arrangement.spacedBy(12.dp), contentPadding = PaddingValues(bottom = 24.dp)) {
                items(logs.size, key = { logs[it].id }) { index ->
                    val entry = logs[index]
                    val isOpen = entry.sessionId.replace("-", "") in openSessionIds
                    val iconValue = entry.agentIcon.ifBlank {
                        agents.firstOrNull { it.id == entry.agentId }?.icon
                            ?: agents.firstOrNull { it.command == entry.agentCommand && it.name == entry.agentName }?.icon
                            ?: agents.firstOrNull { it.command == entry.agentCommand }?.icon
                            ?: "✳"
                    }
                    Surface(
                        color = if (isOpen) Mint.copy(alpha = 0.12f) else Panel,
                        shape = RoundedCornerShape(14.dp),
                        border = BorderStroke(1.dp, if (isOpen) Mint else Edge),
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Column(Modifier.padding(14.dp)) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Text(
                                    formatter.format(java.util.Date(entry.createdAt)),
                                    color = Mint,
                                    fontSize = 12.sp,
                                    fontWeight = FontWeight.SemiBold,
                                )
                                Spacer(Modifier.width(8.dp))
                                if (entry.client.isNotBlank()) {
                                    Text(
                                        entry.client.uppercase(),
                                        color = Blue,
                                        fontSize = 10.sp,
                                        fontWeight = FontWeight.Bold,
                                        modifier = Modifier
                                            .clip(RoundedCornerShape(6.dp))
                                            .background(Blue.copy(alpha = 0.14f))
                                            .padding(horizontal = 6.dp, vertical = 2.dp),
                                    )
                                }
                                if (isOpen) {
                                    Spacer(Modifier.width(6.dp))
                                    Text(
                                        "● 已打开",
                                        color = Mint,
                                        fontSize = 10.sp,
                                        fontWeight = FontWeight.Bold,
                                        modifier = Modifier
                                            .clip(RoundedCornerShape(6.dp))
                                            .background(Mint.copy(alpha = 0.14f))
                                            .padding(horizontal = 6.dp, vertical = 2.dp),
                                    )
                                }
                                Spacer(Modifier.weight(1f))
                                Text(
                                    if (entry.action == "resume") "回到现场" else "打开会话",
                                    color = Muted,
                                    fontSize = 11.sp,
                                )
                            }
                            Spacer(Modifier.height(6.dp))
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                AgentMark(iconValue, 20.dp)
                                val normalizedSid = entry.sessionId.replace("-", "").lowercase()
                                val fullTitle = liveSessionTitles[normalizedSid]?.takeIf { it.isNotBlank() && entry.titleSource != "manual" }
                                    ?: entry.sessionName.ifBlank { "${entry.agentName.ifBlank { entry.agentCommand }} · ${entry.directoryName.ifBlank { entry.directoryPath }}" }
                                Text(
                                    fullTitle,
                                    color = White,
                                    fontSize = 14.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    modifier = Modifier.weight(1f),
                                )
                            }
                            Spacer(Modifier.height(4.dp))
                            Text(
                                "主机: ${entry.hostName}  ·  ${entry.agentName.ifBlank { entry.agentCommand }}  ·  目录: ${entry.directoryPath}",
                                color = Muted,
                                fontSize = 12.sp,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            Spacer(Modifier.height(10.dp))
                            Row(Modifier.fillMaxWidth().padding(end = 6.dp), horizontalArrangement = Arrangement.End) {
                                Button(
                                    onClick = { onRestore(entry) },
                                    modifier = Modifier.height(26.dp),
                                    contentPadding = PaddingValues(horizontal = 10.dp, vertical = 0.dp),
                                    colors = ButtonDefaults.buttonColors(containerColor = Mint, contentColor = Ink),
                                ) {
                                    Icon(Icons.Default.PlayArrow, contentDescription = null, modifier = Modifier.size(16.dp))
                                    Spacer(Modifier.width(4.dp))
                                    Text(if (isOpen) "切到会话" else "回到现场", fontSize = 12.sp, fontWeight = FontWeight.Bold)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun AgentsScreen(
    agents: List<AgentPreset>, onBack: () -> Unit, onAdd: () -> Unit, onEdit: (AgentPreset) -> Unit,
    onDelete: (AgentPreset) -> Unit, onMove: (Int, Int) -> Unit,
) {
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp)) {
        Row(Modifier.fillMaxWidth().padding(top = 18.dp, bottom = 22.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onBack) { Icon(Icons.Default.ArrowBack, null, tint = White) }
            Column(Modifier.weight(1f)) { Text("编辑开发者", color = White, fontSize = 18.sp, fontWeight = FontWeight.SemiBold); Text("名称、图标和启动命令都可自定义", color = Muted, fontSize = 12.sp) }
            IconButton(onClick = onAdd) { Icon(Icons.Default.Add, null, tint = Mint) }
        }
        Text("已配置 ${agents.size} 个", color = Muted, fontSize = 12.sp, modifier = Modifier.padding(bottom = 10.dp))
        Column(verticalArrangement = Arrangement.spacedBy(9.dp)) {
            agents.forEachIndexed { index, agent ->
                Surface(color = Panel, shape = RoundedCornerShape(15.dp), border = androidx.compose.foundation.BorderStroke(1.dp, Edge)) {
                    Row(Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 13.dp), verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.size(39.dp).clip(RoundedCornerShape(12.dp)).background(PanelRaised), contentAlignment = Alignment.Center) {
                            AgentMark(agent.icon, 24.dp)
                        }
                        Spacer(Modifier.width(11.dp))
                        Column(Modifier.weight(1f)) { Text(agent.name, color = White, fontWeight = FontWeight.Medium, fontSize = 14.sp); Text(agent.command, color = Mint, fontFamily = FontFamily.Monospace, fontSize = 11.sp, maxLines = 2, overflow = TextOverflow.Ellipsis) }
                        IconButton(enabled = index > 0, onClick = { onMove(index, -1) }, modifier = Modifier.size(32.dp)) {
                            Icon(Icons.Default.KeyboardArrowUp, "上移 ${agent.name}")
                        }
                        IconButton(enabled = index < agents.lastIndex, onClick = { onMove(index, 1) }, modifier = Modifier.size(32.dp)) {
                            Icon(Icons.Default.KeyboardArrowDown, "下移 ${agent.name}")
                        }
                        IconButton(onClick = { onEdit(agent) }) { Icon(Icons.Default.Edit, null, tint = Muted, modifier = Modifier.size(18.dp)) }
                        IconButton(onClick = { onDelete(agent) }) { Icon(Icons.Default.DeleteOutline, null, tint = Muted, modifier = Modifier.size(19.dp)) }
                    }
                }
            }
            if (agents.isEmpty()) EmptyRow("添加开发者", "命令会在所选开发目录中启动。", onAdd, "添加")
        }
    }
}

@Composable
private fun TerminalWorkspace(
    sessions: List<TerminalSessionState>, initialIndex: Int, onPageSelected: (Int) -> Unit,
    onBack: () -> Unit, onNewTask: () -> Unit, onCloseTask: (Int) -> Unit,
    onRenameTask: (TerminalSessionState) -> Unit,
) {
    if (sessions.isEmpty()) return
    val pager = rememberPagerState(initialPage = initialIndex.coerceIn(0, sessions.lastIndex), pageCount = { sessions.size })
    val sessionIds = sessions.map { it.task.id }
    var pagerReady by remember(sessionIds) { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    // Pager may briefly retain a removed page index while it reconciles the new count.
    val fallbackSession = sessions.getOrNull(initialIndex.coerceIn(0, sessions.lastIndex)) ?: sessions.lastOrNull() ?: return
    val currentSession = sessions.getOrNull(pager.currentPage) ?: fallbackSession
    val context = LocalContext.current
    var showUploadDialog by remember { mutableStateOf(false) }
    var isUploading by remember { mutableStateOf(false) }
    var uploadPrompt by remember { mutableStateOf("") }

    fun processUpload(uri: Uri, isImage: Boolean, prompt: String) {
        if (!currentSession.status.startsWith("已连接") && !currentSession.controller.isConnected()) {
            Toast.makeText(context, "无法发送图片或文件：请先等待该终端连接成功", Toast.LENGTH_SHORT).show()
            return
        }
        scope.launch(Dispatchers.IO) {
            try {
                isUploading = true
                var displayName = if (isImage) "image.png" else "file"
                var fileSize = -1L
                context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val nameIdx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        if (nameIdx >= 0) displayName = cursor.getString(nameIdx) ?: displayName
                        val sizeIdx = cursor.getColumnIndex(OpenableColumns.SIZE)
                        if (sizeIdx >= 0) fileSize = cursor.getLong(sizeIdx)
                    }
                }
                if (fileSize > 20 * 1024 * 1024) {
                    withContext(Dispatchers.Main) {
                        Toast.makeText(context, "文件超过 20 MB，无法上传", Toast.LENGTH_LONG).show()
                        isUploading = false
                    }
                    return@launch
                }
                val bytes = context.contentResolver.openInputStream(uri)?.use { it.readBytes() }
                    ?: throw java.io.IOException("无法读取文件内容")
                if (bytes.isEmpty()) {
                    withContext(Dispatchers.Main) {
                        Toast.makeText(context, "文件内容为空", Toast.LENGTH_SHORT).show()
                        isUploading = false
                    }
                    return@launch
                }
                if (bytes.size > 20 * 1024 * 1024) {
                    withContext(Dispatchers.Main) {
                        Toast.makeText(context, "文件超过 20 MB，无法上传", Toast.LENGTH_LONG).show()
                        isUploading = false
                    }
                    return@launch
                }
                val remotePath = currentSession.controller.uploadRemoteFile(bytes, displayName, isImage)
                withContext(Dispatchers.Main) {
                    isUploading = false
                    val companionText = prompt.trim().replace(Regex("\\s+"), " ")
                    if (isImage) {
                        val instruction = "请查看这张图片：$remotePath"
                        currentSession.controller.send((if (companionText.isBlank()) instruction else "$companionText $instruction") + "\r")
                    } else {
                        val escapedName = displayName.replace("'", "'\\''")
                        val escapedPath = remotePath.replace("'", "'\\''")
                        val instruction = "请查看文件 '$escapedName'，路径：'$escapedPath'"
                        currentSession.controller.send((if (companionText.isBlank()) instruction else "$companionText $instruction") + "\r")
                    }
                    Toast.makeText(context, if (isImage) "图片已上传并发送给 Agent" else "文件已上传并发送给 Agent", Toast.LENGTH_SHORT).show()
                }
            } catch (e: Exception) {
                withContext(Dispatchers.Main) {
                    isUploading = false
                    Toast.makeText(context, "上传失败: ${e.message}", Toast.LENGTH_LONG).show()
                }
            }
        }
    }

    val imagePickerLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.GetContent()
    ) { uri: Uri? ->
        if (uri != null) processUpload(uri, isImage = true, prompt = uploadPrompt)
    }

    val filePickerLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.GetContent()
    ) { uri: Uri? ->
        if (uri != null) processUpload(uri, isImage = false, prompt = uploadPrompt)
    }

    LaunchedEffect(sessionIds) {
        pagerReady = false
        pager.scrollToPage(initialIndex.coerceIn(0, sessions.lastIndex))
        pagerReady = true
    }
    LaunchedEffect(pager.currentPage, sessions.size, pagerReady) {
        if (pagerReady && pager.currentPage in sessions.indices) onPageSelected(pager.currentPage)
    }
    Column(Modifier.fillMaxSize().background(Ink)) {
        Row(Modifier.fillMaxWidth().padding(start = 5.dp, end = 10.dp, top = 5.dp, bottom = 5.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onBack, modifier = Modifier.size(42.dp)) { Icon(Icons.Default.ArrowBack, null, tint = White, modifier = Modifier.size(20.dp)) }
            Column(Modifier.weight(1f)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("${currentSession.task.host.icon}  ${currentSession.task.host.name}", color = White, fontWeight = FontWeight.SemiBold, fontSize = 13.sp, maxLines = 1, modifier = Modifier.weight(1f, fill = false))
                    Spacer(Modifier.width(8.dp))
                    Text(currentSession.status, color = statusTint(currentSession.status), fontSize = 10.sp, maxLines = 1)
                }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("${currentSession.task.directory.icon}  ", color = Muted, fontSize = 10.sp, maxLines = 1)
                    if (currentSession.task.directory.name.isNotBlank()) {
                        Text("${currentSession.task.directory.name}  ·  ", color = White.copy(alpha = 0.78f), fontSize = 10.sp, maxLines = 1)
                    }
                    Text(currentSession.task.directory.path, color = Muted, fontSize = 10.sp, maxLines = 1,
                        overflow = TextOverflow.StartEllipsis, modifier = Modifier.weight(1f, fill = false))
                    Text("  ·  ", color = Muted, fontSize = 10.sp)
                    AgentMark(currentSession.task.agent.icon, 12.dp)
                    Spacer(Modifier.width(4.dp))
                    Text(currentSession.task.agent.name, color = Muted, fontSize = 10.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
            IconButton(
                onClick = { uploadPrompt = ""; showUploadDialog = true },
                enabled = !isUploading,
                modifier = Modifier.size(40.dp)
            ) {
                if (isUploading) {
                    CircularProgressIndicator(color = Mint, modifier = Modifier.size(20.dp), strokeWidth = 2.dp)
                } else {
                    Icon(Icons.Default.FileUpload, "上传图片或文件", tint = Mint)
                }
            }
        }
        Divider(color = Edge)
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 10.dp, vertical = 6.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp)
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(44.dp)
                    .horizontalScroll(rememberScrollState())
                    .padding(horizontal = 8.dp),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                sessions.forEachIndexed { originalIndex, session ->
                    val selected = originalIndex == pager.currentPage
                    SessionTab(
                        session = session,
                        selected = selected,
                        onClick = { scope.launch { pager.animateScrollToPage(originalIndex) } },
                        onRename = { onRenameTask(session) },
                        onClose = { onCloseTask(originalIndex) },
                        modifier = Modifier.widthIn(min = 145.dp, max = 220.dp),
                    )
                }
            }
        }
        HorizontalPager(
            state = pager,
            modifier = Modifier.weight(1f),
            userScrollEnabled = false,
            beyondViewportPageCount = (sessions.size - 1).coerceIn(0, 4),
            key = { sessions.getOrNull(it)?.task?.id ?: "removed-$it" },
        ) { page ->
            TerminalPage(sessions.getOrNull(page) ?: currentSession, page == pager.currentPage)
        }
    }

    if (showUploadDialog) {
        AlertDialog(
            onDismissRequest = { showUploadDialog = false },
            containerColor = Panel,
            title = { Text("发送图片或文件给 Agent", color = White, fontWeight = FontWeight.SemiBold, fontSize = 16.sp) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text(
                        "文件将上传至远端 ~/.remote-dev-terminal/ 目录，并将路径发送给当前终端。最大支持 20 MB。",
                        color = Muted,
                        fontSize = 12.sp
                    )
                    Surface(
                        onClick = {
                            showUploadDialog = false
                            imagePickerLauncher.launch("image/*")
                        },
                        color = PanelRaised,
                        shape = RoundedCornerShape(10.dp),
                        border = BorderStroke(1.dp, Edge),
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Row(
                            modifier = Modifier.padding(horizontal = 14.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp)
                        ) {
                            Icon(Icons.Default.Image, contentDescription = null, tint = Mint, modifier = Modifier.size(22.dp))
                            Column {
                                Text("上传本地图片", color = White, fontWeight = FontWeight.Medium, fontSize = 14.sp)
                                Text("支持 PNG、JPEG、WEBP 等常见格式", color = Muted, fontSize = 11.sp)
                            }
                        }
                    }
                    Surface(
                        onClick = {
                            showUploadDialog = false
                            filePickerLauncher.launch("*/*")
                        },
                        color = PanelRaised,
                        shape = RoundedCornerShape(10.dp),
                        border = BorderStroke(1.dp, Edge),
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Row(
                            modifier = Modifier.padding(horizontal = 14.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp)
                        ) {
                            Icon(Icons.Default.AttachFile, contentDescription = null, tint = Blue, modifier = Modifier.size(22.dp))
                            Column {
                                Text("上传本地文件", color = White, fontWeight = FontWeight.Medium, fontSize = 14.sp)
                                Text("支持代码、文本、压缩包等任意格式", color = Muted, fontSize = 11.sp)
                            }
                        }
                    }
                    OutlinedTextField(
                        value = uploadPrompt,
                        onValueChange = { uploadPrompt = it },
                        modifier = Modifier.fillMaxWidth(),
                        label = { Text("附带说明（可选）") },
                        placeholder = { Text("输入要和图片或文件一起发送的内容") },
                        maxLines = 3,
                        enabled = !isUploading,
                    )
                }
            },
            confirmButton = {},
            dismissButton = {
                TextButton(onClick = { showUploadDialog = false }) {
                    Text("取消", color = Muted)
                }
            }
        )
    }
}

@Composable
private fun SessionTab(
    session: TerminalSessionState,
    selected: Boolean,
    onClick: () -> Unit,
    onRename: () -> Unit,
    onClose: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val transition = rememberInfiniteTransition(label = "activity")
    val pulse by transition.animateFloat(0.35f, 1f, infiniteRepeatable(tween(650), RepeatMode.Reverse), label = "pulse")
    val color = when { session.needsAction -> Coral; selected -> Mint; session.unread -> Blue; else -> statusTint(session.status) }
    Surface(
        onClick = onClick,
        color = if (selected) PanelRaised else Panel,
        shape = CircleShape,
        border = androidx.compose.foundation.BorderStroke(1.dp, if (selected) color.copy(alpha = .7f) else Edge),
        modifier = modifier,
    ) {
        Row(Modifier.padding(start = 10.dp, end = 5.dp, top = 6.dp, bottom = 6.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Box(Modifier.size(7.dp).alpha(if (session.isStreaming) pulse else 1f).background(color, CircleShape))
            AgentMark(session.task.agent.icon, 14.dp)
            Text(
                sessionDisplayLabel(session.task),
                color = if (selected) White else Muted,
                fontSize = 11.sp,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = if (modifier != Modifier) Modifier.weight(1f) else Modifier,
            )
            IconButton(onClick = onRename, modifier = Modifier.size(20.dp)) { Icon(Icons.Default.Edit, "编辑实例名称", tint = Muted, modifier = Modifier.size(12.dp)) }
            IconButton(onClick = onClose, modifier = Modifier.size(20.dp)) { Icon(Icons.Default.Close, null, tint = Muted, modifier = Modifier.size(13.dp)) }
        }
    }
}

@Composable
private fun HourlyQuotaLabel(quota: List<QuotaWindow>?, compact: Boolean = false) {
    val hourly = quota.hourlyQuota()
    QuotaBattery(quotaPeriod(hourly?.minutes ?: 300), hourly?.remainingPercent, compact = compact)
}

@Composable
private fun QuotaBattery(period: String, percent: Int?, compact: Boolean = false) {
    val fill = when {
        percent == null -> Color.Transparent
        percent < 5 -> Coral
        percent < 20 -> Color(0xFFFF9E20)
        else -> Mint
    }
    val description = if (compact) Modifier.clearAndSetSemantics {
        contentDescription = "${period}剩余额度 ${percent?.let { "$it%" } ?: "未知"}"
    } else Modifier
    Row(description, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        if (!compact) Text(period, color = Muted, fontSize = 10.sp, maxLines = 1)
        Row(verticalAlignment = Alignment.CenterVertically) {
            Surface(
                modifier = Modifier.size(19.dp, 11.dp),
                shape = RoundedCornerShape(3.dp),
                border = androidx.compose.foundation.BorderStroke(1.dp, Muted),
                color = Ink,
            ) {
                Box(Modifier.fillMaxSize().padding(2.dp)) {
                    Box(Modifier.fillMaxWidth((percent ?: 0).coerceIn(0, 100) / 100f)
                        .height(7.dp).background(fill, RoundedCornerShape(1.dp)))
                }
            }
            Box(Modifier.size(3.dp, 5.dp).background(Muted, RoundedCornerShape(1.dp)))
        }
        if (compact) {
            QuotaNumber(percent?.toString() ?: "--", columns = 3, color = White)
        } else {
            Text(percent?.let { "$it%" } ?: "--", color = White, fontSize = 10.sp, maxLines = 1)
        }
    }
}

@Composable
private fun QuotaNumber(value: String, columns: Int, color: Color, modifier: Modifier = Modifier) {
    val style = TextStyle(fontFamily = FontFamily.Monospace, fontSize = 10.sp, textAlign = TextAlign.End)
    val width = rememberTextMeasurer().measure("0".repeat(columns), style, maxLines = 1).size.width
    Text(value, modifier.width(with(LocalDensity.current) { width.toDp() }), color = color, style = style,
        maxLines = 1, overflow = TextOverflow.Ellipsis)
}

@Composable
private fun AgentSelectorGrid(
    agents: List<AgentPreset>,
    selectedAgent: AgentPreset?,
    host: HostProfile,
    quotaFor: (HostProfile, AgentPreset) -> List<QuotaWindow>?,
    onSelectAgent: (AgentPreset) -> Unit,
) {
    Column(
        modifier = Modifier.fillMaxWidth().selectableGroup(),
        verticalArrangement = Arrangement.spacedBy(homeCardGridGap),
    ) {
        agents.chunked(2).forEach { rowAgents ->
            Row(
                modifier = Modifier.fillMaxWidth().height(IntrinsicSize.Min),
                horizontalArrangement = Arrangement.spacedBy(homeCardGridGap),
            ) {
                rowAgents.forEach { agent ->
                    val selected = selectedAgent?.id == agent.id
                    val supportsQuota = quotaExecutable(agent.command) != null
                    Surface(
                        color = if (selected) SelectedSurface else Panel,
                        shape = RoundedCornerShape(12.dp),
                        border = BorderStroke(
                            width = if (selected) 1.5.dp else 1.dp,
                            color = if (selected) Mint else Edge,
                        ),
                        modifier = Modifier
                            .weight(1f)
                            .fillMaxHeight()
                            .clip(RoundedCornerShape(12.dp))
                            .selectable(
                                selected = selected,
                                role = Role.RadioButton,
                                onClick = { onSelectAgent(agent) },
                            ),
                    ) {
                        Column(
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 10.dp, vertical = 9.dp),
                            verticalArrangement = Arrangement.spacedBy(5.dp),
                        ) {
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                                AgentMark(agent.icon, 14.dp)
                                Text(
                                    agent.name,
                                    color = if (selected) White else Muted,
                                    fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                                    fontSize = 12.sp,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            if (supportsQuota) {
                                AgentQuotaDetails(quotaFor(host, agent))
                            }
                        }
                    }
                }
                if (rowAgents.size == 1) {
                    Spacer(Modifier.weight(1f))
                }
            }
        }
    }
}

@Composable
private fun AgentQuotaDetails(quota: List<QuotaWindow>?) {
    val hourly = quota.hourlyQuota()
    val weekly = quota?.firstOrNull { it.minutes == 10080 }
    val remaining = weekly?.resetsAt?.minus(java.time.Instant.now().epochSecond)
    val reset = when {
        remaining == null -> "--"
        remaining in 1L until 86_400L -> "<1"
        else -> (remaining / 86_400L).coerceAtLeast(0).toString()
    }
    val resetText = if (remaining == null) "--" else "${reset}天"
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        QuotaBattery(quotaPeriod(hourly?.minutes ?: 300), hourly?.remainingPercent, compact = true)
        QuotaBattery("周", weekly?.remainingPercent, compact = true)
        Text(
            resetText,
            color = Muted,
            fontFamily = FontFamily.Monospace,
            fontSize = 10.sp,
            maxLines = 1,
            modifier = Modifier.clearAndSetSemantics {
                contentDescription = "周额度重置 ${if (remaining == null) "未知" else "${reset}天"}"
            },
        )
    }
}

private data class TerminalSelection(
    val rows: List<List<TerminalCell>>,
    val firstRow: Float,
    val anchorRow: Int,
    val anchorColumn: Int,
    val endRow: Int,
    val endColumn: Int,
)

@Composable
private fun TerminalPage(session: TerminalSessionState, isCurrent: Boolean) {
    val scope = rememberCoroutineScope()
    val screen by session.buffer.screen.collectAsState()
    val scrollback by session.buffer.scrollback.collectAsState()
    val scrollbackBase by session.buffer.scrollbackBase.collectAsState()
    val terminalCursor by session.buffer.cursor.collectAsState()
    val density = LocalDensity.current
    val keyboardVisible = WindowInsets.ime.getBottom(density) > 0
    val context = LocalContext.current
    val inputMethodManager = remember(context) { context.getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager }
    var terminalViewport by remember(session.task.id) { mutableStateOf(androidx.compose.ui.unit.IntSize.Zero) }
    var inputView by remember(session.task.id) { mutableStateOf<EditText?>(null) }
    var resetInput by remember(session.task.id) { mutableStateOf<(() -> Unit)?>(null) }
    var selection by remember(session.task.id) { mutableStateOf<TerminalSelection?>(null) }
    var selectionMenu by remember(session.task.id) { mutableStateOf(false) }
    var ctrlArmed by remember(session.task.id) { mutableStateOf(false) }
    var shiftArmed by remember(session.task.id) { mutableStateOf(false) }
    var altArmed by remember(session.task.id) { mutableStateOf(false) }
    var scrollbackTopRow by remember(session.task.id) { mutableStateOf<Float?>(null) }
    var observedScrollbackBase by remember(session.task.id) { mutableStateOf(0L) }
    val lineHeightPx = 16.3f * density.density
    val gestureVisibleRows = (terminalViewport.height / lineHeightPx).toInt().coerceIn(8, 100)
    val allRows = remember(scrollback, screen) { scrollback + screen }
    val liveFirstVisibleRow = (allRows.size - gestureVisibleRows).coerceAtLeast(0)
    val latestLiveFirstVisibleRow by rememberUpdatedState(liveFirstVisibleRow)
    val latestAllRows by rememberUpdatedState(allRows)
    val latestTerminalViewport by rememberUpdatedState(terminalViewport)
    val latestScrollbackTopRow by rememberUpdatedState(scrollbackTopRow)
    LaunchedEffect(liveFirstVisibleRow) {
        scrollbackTopRow = scrollbackTopRow?.let { if (it >= liveFirstVisibleRow) null else it }
    }
    LaunchedEffect(scrollbackBase) {
        val discardedRows = (scrollbackBase - observedScrollbackBase).coerceAtLeast(0).toInt()
        if (discardedRows > 0) {
            scrollbackTopRow = scrollbackTopRow?.minus(discardedRows)?.coerceAtLeast(0f)
        }
        observedScrollbackBase = scrollbackBase
    }
    LaunchedEffect(session.task.id, isCurrent) {
        if (isCurrent) inputView?.requestFocus()
    }
    val showKeyboard: () -> Unit = {
        inputView?.let { view ->
            view.requestFocus()
            view.post { inputMethodManager.showSoftInput(view, InputMethodManager.SHOW_IMPLICIT) }
        }
    }
    val charWidthPx = remember(density.density) {
        Paint(Paint.ANTI_ALIAS_FLAG).apply {
            textSize = 12f * density.density
            typeface = Typeface.create("monospace", Typeface.NORMAL)
        }.measureText("M").coerceAtLeast(1f)
    }
    fun selectionPosition(position: androidx.compose.ui.geometry.Offset, firstRow: Float, rows: List<List<TerminalCell>>): Pair<Int, Int> {
        val row = (firstRow + position.y / lineHeightPx).toInt().coerceIn(0, (rows.size - 1).coerceAtLeast(0))
        val column = (position.x / charWidthPx).toInt().coerceIn(0, ((rows.getOrNull(row)?.size ?: 1) - 1).coerceAtLeast(0))
        return row to column
    }
    val viewportColumns = (terminalViewport.width / charWidthPx).toInt().coerceIn(24, 200)
    val viewportRows = (terminalViewport.height / lineHeightPx).toInt().coerceIn(8, 100)
    // Keep the remote grid stable while the keyboard moves; only resize when
    // the terminal character grid dimensions actually change.
    LaunchedEffect(session.task.id, viewportColumns, viewportRows, terminalViewport.width > 0 && terminalViewport.height > 0) {
        if (terminalViewport.width > 0 && terminalViewport.height > 0) {
            kotlinx.coroutines.delay(220)
            session.buffer.resize(viewportColumns, viewportRows)
            session.controller.resize(viewportColumns, viewportRows)
        }
    }

    var wheelRemainder by remember(session.task.id) { mutableStateOf(0f) }
    var wheelPosition by remember(session.task.id) { mutableStateOf(androidx.compose.ui.geometry.Offset.Zero) }
    val terminalScroll = rememberScrollableState { delta ->
        if (!isCurrent) return@rememberScrollableState 0f
        val liveTop = latestLiveFirstVisibleRow.toFloat()
        val currentTop = (latestScrollbackTopRow ?: liveTop).coerceIn(0f, liveTop)
        val charWidth = Paint().apply {
            textSize = 12f * density.density
            typeface = Typeface.create("monospace", Typeface.NORMAL)
        }.measureText("M").coerceAtLeast(1f)
        val column = (wheelPosition.x / charWidth).toInt() + 1
        val row = (wheelPosition.y / lineHeightPx).toInt() + 1
        val codex = codexExecutable(session.task.agent.command) != null
        val wheel = session.buffer.mouseWheelSequence(delta > 0, column, row)
        if ((codex || wheel != null || session.buffer.isAlternateScreen()) && latestScrollbackTopRow == null) {
            wheelRemainder += delta
            // Arrow keys navigate the prompt's input history in agent TUIs. When
            // mouse reporting is unavailable, use page keys to scroll their transcript.
            val scrollStep = if (!codex && wheel != null) lineHeightPx else lineHeightPx * 2
            while (kotlin.math.abs(wheelRemainder) >= scrollStep) {
                val up = wheelRemainder > 0
                val page = if (up) "\u001b[5~" else "\u001b[6~"
                if (codex) {
                    // Ordinary input also cancels any stale tmux copy mode.
                    session.controller.send(page)
                } else {
                    session.controller.sendScroll(session.buffer.mouseWheelSequence(up, column, row) ?: page)
                }
                wheelRemainder += if (up) -scrollStep else scrollStep
            }
            delta
        } else {
            wheelRemainder = 0f
            val nextTop = (currentTop - delta / lineHeightPx).coerceIn(0f, liveTop)
            scrollbackTopRow = if (nextTop >= liveTop) null else nextTop
            (currentTop - nextTop) * lineHeightPx
        }
    }
    Column(Modifier.fillMaxSize().padding(horizontal = 8.dp, vertical = 5.dp)) {
        Box(Modifier.weight(1f).fillMaxWidth().background(Color(0xFF070B10))) {
            Canvas(
                Modifier
                    .fillMaxSize()
                    .onSizeChanged { terminalViewport = it }
                    .pointerInput(session.task.id) {
                        awaitPointerEventScope {
                            while (true) {
                                val event = awaitPointerEvent()
                                event.changes.firstOrNull()?.let { wheelPosition = it.position }
                            }
                        }
                    }
                    .scrollable(terminalScroll, Orientation.Vertical, enabled = isCurrent && selection == null)
                    .pointerInput(isCurrent, inputView, allRows, scrollbackTopRow, terminalViewport, selection) {
                        detectTapGestures(
                            onTap = { position ->
                                if (isCurrent) {
                                    if (selection == null && scrollbackTopRow == null) {
                                        val first = (allRows.size - terminalViewport.height / lineHeightPx).coerceAtLeast(0f)
                                        val row = (first + position.y / lineHeightPx).toInt() - scrollback.size
                                        val column = (position.x / charWidthPx).toInt()
                                        if (row in screen.indices && column in 0 until viewportColumns) {
                                            session.buffer.mouseClickSequence(column + 1, row + 1)?.let {
                                                resetInput?.invoke()
                                                session.controller.send(it)
                                            }
                                        }
                                    }
                                    selection = null; selectionMenu = false; showKeyboard()
                                }
                            },
                        )
                    }
                    .pointerInput(isCurrent, terminalViewport) {
                        if (isCurrent) detectDragGesturesAfterLongPress(
                            onDragStart = { position ->
                                val rows = latestAllRows
                                if (rows.isNotEmpty()) {
                                    val first = (latestScrollbackTopRow ?: (rows.size - latestTerminalViewport.height / lineHeightPx).coerceAtLeast(0f))
                                    val (row, col) = selectionPosition(position, first, rows)
                                    selection = TerminalSelection(rows, first, row, col, row, col)
                                    selectionMenu = true
                                }
                            },
                            onDrag = { change, _ ->
                                selection?.let { current ->
                                    val (row, col) = selectionPosition(change.position, current.firstRow, current.rows)
                                    selection = current.copy(endRow = row, endColumn = col)
                                    change.consume()
                                }
                            },
                        )
                    },
            ) {
                val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    textSize = 12f * density.density
                    typeface = Typeface.create("monospace", Typeface.NORMAL)
                }
                val charWidth = paint.measureText("M").coerceAtLeast(1f)
                val lineHeight = lineHeightPx
                val visibleCols = (size.width / charWidth).toInt().coerceIn(24, 200)
                val visibleRows = (size.height / lineHeight).toInt().coerceIn(8, 100)
                // Anchor the live screen to the moving bottom edge at pixel precision.
                val selected = selection
                val displayRows = selected?.rows ?: allRows
                val liveFirstRow = (displayRows.size - size.height / lineHeight).coerceAtLeast(0f)
                val firstVisibleRow = selected?.firstRow ?: (scrollbackTopRow ?: liveFirstRow).coerceIn(0f, liveFirstRow)
                val firstVisibleIndex = firstVisibleRow.toInt()
                drawIntoCanvas { canvas ->
                    val native = canvas.nativeCanvas
                    val lastVisibleRow = minOf(displayRows.size, firstVisibleIndex + visibleRows + 2)
                    for (screenRow in firstVisibleIndex until lastVisibleRow) {
                        val drawRow = screenRow - firstVisibleRow
                        val line = displayRows[screenRow]
                        for (c in 0 until minOf(line.size, visibleCols)) {
                            val cell = line[c]
                            if (cell.background != 0) {
                                paint.color = android.graphics.Color.parseColor("#" + terminalColor(cell.background).toString(16).takeLast(6))
                                native.drawRect(c * charWidth, drawRow * lineHeight, (c + 1) * charWidth, (drawRow + 1) * lineHeight, paint)
                            }
                        }
                        if (selected != null) {
                            val a = selected.anchorRow * viewportColumns + selected.anchorColumn
                            val b = selected.endRow * viewportColumns + selected.endColumn
                            val start = minOf(a, b)
                            val end = maxOf(a, b)
                            paint.color = Blue.copy(alpha = .45f).toArgb()
                            for (c in 0 until minOf(line.size, visibleCols)) {
                                if (screenRow * viewportColumns + c in start..end)
                                    native.drawRect(c * charWidth, drawRow * lineHeight, (c + 1) * charWidth, (drawRow + 1) * lineHeight, paint)
                            }
                        }
                        // Paint the whole row's background first: a wide glyph extends
                        // into the following cell, whose background must not cover it.
                        for (c in 0 until minOf(line.size, visibleCols)) {
                            val cell = line[c]
                            if (cell.text.isNotEmpty() && cell.text != " ") {
                                paint.color = terminalColor(cell.foreground).toInt()
                                native.drawText(cell.text, c * charWidth, (drawRow + 1) * lineHeight - 2f, paint)
                            }
                        }
                    }
                    val cursorDisplayRow = scrollback.size + terminalCursor.row - firstVisibleRow
                    if (selected == null && terminalCursor.visible && terminalCursor.column < visibleCols && cursorDisplayRow > -1f && cursorDisplayRow * lineHeight < size.height) {
                        val left = terminalCursor.column * charWidth
                        val top = cursorDisplayRow * lineHeight
                        paint.color = Mint.copy(alpha = .72f).toArgb()
                        native.drawRect(left, top, left + charWidth, top + lineHeight, paint)
                        val cursorCell = screen.getOrNull(terminalCursor.row)?.getOrNull(terminalCursor.column)
                        if (cursorCell != null && cursorCell.text.isNotBlank()) {
                            paint.color = Ink.toArgb()
                            native.drawText(cursorCell.text, left, top + lineHeight - 2f, paint)
                        }
                    }
                }
            }
            if (selectionMenu && selection != null) {
                Row(Modifier.align(Alignment.TopCenter).background(PanelRaised, RoundedCornerShape(8.dp)).padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                    TextButton(onClick = {
                        val current = selection ?: return@TextButton
                        val a = current.anchorRow * viewportColumns + current.anchorColumn
                        val b = current.endRow * viewportColumns + current.endColumn
                        val start = minOf(a, b); val end = maxOf(a, b)
                        val text = (start / viewportColumns..end / viewportColumns).joinToString("\n") { row ->
                            val cells = current.rows.getOrNull(row).orEmpty()
                            val left = if (row == start / viewportColumns) start % viewportColumns else 0
                            val right = if (row == end / viewportColumns) end % viewportColumns + 1 else cells.size
                            cells.subList(left.coerceIn(0, cells.size), right.coerceIn(left.coerceIn(0, cells.size), cells.size)).joinToString("") { it.text }.trimEnd()
                        }
                        val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                        clipboard.setPrimaryClip(ClipData.newPlainText("终端文本", text))
                        selection = null; selectionMenu = false
                    }) { Text("复制") }
                    TextButton(onClick = {
                        val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                        val clip = clipboard.primaryClip
                        val text = if (clip != null && clip.itemCount > 0) clip.getItemAt(0).coerceToText(context)?.toString().orEmpty() else ""
                    if (text.isNotEmpty()) { resetInput?.invoke(); session.controller.send(session.buffer.pasteSequence(text)); session.clearAttention() }
                        selection = null; selectionMenu = false; showKeyboard()
                    }) { Text("粘贴") }
                    TextButton(onClick = { selection = null; selectionMenu = false }) { Text("取消") }
                }
            }
        }
        AndroidView(
            modifier = Modifier.size(1.dp).alpha(0.01f),
            factory = { viewContext ->
                var previous = ""
                var ignoreChange = false
                lateinit var editor: EditText
                val watcher = object : TextWatcher {
                    override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) = Unit
                    override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) = Unit
                    override fun afterTextChanged(editable: Editable?) {
                        val next = editable?.toString().orEmpty()
                        if (ignoreChange) { previous = next; ignoreChange = false; return }
                        val prefix = previous.commonPrefixWith(next).length
                        val suffix = previous.substring(prefix).commonSuffixWith(next.substring(prefix)).length
                        val removedText = previous.substring(prefix, previous.length - suffix)
                        val removed = removedText.codePointCount(0, removedText.length)
                        val added = next.substring(prefix, next.length - suffix.coerceAtMost(next.length - prefix))
                        if (added.isNotEmpty() || removed > 0) scrollbackTopRow = null
                        if (removed > 0) {
                            val backspace = if (ctrlArmed) "\b" else "\u007f"
                            session.controller.send((if (altArmed) "\u001b" else "") + backspace.repeat(removed))
                            ctrlArmed = false; altArmed = false; shiftArmed = false
                        }
                        if (added.isNotEmpty()) {
                            var outgoing = if (shiftArmed) added.uppercase() else added
                            if (ctrlArmed && added.length == 1 && added[0].code in 32..126) outgoing = (added[0].lowercaseChar().code and 0x1f).toChar().toString()
                            if (altArmed) outgoing = "\u001b$outgoing"
                            session.controller.send(outgoing)
                            ctrlArmed = false; altArmed = false; shiftArmed = false
                        }
                        if (added.isNotEmpty() || removed > 0) session.clearAttention()
                        previous = next
                    }
                }
                fun sendBackspace() {
                    scrollbackTopRow = null
                    session.controller.send((if (altArmed) "\u001b" else "") + if (ctrlArmed) "\b" else "\u007f")
                    ctrlArmed = false; altArmed = false; shiftArmed = false
                    session.clearAttention()
                }
                fun pasteClipboard(): Boolean {
                    val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                    val clip = clipboard.primaryClip
                    val text = if (clip != null && clip.itemCount > 0) {
                        clip.getItemAt(0).coerceToText(context)?.toString().orEmpty()
                    } else ""
                    if (text.isNotEmpty()) {
                        scrollbackTopRow = null
                        resetInput?.invoke()
                        session.controller.send(session.buffer.pasteSequence(text))
                        session.clearAttention()
                    }
                    return true
                }
                editor = object : EditText(viewContext) {
                    override fun onTextContextMenuItem(id: Int): Boolean {
                        if (id == android.R.id.paste) return pasteClipboard()
                        return super.onTextContextMenuItem(id)
                    }

                    override fun onKeyShortcut(keyCode: Int, event: KeyEvent): Boolean {
                        if (keyCode == KeyEvent.KEYCODE_V && event.isCtrlPressed) return pasteClipboard()
                        return super.onKeyShortcut(keyCode, event)
                    }

                    override fun onCreateInputConnection(outAttrs: EditorInfo): InputConnection? {
                        val connection = super.onCreateInputConnection(outAttrs) ?: return null
                        return object : InputConnectionWrapper(connection, true) {
                            override fun commitText(text: CharSequence?, newCursorPosition: Int): Boolean {
                                val committed = text?.toString().orEmpty()
                                if (committed == "\n" || committed == "\r" || committed == "\r\n") {
                                    resetInput?.invoke()
                                    scrollbackTopRow = null
                                    session.controller.send("\r")
                                    ctrlArmed = false; altArmed = false; shiftArmed = false
                                    session.clearAttention()
                                    return true
                                }
                                if (committed.contains('\n') || committed.contains('\r')) {
                                    resetInput?.invoke()
                                    if (committed.isNotEmpty()) {
                                        scrollbackTopRow = null
                                        session.controller.send(session.buffer.pasteSequence(committed))
                                        session.clearAttention()
                                    }
                                    return true
                                }
                                return super.commitText(text, newCursorPosition)
                            }

                            override fun deleteSurroundingText(beforeLength: Int, afterLength: Int): Boolean {
                                if (beforeLength > 0 && selectionStart == 0 && selectionEnd == 0) {
                                    repeat(beforeLength) { sendBackspace() }
                                    return true
                                }
                                return super.deleteSurroundingText(beforeLength, afterLength)
                            }

                            override fun deleteSurroundingTextInCodePoints(beforeLength: Int, afterLength: Int): Boolean {
                                if (beforeLength > 0 && selectionStart == 0 && selectionEnd == 0) {
                                    repeat(beforeLength) { sendBackspace() }
                                    return true
                                }
                                return super.deleteSurroundingTextInCodePoints(beforeLength, afterLength)
                            }

                            override fun sendKeyEvent(event: KeyEvent): Boolean {
                                if (event.keyCode == KeyEvent.KEYCODE_DEL && selectionStart == 0 && selectionEnd == 0) {
                                    if (event.action == KeyEvent.ACTION_DOWN) sendBackspace()
                                    return true
                                }
                                return super.sendKeyEvent(event)
                            }
                        }
                    }
                }.apply {
                    setTextColor(android.graphics.Color.TRANSPARENT)
                    setHintTextColor(android.graphics.Color.TRANSPARENT)
                    setBackgroundColor(android.graphics.Color.TRANSPARENT)
                    textSize = 1f
                    setPadding(0, 0, 0, 0)
                    inputType = InputType.TYPE_CLASS_TEXT
                    imeOptions = EditorInfo.IME_ACTION_SEND or EditorInfo.IME_FLAG_NO_EXTRACT_UI
                    isSingleLine = true
                    isCursorVisible = false
                    isFocusable = true
                    isFocusableInTouchMode = true
                    importantForAccessibility = android.view.View.IMPORTANT_FOR_ACCESSIBILITY_NO
                    addTextChangedListener(watcher)
                    setOnEditorActionListener { _, actionId, event ->
                        val enter = actionId == EditorInfo.IME_ACTION_SEND ||
                            event?.keyCode == KeyEvent.KEYCODE_ENTER ||
                            event?.keyCode == KeyEvent.KEYCODE_NUMPAD_ENTER
                        if (enter) {
                            if (event != null && event.action != KeyEvent.ACTION_DOWN) return@setOnEditorActionListener true
                            if (event != null && event.repeatCount > 0) return@setOnEditorActionListener true
                            session.controller.send("\r")
                            ctrlArmed = false; altArmed = false; shiftArmed = false
                            session.clearAttention()
                            ignoreChange = true
                            setText("")
                            true
                        } else false
                    }
                }
                resetInput = {
                    ignoreChange = true
                    editor.setText("")
                }
                inputView = editor
                editor
            },
            update = { editor -> if (isCurrent && !editor.hasFocus()) editor.requestFocus() },
        )

        AnimatedVisibility(visible = keyboardVisible) {
        Column(Modifier.fillMaxWidth().padding(top = 5.dp, bottom = 2.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            val keys = listOf(
                listOf("ESC" to "\u001b", "SHIFT" to "", "/" to "/", "PAST" to "", "PG↑" to "", "HOME" to "", "↑" to "", "END" to ""),
                listOf("TAB" to "\t", "CTRL" to "", "ALT" to "", "RESU" to "/resume", "PG↓" to "", "←" to "", "↓" to "", "→" to ""),
            )
            keys.forEach { row ->
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
                    row.forEach { (label, value) ->
                        val armed = (label == "CTRL" && ctrlArmed) || (label == "ALT" && altArmed) || (label == "SHIFT" && shiftArmed)
                        Surface(onClick = {
                            when (label) {
                                "SHIFT" -> { shiftArmed = !shiftArmed }
                                "CTRL" -> { ctrlArmed = !ctrlArmed; altArmed = false }
                                "ALT" -> { altArmed = !altArmed; ctrlArmed = false }
                                "PG↑", "PG↓" -> {
                                    scrollbackTopRow = null
                                    session.controller.scrollTmuxPage(label == "PG↑")
                                    ctrlArmed = false; altArmed = false; shiftArmed = false
                                }
                                "PAST" -> {
                                    val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                                    val clip = clipboard.primaryClip
                                    val text = if (clip != null && clip.itemCount > 0) clip.getItemAt(0).coerceToText(context)?.toString().orEmpty() else ""
                                    if (text.isNotEmpty()) {
                                        scrollbackTopRow = null
                                        resetInput?.invoke()
                                        session.controller.send(session.buffer.pasteSequence(text))
                                        session.clearAttention()
                                    }
                                    ctrlArmed = false; altArmed = false; shiftArmed = false
                                }
                                "RESU" -> {
                                    resetInput?.invoke()
                                    session.controller.send(value)
                                    ctrlArmed = false; altArmed = false; shiftArmed = false
                                    session.clearAttention()
                                    scope.launch {
                                        kotlinx.coroutines.delay(200)
                                        inputView?.onEditorAction(EditorInfo.IME_ACTION_SEND)
                                    }
                                }
                                else -> {
                                    val direction = when (label) {
                                        "↑" -> 'A'; "↓" -> 'B'; "→" -> 'C'; "←" -> 'D'; "HOME" -> 'H'; "END" -> 'F'; else -> null
                                    }
                                    var send = direction?.let { session.buffer.cursorSequence(it, ctrlArmed, altArmed, shiftArmed) } ?: value
                                    resetInput?.invoke()
                                    if (direction == null && shiftArmed && send == "/") send = "?"
                                    if (direction == null && ctrlArmed && send.length == 1 && send[0].code in 32..126) send = (send[0].lowercaseChar().code and 0x1f).toChar().toString()
                                    if (direction == null && altArmed) send = "\u001b$send"
                                    session.controller.send(send); ctrlArmed = false; altArmed = false; shiftArmed = false
                                    session.clearAttention()
                                }
                            }
                        }, modifier = Modifier.weight(1f).height(35.dp), color = if (armed) Color(0xFF27453F) else Panel,
                            shape = RoundedCornerShape(7.dp), border = androidx.compose.foundation.BorderStroke(1.dp, if (armed) Mint else Edge)) {
                            Box(contentAlignment = Alignment.Center) { Text(label, color = if (armed) Mint else White, fontSize = 10.sp, fontWeight = FontWeight.Medium, maxLines = 1) }
                        }
                    }
                }
            }
        }
        }
    }
}

private fun sessionDisplayLabel(task: TerminalTask): String {
    val workspace = task.directory.name.trim()
    val name = task.displayName.trim()
    if (workspace.isEmpty()) return name
    if (name.isEmpty()) return workspace
    return name
}

private fun statusTint(status: String): Color = when {
    status.startsWith("已连接") -> Mint
    status.contains("重连") || status.contains("连接中") -> Blue
    status.contains("断开") -> Muted
    else -> Coral
}

@Composable
private fun SyncLoginScreen(
    syncUrl: String,
    initialUsername: String,
    initialPassword: String,
    onBack: () -> Unit,
    onOfflineMode: () -> Unit,
    onSuccess: (String, String, String, Boolean) -> Unit,
) {
    val scope = rememberCoroutineScope()
    var username by rememberSaveable(initialUsername) { mutableStateOf(initialUsername) }
    var password by rememberSaveable(initialUsername) { mutableStateOf(initialPassword) }
    var rememberPassword by rememberSaveable { mutableStateOf(true) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf("") }
    Column(Modifier.fillMaxSize().padding(24.dp), verticalArrangement = Arrangement.Center) {
        Text("同步账号登录", color = White, fontSize = 22.sp, fontWeight = FontWeight.SemiBold)
        Text(syncUrl, color = Muted, fontSize = 12.sp, modifier = Modifier.padding(top = 6.dp, bottom = 18.dp))
        OutlinedTextField(username, {
            if (!it.equals(username, ignoreCase = true)) password = ""
            username = it
        }, label = { Text("账号") }, singleLine = true, modifier = Modifier.fillMaxWidth())
        OutlinedTextField(password, { password = it }, label = { Text("密码") }, singleLine = true,
            visualTransformation = PasswordVisualTransformation(), modifier = Modifier.fillMaxWidth().padding(top = 10.dp))
        Row(verticalAlignment = Alignment.CenterVertically) {
            Checkbox(checked = rememberPassword, onCheckedChange = { rememberPassword = it })
            Text("保持账号密码", color = White, fontSize = 13.sp)
        }
        if (error.isNotBlank()) Text(error, color = Coral, fontSize = 12.sp, modifier = Modifier.padding(vertical = 6.dp))
        Button(enabled = !busy && syncUrl.isNotBlank(), onClick = {
            busy = true; error = ""
            scope.launch {
                runCatching { withContext(Dispatchers.IO) { SyncClient.authenticate(syncUrl, "login", username.trim(), password) } }
                    .onSuccess { response -> onSuccess(response.getString("username"), password, response.getString("access_token"), rememberPassword) }
                    .onFailure { error = it.localizedMessage ?: "登录失败" }
                busy = false
            }
        }, modifier = Modifier.fillMaxWidth()) {
            if (busy) CircularProgressIndicator(modifier = Modifier.size(18.dp), strokeWidth = 2.dp, color = White) else Text("登录")
        }
        FilledTonalButton(enabled = !busy, onClick = onOfflineMode, modifier = Modifier.fillMaxWidth().padding(top = 8.dp)) {
            Text("离线模式")
        }
        TextButton(onClick = onBack, modifier = Modifier.align(Alignment.CenterHorizontally)) { Text("返回", color = Muted) }
    }
}

@Composable
private fun TerminalTileCard(
    session: TerminalSessionState,
    isCurrent: Boolean,
    onSelect: () -> Unit,
    onRename: () -> Unit,
    onClose: () -> Unit,
    onMinimize: () -> Unit,
    onMaximize: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Column(
        modifier = modifier
            .clip(RoundedCornerShape(8.dp))
            .background(Panel)
            .border(if (isCurrent) BorderStroke(1.5.dp, Mint) else BorderStroke(1.dp, Edge), RoundedCornerShape(8.dp))
    ) {
        // Card Header
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(38.dp)
                .background(PanelRaised)
                .padding(horizontal = 8.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Box(
                Modifier
                    .size(8.dp)
                    .clip(CircleShape)
                    .background(statusTint(session.status))
            )
            Spacer(Modifier.width(6.dp))
            AgentMark(session.task.agent.icon, 16.dp)
            Spacer(Modifier.width(5.dp))
            Text(
                text = sessionDisplayLabel(session.task),
                color = White,
                fontSize = 12.sp,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f, fill = false)
            )
            IconButton(onClick = onRename, modifier = Modifier.size(26.dp)) {
                Icon(Icons.Default.Edit, contentDescription = "编辑实例名称", tint = Muted, modifier = Modifier.size(13.dp))
            }
            Spacer(Modifier.width(4.dp))
            HourlyQuotaLabel(quota = session.quota)
            IconButton(onClick = onMinimize, modifier = Modifier.size(26.dp)) {
                Icon(Icons.Default.KeyboardArrowDown, contentDescription = "最小化到左侧实例列表", tint = Muted, modifier = Modifier.size(16.dp))
            }
            Spacer(Modifier.weight(1f))
            IconButton(onClick = onMaximize, modifier = Modifier.size(26.dp)) {
                Icon(Icons.Default.Fullscreen, contentDescription = "最大化标签模式", tint = Muted, modifier = Modifier.size(16.dp))
            }
            Spacer(Modifier.width(2.dp))
            IconButton(onClick = onClose, modifier = Modifier.size(26.dp)) {
                Icon(Icons.Default.Close, contentDescription = "关闭会话", tint = Muted, modifier = Modifier.size(14.dp))
            }
        }
        Divider(color = Edge)
        Box(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth()
                .clickable(
                    interactionSource = remember { androidx.compose.foundation.interaction.MutableInteractionSource() },
                    indication = null,
                    onClick = onSelect
                )
        ) {
            TerminalPage(session = session, isCurrent = isCurrent)
        }
    }
}

@Composable
private fun PadSidebar(
    modifier: Modifier = Modifier,
    hosts: List<HostProfile>,
    agents: List<AgentPreset>,
    sessions: List<TerminalSessionState>,
    tiled: Boolean,
    selectedHost: HostProfile?,
    selectedAgent: AgentPreset?,
    activePage: Int,
    onSelectHost: (HostProfile) -> Unit,
    onSelectAgent: (AgentPreset) -> Unit,
    onSelectSession: (Int) -> Unit,
    onStartTask: (HostProfile, ProjectDirectory, AgentPreset) -> Unit,
    onCloseSession: (TerminalSessionState) -> Unit,
    onRenameSession: (TerminalSessionState) -> Unit,
    onOpenSettings: () -> Unit,
    jarvisEnabled: Boolean,
    jarvisState: dev.remote.terminal.jarvis.api.JarvisState,
    onToggleJarvis: () -> Unit,
    onRefresh: () -> Unit,
    syncLoading: Boolean,
    offlineMode: Boolean,
    autoSyncEnabled: Boolean,
    quotaFor: (HostProfile, AgentPreset) -> List<QuotaWindow>?,
    onAddHost: () -> Unit,
    onDownloadHost: (HostProfile) -> Unit,
    onEditHost: (HostProfile) -> Unit,
    onDeleteHost: (HostProfile) -> Unit,
    onMoveHost: (Int, Int) -> Unit,
    onAddDirectory: (HostProfile) -> Unit,
    onEditDirectory: (HostProfile, ProjectDirectory) -> Unit,
    onDeleteDirectory: (HostProfile, ProjectDirectory) -> Unit,
    onMoveDirectory: (HostProfile, Int, Int) -> Unit,
    onAddAgent: () -> Unit,
    onEditAgent: (AgentPreset) -> Unit,
    onDeleteAgent: (AgentPreset) -> Unit,
    onMoveAgent: (Int, Int) -> Unit,
) {
    var editMode by rememberSaveable { mutableStateOf(false) }
    Column(
        modifier = modifier
            .background(Panel)
            .padding(horizontal = 14.dp, vertical = 10.dp)
            .verticalScroll(rememberScrollState()),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        // Brand & Action Row
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Column(modifier = Modifier.weight(1f)) {
                NeonGlowBrandLogo(fontSize = 17.sp, letterSpacing = 0.8.sp)
                Text(
                    text = "v${BuildConfig.VERSION_NAME}",
                    color = Muted,
                    fontSize = 11.sp
                )
            }
            // Edit toggle capsule
            Box(
                modifier = Modifier
                    .clip(RoundedCornerShape(12.dp))
                    .background(if (editMode) Mint else PanelRaised)
                    .border(1.dp, if (editMode) Mint else Edge, RoundedCornerShape(12.dp))
                    .clickable { editMode = !editMode }
                    .padding(horizontal = 9.dp, vertical = 5.dp),
                contentAlignment = Alignment.Center
            ) {
                Text(
                    text = if (editMode) "完成" else "编辑",
                    color = if (editMode) Ink else White,
                    fontSize = 12.sp,
                    fontWeight = FontWeight.Medium
                )
            }
            Spacer(Modifier.width(2.dp))
            IconButton(onClick = onRefresh, modifier = Modifier.size(32.dp)) {
                if (syncLoading) {
                    CircularProgressIndicator(modifier = Modifier.size(16.dp), color = Mint, strokeWidth = 2.dp)
                } else {
                    Icon(Icons.Default.Refresh, contentDescription = "刷新", tint = White, modifier = Modifier.size(18.dp))
                }
            }
            IconButton(onClick = onOpenSettings, modifier = Modifier.size(32.dp)) {
                Icon(Icons.Default.Settings, contentDescription = "设置", tint = White, modifier = Modifier.size(18.dp))
            }
            Spacer(Modifier.width(2.dp))
            JarvisQuickToggleButton(
                enabled = jarvisEnabled,
                jarvisState = jarvisState,
                onClick = onToggleJarvis,
                buttonSize = 32.dp,
                iconSize = 18.dp,
            )
        }

        // Section: 主机
        SectionTitle(title = "主机", trailing = if (hosts.isEmpty()) "" else "${hosts.size} 台")
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            hosts.forEachIndexed { index, host ->
                val isSelected = host.id == selectedHost?.id
                if (!editMode) {
                    Surface(
                        onClick = { onSelectHost(host) },
                        modifier = Modifier.fillMaxWidth(),
                        shape = RoundedCornerShape(8.dp),
                        color = if (isSelected) SelectedSurface else PanelRaised,
                        border = BorderStroke(1.dp, if (isSelected) Mint else Edge)
                    ) {
                        Row(
                            modifier = Modifier.padding(horizontal = 10.dp, vertical = 8.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Text(host.icon.ifBlank { "⌘" }, fontSize = 15.sp)
                            Spacer(Modifier.width(8.dp))
                            Column(modifier = Modifier.weight(1f)) {
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    Text(host.name, color = White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
                                    Spacer(Modifier.width(6.dp))
                                    Box(
                                        Modifier
                                            .size(7.dp)
                                            .clip(CircleShape)
                                            .background(if (host.syncFingerprint.isNotBlank()) Mint else Color(0xFFFFB86C))
                                    )
                                }
                                Text("${host.address}:${host.port}", color = Muted, fontSize = 10.sp, maxLines = 1)
                            }
                            IconButton(onClick = { onDownloadHost(host) }, modifier = Modifier.size(30.dp)) {
                                Icon(Icons.Default.Download, contentDescription = "下载 ${host.name} 的文件", tint = Mint, modifier = Modifier.size(18.dp))
                            }
                        }
                    }
                } else {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(8.dp))
                            .background(PanelRaised)
                            .padding(horizontal = 10.dp, vertical = 4.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text(host.name, color = White, fontSize = 13.sp, modifier = Modifier.weight(1f), maxLines = 1)
                        if (index > 0) {
                            IconButton(onClick = { onMoveHost(index, -1) }, modifier = Modifier.size(28.dp)) {
                                Text("↑", color = White, fontSize = 14.sp)
                            }
                        }
                        if (index < hosts.lastIndex) {
                            IconButton(onClick = { onMoveHost(index, 1) }, modifier = Modifier.size(28.dp)) {
                                Text("↓", color = White, fontSize = 14.sp)
                            }
                        }
                        IconButton(onClick = { onEditHost(host) }, modifier = Modifier.size(28.dp)) {
                            Icon(Icons.Default.Edit, contentDescription = "编辑", tint = White, modifier = Modifier.size(15.dp))
                        }
                        IconButton(onClick = { onDeleteHost(host) }, modifier = Modifier.size(28.dp)) {
                            Icon(Icons.Default.Close, contentDescription = "删除", tint = Coral, modifier = Modifier.size(15.dp))
                        }
                    }
                }
            }
            if (editMode) {
                OutlinedButton(
                    onClick = onAddHost,
                    modifier = Modifier.fillMaxWidth(),
                    shape = RoundedCornerShape(8.dp),
                    border = BorderStroke(1.dp, Edge)
                ) {
                    Text("＋ 主机", color = Mint, fontSize = 12.sp)
                }
            }
            Text(
                text = if (offlineMode) "离线模式（仅本机）" else if (autoSyncEnabled) "自动同步已开启" else "手动同步",
                color = Muted,
                fontSize = 10.sp
            )
        }

        // Section: 工作实例 (if sessions exist)
        val instanceItems = sessions.withIndex().filter { (_, session) ->
            !tiled || session.isMinimized
        }
        if (instanceItems.isNotEmpty()) {
            SectionTitle(title = "工作实例", trailing = "${instanceItems.size} 个")
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                instanceItems.forEach { (index, session) ->
                    val isSelected = !session.isMinimized && index == activePage
                    Surface(
                        onClick = { onSelectSession(index) },
                        modifier = Modifier.fillMaxWidth(),
                        shape = RoundedCornerShape(8.dp),
                        color = if (isSelected) SelectedSurface else PanelRaised,
                        border = BorderStroke(1.dp, if (isSelected) Mint else Edge)
                    ) {
                        Row(
                            modifier = Modifier.padding(horizontal = 10.dp, vertical = 6.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Box(
                                Modifier
                                    .size(8.dp)
                                    .clip(CircleShape)
                                    .background(statusTint(session.status))
                            )
                            Spacer(Modifier.width(8.dp))
                            AgentMark(session.task.agent.icon, 16.dp)
                            Spacer(Modifier.width(5.dp))
                            Column(Modifier.weight(1f)) {
                                Text(
                                    text = sessionDisplayLabel(session.task),
                                    color = White,
                                    fontSize = 12.sp,
                                    fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Normal,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                if (session.isMinimized) {
                                    Text("已最小化 · 点击恢复", color = Muted, fontSize = 10.sp, maxLines = 1)
                                }
                            }
                            IconButton(onClick = { onRenameSession(session) }, modifier = Modifier.size(26.dp)) {
                                Icon(Icons.Default.Edit, contentDescription = "修改名称", tint = Muted, modifier = Modifier.size(14.dp))
                            }
                            IconButton(onClick = { onCloseSession(session) }, modifier = Modifier.size(26.dp)) {
                                Icon(Icons.Default.Close, contentDescription = "关闭", tint = Muted, modifier = Modifier.size(14.dp))
                            }
                        }
                    }
                }
            }
        }

        // Section: 开发者
        SectionTitle(title = "开发者", trailing = if (agents.isEmpty()) "" else "${agents.size} 个")
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            agents.forEachIndexed { index, agent ->
                val isSelected = agent.id == selectedAgent?.id
                if (!editMode) {
                    Surface(
                        onClick = { onSelectAgent(agent) },
                        modifier = Modifier.fillMaxWidth(),
                        shape = RoundedCornerShape(8.dp),
                        color = if (isSelected) SelectedSurface else PanelRaised,
                        border = BorderStroke(1.dp, if (isSelected) Mint else Edge)
                    ) {
                        Row(
                            modifier = Modifier.padding(horizontal = 10.dp, vertical = 7.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            AgentMark(agent.icon, 17.dp)
                            Spacer(Modifier.width(6.dp))
                            Text(agent.name, color = White, fontSize = 13.sp, fontWeight = FontWeight.Medium, modifier = Modifier.weight(1f))
                            selectedHost?.let { host ->
                                HourlyQuotaLabel(quota = quotaFor(host, agent))
                            }
                        }
                    }
                } else {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(8.dp))
                            .background(PanelRaised)
                            .padding(horizontal = 10.dp, vertical = 4.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        AgentMark(agent.icon, 17.dp)
                        Spacer(Modifier.width(6.dp))
                        Text(agent.name, color = White, fontSize = 13.sp, modifier = Modifier.weight(1f), maxLines = 1)
                        if (index > 0) {
                            IconButton(onClick = { onMoveAgent(index, -1) }, modifier = Modifier.size(28.dp)) {
                                Text("↑", color = White, fontSize = 14.sp)
                            }
                        }
                        if (index < agents.lastIndex) {
                            IconButton(onClick = { onMoveAgent(index, 1) }, modifier = Modifier.size(28.dp)) {
                                Text("↓", color = White, fontSize = 14.sp)
                            }
                        }
                        IconButton(onClick = { onEditAgent(agent) }, modifier = Modifier.size(28.dp)) {
                            Icon(Icons.Default.Edit, contentDescription = "编辑", tint = White, modifier = Modifier.size(15.dp))
                        }
                        IconButton(onClick = { onDeleteAgent(agent) }, modifier = Modifier.size(28.dp)) {
                            Icon(Icons.Default.Close, contentDescription = "删除", tint = Coral, modifier = Modifier.size(15.dp))
                        }
                    }
                }
            }
            if (editMode) {
                OutlinedButton(
                    onClick = onAddAgent,
                    modifier = Modifier.fillMaxWidth(),
                    shape = RoundedCornerShape(8.dp),
                    border = BorderStroke(1.dp, Edge)
                ) {
                    Text("＋ 开发者", color = Mint, fontSize = 12.sp)
                }
            }
        }

        // Section: 工作区 · 点击直达
        val directories = selectedHost?.directories.orEmpty()
        SectionTitle(title = "工作区 · 点击直达", trailing = if (directories.isEmpty()) "" else "${directories.size} 个")
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            if (directories.isEmpty()) {
                Surface(
                    onClick = { selectedHost?.let { onAddDirectory(it) } },
                    modifier = Modifier.fillMaxWidth(),
                    shape = RoundedCornerShape(8.dp),
                    color = PanelRaised,
                    border = BorderStroke(1.dp, Edge)
                ) {
                    Row(
                        modifier = Modifier.padding(12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.Center
                    ) {
                        Text("＋ 添加开发目录", color = Mint, fontSize = 12.sp)
                    }
                }
            } else {
                directories.forEachIndexed { index, dir ->
                    if (!editMode) {
                        Surface(
                            onClick = {
                                val runningIndex = findOpenWorkspaceSessionIndex(sessions, selectedHost?.id.orEmpty(), dir, selectedAgent)
                                if (runningIndex >= 0) {
                                    onSelectSession(runningIndex)
                                } else if (selectedHost != null && selectedAgent != null) {
                                    onStartTask(selectedHost, dir, selectedAgent)
                                }
                            },
                            modifier = Modifier.fillMaxWidth(),
                            shape = RoundedCornerShape(8.dp),
                            color = PanelRaised,
                            border = BorderStroke(1.dp, Edge)
                        ) {
                            Row(
                                modifier = Modifier.padding(horizontal = 10.dp, vertical = 8.dp),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Text(dir.icon.ifBlank { "📁" }, fontSize = 15.sp)
                                Spacer(Modifier.width(8.dp))
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(dir.name, color = White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
                                    Text(dir.path, color = Muted, fontSize = 10.sp, maxLines = 1, overflow = TextOverflow.StartEllipsis)
                                }
                            }
                        }
                    } else {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(8.dp))
                                .background(PanelRaised)
                                .padding(horizontal = 8.dp, vertical = 4.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text(dir.name, color = White, fontSize = 13.sp, maxLines = 1)
                                Text(dir.path, color = Muted, fontSize = 10.sp, maxLines = 1, overflow = TextOverflow.StartEllipsis)
                            }
                            if (index > 0) {
                                IconButton(onClick = { selectedHost?.let { onMoveDirectory(it, index, -1) } }, modifier = Modifier.size(28.dp)) {
                                    Text("↑", color = White, fontSize = 14.sp)
                                }
                            }
                            if (index < directories.lastIndex) {
                                IconButton(onClick = { selectedHost?.let { onMoveDirectory(it, index, 1) } }, modifier = Modifier.size(28.dp)) {
                                    Text("↓", color = White, fontSize = 14.sp)
                                }
                            }
                            IconButton(onClick = { selectedHost?.let { onEditDirectory(it, dir) } }, modifier = Modifier.size(28.dp)) {
                                Icon(Icons.Default.Edit, contentDescription = "编辑", tint = White, modifier = Modifier.size(15.dp))
                            }
                            IconButton(onClick = { selectedHost?.let { onDeleteDirectory(it, dir) } }, modifier = Modifier.size(28.dp)) {
                                Icon(Icons.Default.Close, contentDescription = "删除", tint = Coral, modifier = Modifier.size(15.dp))
                            }
                        }
                    }
                }
                if (editMode) {
                    OutlinedButton(
                        onClick = { selectedHost?.let { onAddDirectory(it) } },
                        modifier = Modifier.fillMaxWidth(),
                        shape = RoundedCornerShape(8.dp),
                        border = BorderStroke(1.dp, Edge)
                    ) {
                        Text("＋ 工作区", color = Mint, fontSize = 12.sp)
                    }
                }
            }
        }
    }
}

@Composable
private fun PadWorkspaceMain(
    modifier: Modifier = Modifier,
    sessions: List<TerminalSessionState>,
    activePage: Int,
    tiled: Boolean,
    sidebarVisible: Boolean,
    onToggleSidebar: () -> Unit,
    onToggleTiled: (Boolean) -> Unit,
    onSelectSession: (Int) -> Unit,
    onMinimizeSession: (TerminalSessionState) -> Unit,
    onCloseSession: (TerminalSessionState) -> Unit,
    onRenameSession: (TerminalSessionState) -> Unit,
    selectedHost: HostProfile?,
    selectedAgent: AgentPreset?,
    onStartTask: (HostProfile, ProjectDirectory, AgentPreset) -> Unit,
) {
    val visibleSessionEntries = sessions.withIndex().filterNot { it.value.isMinimized }
    val visibleSessions = visibleSessionEntries.map { it.value }
    val originalSessionIndex: (Int) -> Int = { visibleIndex -> visibleSessionEntries[visibleIndex].index }
    val activeVisibleIndex = visibleSessionEntries.indexOfFirst { it.index == activePage }.coerceAtLeast(0)
    Column(modifier = modifier.background(Ink)) {
        // Toolbar
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(48.dp)
                .background(Panel)
                .padding(horizontal = 8.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            IconButton(onClick = onToggleSidebar, modifier = Modifier.size(36.dp)) {
                Icon(Icons.Default.Menu, contentDescription = "切换侧边栏", tint = if (sidebarVisible) Mint else White)
            }
            Spacer(Modifier.width(6.dp))
            Text(
                text = "工作区",
                color = White,
                fontSize = 15.sp,
                fontWeight = FontWeight.Bold
            )
            Spacer(Modifier.width(8.dp))
            Text(
                text = "${sessions.size} / 8",
                color = Muted,
                fontSize = 12.sp
            )
            Spacer(Modifier.weight(1f))
            // Capsule Mode Switcher: [ 平铺模式 | 标签模式 ]
            Row(
                modifier = Modifier
                    .width(148.dp)
                    .clip(RoundedCornerShape(16.dp))
                    .background(PanelRaised)
                    .border(1.dp, Edge, RoundedCornerShape(16.dp))
                    .padding(2.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                // Tiled Mode Pill
                Row(
                    modifier = Modifier
                        .weight(1f)
                        .clip(RoundedCornerShape(14.dp))
                        .background(if (tiled) Mint else Color.Transparent)
                        .clickable { onToggleTiled(true) }
                        .padding(horizontal = 10.dp, vertical = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp)
                ) {
                    Icon(Icons.Default.GridView, contentDescription = null, tint = if (tiled) Ink else Muted, modifier = Modifier.size(13.dp))
                    Text("平铺", color = if (tiled) Ink else Muted, fontSize = 11.sp, fontWeight = if (tiled) FontWeight.Bold else FontWeight.Normal)
                }
                // Tab Mode Pill
                Row(
                    modifier = Modifier
                        .weight(1f)
                        .clip(RoundedCornerShape(14.dp))
                        .background(if (!tiled) Mint else Color.Transparent)
                        .clickable { onToggleTiled(false) }
                        .padding(horizontal = 10.dp, vertical = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp)
                ) {
                    Icon(Icons.Default.ViewAgenda, contentDescription = null, tint = if (!tiled) Ink else Muted, modifier = Modifier.size(13.dp))
                    Text("标签", color = if (!tiled) Ink else Muted, fontSize = 11.sp, fontWeight = if (!tiled) FontWeight.Bold else FontWeight.Normal)
                }
            }
        }
        Divider(color = Edge)

        // Body Content
        if (visibleSessions.isEmpty()) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(24.dp),
                contentAlignment = Alignment.Center
            ) {
                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    Icon(Icons.Default.Terminal, contentDescription = null, tint = Edge, modifier = Modifier.size(64.dp))
                    Text(
                        if (sessions.isEmpty()) "暂无活动终端" else "所有终端都已最小化",
                        color = White,
                        fontSize = 18.sp,
                        fontWeight = FontWeight.SemiBold,
                    )
                    Text(
                        if (sessions.isEmpty()) "从左侧工作区列表中点击项目目录，即可直接启动远程终端并连接 AI Agent。"
                        else "从左侧工作实例列表中点击实例，即可恢复终端。",
                        color = Muted,
                        fontSize = 13.sp,
                        textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                        modifier = Modifier.widthIn(max = 400.dp)
                    )
                    val dirs = selectedHost?.directories.orEmpty()
                    if (selectedHost != null && selectedAgent != null && dirs.isNotEmpty()) {
                        Spacer(Modifier.height(8.dp))
                        Text("快捷启动：", color = White.copy(alpha = 0.8f), fontSize = 12.sp)
                        Row(
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                            modifier = Modifier.horizontalScroll(rememberScrollState())
                        ) {
                            dirs.take(4).forEach { dir ->
                                OutlinedButton(
                                    onClick = { onStartTask(selectedHost, dir, selectedAgent) },
                                    shape = RoundedCornerShape(8.dp),
                                    border = BorderStroke(1.dp, Mint)
                                ) {
                                    Text("${dir.icon.ifBlank { "📁" }} ${dir.name}", color = Mint, fontSize = 12.sp)
                                }
                            }
                        }
                    }
                }
            }
        } else if (!tiled) {
            // Tab Mode
            val currentIndex = activeVisibleIndex.coerceIn(0, visibleSessions.lastIndex)
            val currentSession = visibleSessions[currentIndex]
            val currentSessionIndex = originalSessionIndex(currentIndex)
            // Tabs Row
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(44.dp)
                    .horizontalScroll(rememberScrollState())
                    .padding(horizontal = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                visibleSessions.forEachIndexed { index, session ->
                    val sessionIndex = originalSessionIndex(index)
                    val selected = sessionIndex == currentSessionIndex
                    SessionTab(
                        session = session,
                        selected = selected,
                        onClick = { onSelectSession(sessionIndex) },
                        onRename = { onRenameSession(session) },
                        onClose = { onCloseSession(session) },
                        modifier = Modifier.widthIn(min = 145.dp, max = 220.dp),
                    )
                }
            }
            Divider(color = Edge)
            Row(
                modifier = Modifier.fillMaxWidth().background(PanelRaised).padding(horizontal = 10.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                AgentMark(currentSession.task.agent.icon, 16.dp)
                Text(
                    sessionDisplayLabel(currentSession.task), color = White, fontSize = 12.sp,
                    maxLines = 1, overflow = TextOverflow.Ellipsis,
                )
            }
            Divider(color = Edge)
            Box(Modifier.weight(1f).fillMaxWidth()) {
                TerminalPage(session = currentSession, isCurrent = true)
            }
        } else {
            // Tiled Mode
            val configuration = LocalConfiguration.current
            val isLandscape = configuration.screenWidthDp > configuration.screenHeightDp
            Box(Modifier.weight(1f).fillMaxWidth().padding(6.dp)) {
                when {
                    visibleSessions.size == 1 -> {
                        TerminalTileCard(
                            session = visibleSessions[0],
                            isCurrent = true,
                            onSelect = { onSelectSession(originalSessionIndex(0)) },
                            onRename = { onRenameSession(visibleSessions[0]) },
                            onMinimize = { onMinimizeSession(visibleSessions[0]) },
                            onClose = { onCloseSession(visibleSessions[0]) },
                            onMaximize = { onSelectSession(originalSessionIndex(0)); onToggleTiled(false) },
                            modifier = Modifier.fillMaxSize()
                        )
                    }
                    visibleSessions.size == 2 -> {
                        if (isLandscape) {
                            Row(Modifier.fillMaxSize(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                TerminalTileCard(
                                    session = visibleSessions[0],
                                    isCurrent = (activePage == originalSessionIndex(0)),
                                    onSelect = { onSelectSession(originalSessionIndex(0)) },
                                    onRename = { onRenameSession(visibleSessions[0]) },
                                    onMinimize = { onMinimizeSession(visibleSessions[0]) },
                                    onClose = { onCloseSession(visibleSessions[0]) },
                                    onMaximize = { onSelectSession(originalSessionIndex(0)); onToggleTiled(false) },
                                    modifier = Modifier.weight(1f).fillMaxHeight()
                                )
                                TerminalTileCard(
                                    session = visibleSessions[1],
                                    isCurrent = (activePage == originalSessionIndex(1)),
                                    onSelect = { onSelectSession(originalSessionIndex(1)) },
                                    onRename = { onRenameSession(visibleSessions[1]) },
                                    onMinimize = { onMinimizeSession(visibleSessions[1]) },
                                    onClose = { onCloseSession(visibleSessions[1]) },
                                    onMaximize = { onSelectSession(originalSessionIndex(1)); onToggleTiled(false) },
                                    modifier = Modifier.weight(1f).fillMaxHeight()
                                )
                            }
                        } else {
                            Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                TerminalTileCard(
                                    session = visibleSessions[0],
                                    isCurrent = (activePage == originalSessionIndex(0)),
                                    onSelect = { onSelectSession(originalSessionIndex(0)) },
                                    onRename = { onRenameSession(visibleSessions[0]) },
                                    onMinimize = { onMinimizeSession(visibleSessions[0]) },
                                    onClose = { onCloseSession(visibleSessions[0]) },
                                    onMaximize = { onSelectSession(originalSessionIndex(0)); onToggleTiled(false) },
                                    modifier = Modifier.weight(1f).fillMaxWidth()
                                )
                                TerminalTileCard(
                                    session = visibleSessions[1],
                                    isCurrent = (activePage == originalSessionIndex(1)),
                                    onSelect = { onSelectSession(originalSessionIndex(1)) },
                                    onRename = { onRenameSession(visibleSessions[1]) },
                                    onMinimize = { onMinimizeSession(visibleSessions[1]) },
                                    onClose = { onCloseSession(visibleSessions[1]) },
                                    onMaximize = { onSelectSession(originalSessionIndex(1)); onToggleTiled(false) },
                                    modifier = Modifier.weight(1f).fillMaxWidth()
                                )
                            }
                        }
                    }
                    visibleSessions.size in 3..4 -> {
                        Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            Row(Modifier.weight(1f).fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                TerminalTileCard(
                                    session = visibleSessions[0],
                                    isCurrent = (activePage == originalSessionIndex(0)),
                                    onSelect = { onSelectSession(originalSessionIndex(0)) },
                                    onRename = { onRenameSession(visibleSessions[0]) },
                                    onMinimize = { onMinimizeSession(visibleSessions[0]) },
                                    onClose = { onCloseSession(visibleSessions[0]) },
                                    onMaximize = { onSelectSession(originalSessionIndex(0)); onToggleTiled(false) },
                                    modifier = Modifier.weight(1f).fillMaxHeight()
                                )
                                TerminalTileCard(
                                    session = visibleSessions[1],
                                    isCurrent = (activePage == originalSessionIndex(1)),
                                    onSelect = { onSelectSession(originalSessionIndex(1)) },
                                    onRename = { onRenameSession(visibleSessions[1]) },
                                    onMinimize = { onMinimizeSession(visibleSessions[1]) },
                                    onClose = { onCloseSession(visibleSessions[1]) },
                                    onMaximize = { onSelectSession(originalSessionIndex(1)); onToggleTiled(false) },
                                    modifier = Modifier.weight(1f).fillMaxHeight()
                                )
                            }
                            Row(Modifier.weight(1f).fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                TerminalTileCard(
                                    session = visibleSessions[2],
                                    isCurrent = (activePage == originalSessionIndex(2)),
                                    onSelect = { onSelectSession(originalSessionIndex(2)) },
                                    onRename = { onRenameSession(visibleSessions[2]) },
                                    onMinimize = { onMinimizeSession(visibleSessions[2]) },
                                    onClose = { onCloseSession(visibleSessions[2]) },
                                    onMaximize = { onSelectSession(originalSessionIndex(2)); onToggleTiled(false) },
                                    modifier = Modifier.weight(1f).fillMaxHeight()
                                )
                                if (visibleSessions.size > 3) {
                                    TerminalTileCard(
                                        session = visibleSessions[3],
                                        isCurrent = (activePage == originalSessionIndex(3)),
                                        onSelect = { onSelectSession(originalSessionIndex(3)) },
                                        onRename = { onRenameSession(visibleSessions[3]) },
                                        onMinimize = { onMinimizeSession(visibleSessions[3]) },
                                        onClose = { onCloseSession(visibleSessions[3]) },
                                        onMaximize = { onSelectSession(originalSessionIndex(3)); onToggleTiled(false) },
                                        modifier = Modifier.weight(1f).fillMaxHeight()
                                    )
                                } else {
                                    Spacer(Modifier.weight(1f))
                                }
                            }
                        }
                    }
                    else -> {
                        LazyVerticalGrid(
                            columns = GridCells.Fixed(2),
                            modifier = Modifier.fillMaxSize(),
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                            verticalArrangement = Arrangement.spacedBy(6.dp)
                        ) {
                            itemsIndexed(visibleSessions, key = { _, s -> s.task.id }) { idx, session ->
                                TerminalTileCard(
                                    session = session,
                                    isCurrent = (activePage == originalSessionIndex(idx)),
                                    onSelect = { onSelectSession(originalSessionIndex(idx)) },
                                    onRename = { onRenameSession(session) },
                                    onMinimize = { onMinimizeSession(session) },
                                    onClose = { onCloseSession(session) },
                                    onMaximize = { onSelectSession(originalSessionIndex(idx)); onToggleTiled(false) },
                                    modifier = Modifier.height(340.dp).fillMaxWidth()
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun PadWorkspace(
    hosts: List<HostProfile>,
    agents: List<AgentPreset>,
    sessions: List<TerminalSessionState>,
    selectedHost: HostProfile?,
    selectedAgent: AgentPreset?,
    activePage: Int,
    tiled: Boolean,
    onToggleTiled: (Boolean) -> Unit,
    onSelectHost: (HostProfile) -> Unit,
    onSelectAgent: (AgentPreset) -> Unit,
    onSelectSession: (Int) -> Unit,
    onStartTask: (HostProfile, ProjectDirectory, AgentPreset) -> Unit,
    onCloseSession: (TerminalSessionState) -> Unit,
    onRenameSession: (TerminalSessionState) -> Unit,
    onOpenSettings: () -> Unit,
    jarvisEnabled: Boolean,
    jarvisState: dev.remote.terminal.jarvis.api.JarvisState,
    onToggleJarvis: () -> Unit,
    onRefresh: () -> Unit,
    syncLoading: Boolean,
    offlineMode: Boolean,
    autoSyncEnabled: Boolean,
    quotaFor: (HostProfile, AgentPreset) -> List<QuotaWindow>?,
    onAddHost: () -> Unit,
    onDownloadHost: (HostProfile) -> Unit,
    onEditHost: (HostProfile) -> Unit,
    onDeleteHost: (HostProfile) -> Unit,
    onMoveHost: (Int, Int) -> Unit,
    onAddDirectory: (HostProfile) -> Unit,
    onEditDirectory: (HostProfile, ProjectDirectory) -> Unit,
    onDeleteDirectory: (HostProfile, ProjectDirectory) -> Unit,
    onMoveDirectory: (HostProfile, Int, Int) -> Unit,
    onAddAgent: () -> Unit,
    onEditAgent: (AgentPreset) -> Unit,
    onDeleteAgent: (AgentPreset) -> Unit,
    onMoveAgent: (Int, Int) -> Unit,
) {
    var sidebarVisible by rememberSaveable { mutableStateOf(true) }
    val minimizeSession: (TerminalSessionState) -> Unit = { session ->
        session.isMinimized = true
        if (sessions.getOrNull(activePage)?.task?.id == session.task.id) {
            sessions.indexOfFirst { !it.isMinimized }.takeIf { it >= 0 }?.let(onSelectSession)
        }
    }
    Row(Modifier.fillMaxSize()) {
        AnimatedVisibility(
            visible = sidebarVisible,
            enter = expandHorizontally(),
            exit = shrinkHorizontally()
        ) {
            Row(Modifier.width(300.dp).fillMaxHeight()) {
                PadSidebar(
                    modifier = Modifier.weight(1f).fillMaxHeight(),
                    hosts = hosts,
                    agents = agents,
                    sessions = sessions,
                    tiled = tiled,
                    selectedHost = selectedHost,
                    selectedAgent = selectedAgent,
                    activePage = activePage,
                    onSelectHost = onSelectHost,
                    onSelectAgent = onSelectAgent,
                    onSelectSession = onSelectSession,
                    onStartTask = onStartTask,
                    onCloseSession = onCloseSession,
                    onRenameSession = onRenameSession,
                    onOpenSettings = onOpenSettings,
                    jarvisEnabled = jarvisEnabled,
                    jarvisState = jarvisState,
                    onToggleJarvis = onToggleJarvis,
                    onRefresh = onRefresh,
                    syncLoading = syncLoading,
                    offlineMode = offlineMode,
                    autoSyncEnabled = autoSyncEnabled,
                    quotaFor = quotaFor,
                    onAddHost = onAddHost,
                    onDownloadHost = onDownloadHost,
                    onEditHost = onEditHost,
                    onDeleteHost = onDeleteHost,
                    onMoveHost = onMoveHost,
                    onAddDirectory = onAddDirectory,
                    onEditDirectory = onEditDirectory,
                    onDeleteDirectory = onDeleteDirectory,
                    onMoveDirectory = onMoveDirectory,
                    onAddAgent = onAddAgent,
                    onEditAgent = onEditAgent,
                    onDeleteAgent = onDeleteAgent,
                    onMoveAgent = onMoveAgent,
                )
                Divider(
                    modifier = Modifier.fillMaxHeight().width(1.dp),
                    color = Edge
                )
            }
        }
        PadWorkspaceMain(
            modifier = Modifier.weight(1f).fillMaxHeight(),
            sessions = sessions,
            activePage = activePage,
            tiled = tiled,
            sidebarVisible = sidebarVisible,
            onToggleSidebar = { sidebarVisible = !sidebarVisible },
            onToggleTiled = onToggleTiled,
            onSelectSession = onSelectSession,
            onMinimizeSession = minimizeSession,
            onCloseSession = onCloseSession,
            onRenameSession = onRenameSession,
            selectedHost = selectedHost,
            selectedAgent = selectedAgent,
            onStartTask = onStartTask,
        )
    }
}

@Composable
private fun settingsTextFieldColors() = OutlinedTextFieldDefaults.colors(
    focusedBorderColor = Mint,
    unfocusedBorderColor = Edge,
    focusedLabelColor = Mint,
    unfocusedLabelColor = Muted,
    cursorColor = Mint,
    focusedTextColor = White,
    unfocusedTextColor = White
)

@Composable
private fun settingsSliderColors() = SliderDefaults.colors(
    thumbColor = Mint,
    activeTrackColor = Mint,
    inactiveTrackColor = Edge
)

@Composable
private fun settingsSwitchColors() = SwitchDefaults.colors(
    checkedThumbColor = Ink,
    checkedTrackColor = Mint,
    uncheckedThumbColor = Muted,
    uncheckedTrackColor = Edge
)

@Composable
private fun SettingsCard(
    modifier: Modifier = Modifier,
    shape: androidx.compose.ui.graphics.Shape = RoundedCornerShape(14.dp),
    borderColor: Color = Edge,
    content: @Composable ColumnScope.() -> Unit
) {
    Surface(
        modifier = modifier.fillMaxWidth(),
        color = Panel,
        shape = shape,
        border = BorderStroke(1.dp, borderColor)
    ) {
        Column(
            modifier = Modifier.fillMaxWidth().padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
            content = content
        )
    }
}

@Composable
private fun SettingsCardHeader(
    title: String,
    description: String? = null,
    badge: String? = null,
    badgeContent: @Composable (() -> Unit)? = null
) {
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween
        ) {
            Text(title, color = White, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
            if (badgeContent != null) {
                badgeContent()
            } else if (!badge.isNullOrBlank()) {
                Box(
                    modifier = Modifier
                        .background(PanelRaised, RoundedCornerShape(6.dp))
                        .border(1.dp, Edge, RoundedCornerShape(6.dp))
                        .padding(horizontal = 8.dp, vertical = 2.dp)
                ) {
                    Text(badge, color = Muted, fontSize = 11.sp, fontWeight = FontWeight.Medium)
                }
            }
        }
        if (!description.isNullOrBlank()) {
            Text(description, color = Muted, fontSize = 12.sp, lineHeight = 17.sp)
        }
    }
}

@Composable
private fun SettingsSwitchRow(
    title: String,
    description: String? = null,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    modifier: Modifier = Modifier
) {
    Row(
        modifier = modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(title, color = White, fontSize = 13.sp, fontWeight = FontWeight.Medium)
            if (!description.isNullOrBlank()) {
                Text(description, color = Muted, fontSize = 11.sp, lineHeight = 16.sp)
            }
        }
        Switch(
            checked = checked,
            onCheckedChange = onCheckedChange,
            colors = settingsSwitchColors()
        )
    }
}

@Composable
private fun <T> SettingsSegmentedTab(
    items: List<Pair<T, String>>,
    selectedItem: T,
    onSelect: (T) -> Unit,
    modifier: Modifier = Modifier
) {
    Surface(
        modifier = modifier.fillMaxWidth(),
        shape = RoundedCornerShape(12.dp),
        color = PanelRaised,
        border = BorderStroke(1.dp, Edge)
    ) {
        Row(
            modifier = Modifier.padding(4.dp),
            horizontalArrangement = Arrangement.spacedBy(4.dp)
        ) {
            items.forEach { (key, label) ->
                val isSelected = key == selectedItem
                Box(
                    modifier = Modifier
                        .weight(1f)
                        .clip(RoundedCornerShape(9.dp))
                        .background(if (isSelected) Mint.copy(alpha = 0.18f) else Color.Transparent)
                        .border(1.dp, if (isSelected) Mint else Color.Transparent, RoundedCornerShape(9.dp))
                        .clickable { onSelect(key) }
                        .padding(vertical = 9.dp),
                    contentAlignment = Alignment.Center
                ) {
                    Text(
                        text = label,
                        color = if (isSelected) Mint else Muted,
                        fontSize = 13.sp,
                        fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Normal
                    )
                }
            }
        }
    }
}

@Composable
private fun SettingsChoicePill(
    selected: Boolean,
    onClick: () -> Unit,
    content: @Composable () -> Unit
) {
    Surface(
        color = if (selected) Mint.copy(alpha = 0.18f) else PanelRaised,
        shape = RoundedCornerShape(10.dp),
        border = BorderStroke(1.dp, if (selected) Mint else Edge),
        modifier = Modifier.clip(RoundedCornerShape(10.dp)).clickable(onClick = onClick)
    ) {
        Box(Modifier.padding(horizontal = 12.dp, vertical = 7.dp)) {
            content()
        }
    }
}

@Composable
private fun SettingsRadioCard(
    title: String,
    description: String,
    selected: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier
) {
    Surface(
        onClick = onClick,
        modifier = modifier.fillMaxWidth(),
        color = if (selected) Mint.copy(alpha = 0.08f) else Panel,
        shape = RoundedCornerShape(14.dp),
        border = BorderStroke(1.dp, if (selected) Mint else Edge)
    ) {
        Row(
            modifier = Modifier.padding(16.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            Box(
                modifier = Modifier
                    .size(20.dp)
                    .clip(CircleShape)
                    .border(2.dp, if (selected) Mint else Muted.copy(alpha = 0.6f), CircleShape),
                contentAlignment = Alignment.Center
            ) {
                if (selected) {
                    Box(
                        modifier = Modifier
                            .size(10.dp)
                            .clip(CircleShape)
                            .background(Mint)
                    )
                }
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(
                    text = title,
                    color = if (selected) White else White.copy(alpha = 0.85f),
                    fontSize = 14.sp,
                    fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium
                )
                Text(
                    text = description,
                    color = Muted,
                    fontSize = 12.sp,
                    lineHeight = 17.sp
                )
            }
        }
    }
}

@Composable
private fun SettingsPrimaryButton(
    text: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    icon: androidx.compose.ui.graphics.vector.ImageVector? = null,
    enabled: Boolean = true,
    coral: Boolean = false,
    containerColor: Color? = null,
    textColor: Color? = null,
) {
    val bg = containerColor ?: if (coral) Coral else Mint
    val fg = textColor ?: if (coral || bg == Coral) White else Ink
    Button(
        onClick = onClick,
        enabled = enabled,
        modifier = modifier.height(42.dp),
        shape = RoundedCornerShape(10.dp),
        colors = ButtonDefaults.buttonColors(
            containerColor = bg,
            contentColor = fg
        )
    ) {
        if (icon != null) {
            Icon(icon, contentDescription = null, modifier = Modifier.size(16.dp))
            Spacer(Modifier.width(6.dp))
        }
        Text(text, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
    }
}

@Composable
private fun SettingsSecondaryButton(
    text: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    icon: androidx.compose.ui.graphics.vector.ImageVector? = null,
    enabled: Boolean = true
) {
    OutlinedButton(
        onClick = onClick,
        enabled = enabled,
        modifier = modifier.height(42.dp),
        shape = RoundedCornerShape(10.dp),
        border = BorderStroke(1.dp, Edge),
        colors = ButtonDefaults.outlinedButtonColors(
            contentColor = White
        )
    ) {
        if (icon != null) {
            Icon(icon, contentDescription = null, tint = Mint, modifier = Modifier.size(16.dp))
            Spacer(Modifier.width(6.dp))
        }
        Text(text, fontSize = 13.sp, fontWeight = FontWeight.Medium)
    }
}

@Composable
private fun SettingsScreen(
    store: LocalStore,
    appTheme: String,
    onAppThemeChange: (String) -> Unit,
    appUpdateState: dev.remote.terminal.update.AppUpdateState,
    onCheckAppUpdate: () -> Unit,
    onStartAppUpdate: () -> Unit,
    onCancelAppUpdate: () -> Unit,
    onInstallAppUpdate: (java.io.File) -> Unit,
    hosts: List<HostProfile> = emptyList(),
    agents: List<AgentPreset> = emptyList(),
    syncUrl: String,
    offlineMode: Boolean,
    autoSyncEnabled: Boolean,
    syncIntervalSeconds: Int,
    onOfflineModeChange: (Boolean) -> Unit,
    onAutoSyncEnabledChange: (Boolean) -> Unit,
    onSyncIntervalSecondsChange: (Int) -> Unit,
    syncUsername: String,
    onSyncSettingsChange: (String, String) -> Unit,
    onLogin: () -> Unit,
    enabled: Boolean,
    delaySeconds: Int,
    quotaIntervalSeconds: Int,
    onQuotaIntervalChange: (Int) -> Unit,
    onEnabledChange: (Boolean) -> Unit,
    onDelaySecondsChange: (Int) -> Unit,
    deviceLayoutMode: String,
    onDeviceLayoutModeChange: (String) -> Unit,
    isTablet: Boolean,
    jarvisEnabled: Boolean = store.loadJarvisEnabled(),
    onJarvisEnabledChange: ((Boolean) -> Unit)? = null,
    onBack: () -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var publicKey by remember { mutableStateOf(store.sshPublicKey()) }
    var generating by remember { mutableStateOf(false) }
    var keyMessage by remember { mutableStateOf("") }
    var voiceMessage by remember { mutableStateOf("") }
    var draftSyncUrl by rememberSaveable(syncUrl) { mutableStateOf(syncUrl) }
    var draftSyncInterval by remember(syncIntervalSeconds) { mutableStateOf(syncIntervalSeconds.toFloat()) }
    var draftDelay by remember(delaySeconds) { mutableStateOf(delaySeconds.toFloat()) }
    var draftQuotaInterval by remember(quotaIntervalSeconds) { mutableStateOf(quotaIntervalSeconds.toFloat()) }
    var watchSpeakEnabled by remember(store) { mutableStateOf(store.loadJarvisWatchSpeakEnabled()) }
    var watchNotificationsEnabled by remember {
        mutableStateOf(androidx.core.app.NotificationManagerCompat.from(context).areNotificationsEnabled())
    }
    val watchPermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {
        watchNotificationsEnabled = androidx.core.app.NotificationManagerCompat.from(context).areNotificationsEnabled()
    }
    var stallRingtoneUri by remember(store) { mutableStateOf(store.loadJarvisStallRingtoneUri()) }
    val stallRingtonePicker = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        if (result.resultCode != android.app.Activity.RESULT_OK) return@rememberLauncherForActivityResult
        val picked = if (android.os.Build.VERSION.SDK_INT >= 33) {
            result.data?.getParcelableExtra(android.media.RingtoneManager.EXTRA_RINGTONE_PICKED_URI, Uri::class.java)
        } else {
            @Suppress("DEPRECATION")
            result.data?.getParcelableExtra(android.media.RingtoneManager.EXTRA_RINGTONE_PICKED_URI) as? Uri
        }
        stallRingtoneUri = picked?.toString()
        store.saveJarvisStallRingtoneUri(stallRingtoneUri)
    }
    var localJarvisEnabled by remember(jarvisEnabled) { mutableStateOf(jarvisEnabled) }
    var jarvisWakeWord by remember { mutableStateOf(store.loadJarvisWakeWord()) }
    fun updateWakeWord(value: String) {
        jarvisWakeWord = value
        val word = value.trim().ifBlank { "贾维斯" }
        store.saveJarvisWakeWord(word)
        dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.config.wakeWord = word
    }
    var jarvisNotifyFinished by remember { mutableStateOf(store.loadJarvisNotifyFinished()) }
    var jarvisBluetoothSco by remember { mutableStateOf(store.loadJarvisBluetoothSco()) }
    var jarvisTargetHostId by remember { mutableStateOf(store.loadJarvisTargetHostId()) }
    var jarvisTargetAgentCmd by remember { mutableStateOf(store.loadJarvisTargetAgentCommand()) }
    var jarvisModel by remember { mutableStateOf(store.loadJarvisModel()) }
    var jarvisEffort by remember { mutableStateOf(store.loadJarvisEffort()) }
    var jarvisUsesApi by remember(store) { mutableStateOf(store.loadJarvisUsesModelApi()) }


    var selectedSection by rememberSaveable { mutableStateOf<String?>(null) }
    val section = selectedSection?.let(SettingsSection::valueOf)
    var apiDraftDirty by remember { mutableStateOf(false) }
    var apiFormBusy by remember { mutableStateOf(false) }
    var afterDiscard by remember { mutableStateOf<(() -> Unit)?>(null) }
    fun leaveModelApi(action: () -> Unit) {
        if (apiFormBusy) return
        if (apiDraftDirty) afterDiscard = action else action()
    }
    fun saveSyncAddress() {
        val url = draftSyncUrl.trim()
        if (url != syncUrl) onSyncSettingsChange(url, "")
    }
    fun finish() {
        if (section == SettingsSection.SYNC) saveSyncAddress()
        if (section == SettingsSection.MODEL && jarvisUsesApi) {
            leaveModelApi { selectedSection = null }
        } else if (section != null) {
            selectedSection = null
        } else {
            onBack()
        }
    }
    BackHandler { finish() }
    afterDiscard?.let { navigate ->
        AlertDialog(
            onDismissRequest = { afterDiscard = null },
            title = { Text("API 配置尚未保存") },
            text = { Text("可继续编辑并保存，或放弃本次修改。") },
            confirmButton = { TextButton(onClick = { afterDiscard = null }) { Text("继续编辑") } },
            dismissButton = {
                TextButton(onClick = {
                    afterDiscard = null
                    apiDraftDirty = false
                    navigate()
                }) { Text("放弃修改") }
            }
        )
    }

    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        Column(Modifier.widthIn(max = 680.dp).fillMaxSize().imePadding().padding(horizontal = 20.dp)) {
            Row(
                Modifier.fillMaxWidth().padding(top = 8.dp, bottom = 12.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                IconButton(onClick = { finish() }) {
                    Icon(Icons.Default.ArrowBack, contentDescription = "返回", tint = White)
                }
                Column(Modifier.weight(1f)) {
                    if (section != null) Text("设置", color = Muted, fontSize = 11.sp)
                    Text(section?.title ?: "设置", color = White, fontSize = 20.sp, fontWeight = FontWeight.SemiBold)
                }
                if (section != null) TextButton(onClick = { finish() }) { Text("完成", color = Mint) }
            }
            val overviewScroll = rememberScrollState()
            androidx.compose.runtime.key(section) {
                val scroll = if (section == null) overviewScroll else rememberScrollState()
                val contentModifier = Modifier.fillMaxWidth().weight(1f).padding(bottom = 24.dp)
                val hasInnerScrolling = section in setOf(
                    SettingsSection.DOWNLOADS,
                    SettingsSection.WECHAT_CONTACTS,
                    SettingsSection.MEETINGS,
                    SettingsSection.AUTO_CONFIRM_RECORDS,
                )
                Column(
                    if (hasInnerScrolling) contentModifier else contentModifier.verticalScroll(scroll),
                    verticalArrangement = Arrangement.spacedBy(14.dp)
                ) {
                    when (section) {
                        null -> {
                            SettingsGroup("Jarvis 与自动化") {
                                SettingsLink(SettingsSection.MODEL,
                                    when {
                                        !jarvisUsesApi -> "远端 CLI · ${jarvisModel.ifBlank { "默认模型" }}"
                                        !store.hasJarvisModelApiKey() -> "模型 API · 待配置"
                                        else -> "模型 API · ${store.loadJarvisModelApiName()}"
                                    },
                                    AgentCyberVector) { selectedSection = SettingsSection.MODEL.name }
                                SettingsLink(SettingsSection.VOICE,
                                    if (localJarvisEnabled) "已启用 · ${jarvisWakeWord.ifBlank { "贾维斯" }}" else "语音未启用",
                                    Icons.Default.Mic) { selectedSection = SettingsSection.VOICE.name }
                                SettingsLink(
                                    SettingsSection.MEETINGS,
                                    "${dev.remote.terminal.jarvis.meeting.MeetingStore(context).loadRecords().size} 场 · 实时转写与要点纪要",
                                    Icons.Default.History,
                                ) { selectedSection = SettingsSection.MEETINGS.name }
                                SettingsLink(
                                    SettingsSection.MONITOR,
                                    if (watchSpeakEnabled) "蓝牙耳机播报" else "手机响铃／震动",
                                    Icons.Default.Settings,
                                ) { selectedSection = SettingsSection.MONITOR.name }
                            }
                            SettingsGroup("微信") {
                                SettingsLink(
                                    SettingsSection.WECHAT_CONTACTS,
                                    "本机加密保存 · ${store.loadWechatFriendOpenIdMappings().size} 位好友",
                                    Icons.Default.Share,
                                ) { selectedSection = SettingsSection.WECHAT_CONTACTS.name }
                            }
                            SettingsGroup("远程开发") {
                                SettingsLink(SettingsSection.SYNC,
                                    when {
                                        offlineMode -> "离线模式"
                                        syncUsername.isBlank() -> "未登录"
                                        autoSyncEnabled -> "$syncUsername · 自动同步"
                                        else -> syncUsername
                                    },
                                    Icons.Default.Refresh) { selectedSection = SettingsSection.SYNC.name }
                                SettingsLink(SettingsSection.SSH, if (publicKey != null) "已生成公钥" else "尚未生成密钥",
                                    Icons.Default.Dns) { selectedSection = SettingsSection.SSH.name }
                                SettingsLink(SettingsSection.TERMINAL, "自动回车${if (enabled) "已开启" else "已关闭"} · 额度刷新",
                                    Icons.Default.Terminal) { selectedSection = SettingsSection.TERMINAL.name }
                                SettingsLink(SettingsSection.AUTO_CONFIRM_RECORDS,
                                    "${dev.remote.terminal.ssh.AutoConfirmEngine.loadDecisionRecords().size} 条记录 · 查看问题和选择",
                                    Icons.Default.History) { selectedSection = SettingsSection.AUTO_CONFIRM_RECORDS.name }
                            }
                            SettingsGroup("更新") {
                                SettingsLink(
                                    SettingsSection.APP_UPDATE,
                                    when {
                                        appUpdateState.downloading && appUpdateState.offer != null ->
                                            "v${BuildConfig.VERSION_NAME} → v${appUpdateState.offer.versionName} · ${appUpdateState.progress}%"
                                        appUpdateState.offer != null ->
                                            "当前 v${BuildConfig.VERSION_NAME} · 可更新 v${appUpdateState.offer.versionName}"
                                        appUpdateState.checking -> "当前 v${BuildConfig.VERSION_NAME} · 正在检查"
                                        appUpdateState.error != null -> "当前 v${BuildConfig.VERSION_NAME} · 检查失败"
                                        else -> "当前 v${BuildConfig.VERSION_NAME} · 点击检查版本"
                                    },
                                    Icons.Default.Download,
                                ) { selectedSection = SettingsSection.APP_UPDATE.name }
                            }
                            SettingsGroup("设备") {
                                SettingsLink(
                                    SettingsSection.DOWNLOADS,
                                    "${store.loadDownloadedFileRecords().size} 个文件 · 查看、预览或分享",
                                    Icons.Default.Download,
                                ) { selectedSection = SettingsSection.DOWNLOADS.name }
                                SettingsLink(SettingsSection.LAYOUT,
                                    when (deviceLayoutMode) { "pad" -> "Pad 模式"; "phone" -> "手机模式"; else -> "自动检测" },
                                    Icons.Default.GridView) { selectedSection = SettingsSection.LAYOUT.name }
                                SettingsLink(SettingsSection.BACKGROUND, "熄屏运行与电池优化",
                                    Icons.Default.Settings) { selectedSection = SettingsSection.BACKGROUND.name }
                            }
                            SettingsGroup("外观") {
                                SettingsLink(
                                    SettingsSection.APPEARANCE,
                                    when (appTheme) { "football_classic" -> "球场经典 · 实况足球风格"; "fc_red_white" -> "FC 红白风"; else -> "默认深色 · 选择主题" },
                                    Icons.Default.Settings,
                                ) { selectedSection = SettingsSection.APPEARANCE.name }
                            }
                        }
                        SettingsSection.APP_UPDATE -> {
                            SettingsCard {
                                SettingsCardHeader(
                                    title = "应用更新",
                                    description = appUpdateState.message.ifBlank { "检查更新、下载并校验安装包" },
                                    badge = if (appUpdateState.downloading) "${appUpdateState.progress}%" else appUpdateState.offer?.versionName,
                                )
                                Text("当前版本：v${BuildConfig.VERSION_NAME}", color = Muted, fontSize = 12.sp)
                                if (BuildConfig.APP_BUILD_TIME.isNotBlank()) {
                                    Text("构建时间：${BuildConfig.APP_BUILD_TIME}", color = Muted, fontSize = 12.sp)
                                }
                                appUpdateState.offer?.let { update ->
                                    Text("可更新版本：v${update.versionName}", color = Mint, fontSize = 12.sp, fontWeight = FontWeight.Medium)
                                }
                                if (appUpdateState.downloading || appUpdateState.progress > 0) {
                                    androidx.compose.material3.LinearProgressIndicator(
                                        progress = { appUpdateState.progress / 100f },
                                        modifier = Modifier.fillMaxWidth(), color = Mint, trackColor = Edge,
                                    )
                                }
                                appUpdateState.error?.let { Text(it, color = Coral, fontSize = 12.sp) }
                                appUpdateState.offer?.updateLog?.takeIf { it.isNotBlank() }?.let { Text(it, color = Muted, fontSize = 12.sp) }
                                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    if (appUpdateState.downloading) {
                                        OutlinedButton(onClick = onCancelAppUpdate) { Text("停止下载") }
                                    } else if (appUpdateState.downloadedFile != null) {
                                        Button(onClick = { onInstallAppUpdate(appUpdateState.downloadedFile) }) { Text("安装更新") }
                                    } else if (appUpdateState.offer != null) {
                                        Button(onClick = onStartAppUpdate) { Text(if (appUpdateState.progress > 0) "继续下载" else "下载更新") }
                                    }
                                    OutlinedButton(onClick = onCheckAppUpdate, enabled = !appUpdateState.checking && !appUpdateState.downloading) {
                                        Text(if (appUpdateState.checking) "检查中…" else "检查版本")
                                    }
                                }
                                Text("下载支持断点续传；安装由 Android 系统确认。", color = Muted, fontSize = 11.sp)
                            }
                        }
                        SettingsSection.MONITOR -> {
                            SettingsCard {
                                SettingsCardHeader(
                                    title = "监工模式",
                                    description = "任务完成、等待操作、卡住或报错时主动提醒。"
                                )
                                SettingsSwitchRow(
                                    title = "蓝牙耳机语音播报",
                                    description = "关闭时使用手机响铃／震动。语音不可用时也使用手机提醒。",
                                    checked = watchSpeakEnabled,
                                    onCheckedChange = {
                                        watchSpeakEnabled = it
                                        store.saveJarvisWatchSpeakEnabled(it)
                                    }
                                )
                                if (!watchNotificationsEnabled && android.os.Build.VERSION.SDK_INT >= 33) {
                                    OutlinedButton(onClick = {
                                        watchPermission.launch(android.Manifest.permission.POST_NOTIFICATIONS)
                                    }) { Text("允许系统通知") }
                                }
                                Text(
                                    "监工提醒铃音：" + (stallRingtoneUri?.let { runCatching { android.media.RingtoneManager.getRingtone(context, Uri.parse(it))?.getTitle(context) }.getOrNull() }
                                        ?: "系统默认通知铃音"),
                                    color = Muted, fontSize = 12.sp,
                                )
                                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    OutlinedButton(onClick = {
                                        val intent = android.content.Intent(android.media.RingtoneManager.ACTION_RINGTONE_PICKER).apply {
                                            putExtra(android.media.RingtoneManager.EXTRA_RINGTONE_TYPE, android.media.RingtoneManager.TYPE_NOTIFICATION)
                                            putExtra(android.media.RingtoneManager.EXTRA_RINGTONE_TITLE, "选择监工提醒铃音")
                                            putExtra(android.media.RingtoneManager.EXTRA_RINGTONE_SHOW_SILENT, false)
                                            putExtra(android.media.RingtoneManager.EXTRA_RINGTONE_SHOW_DEFAULT, true)
                                            putExtra(android.media.RingtoneManager.EXTRA_RINGTONE_EXISTING_URI,
                                                stallRingtoneUri?.let(Uri::parse) ?: android.media.RingtoneManager.getDefaultUri(android.media.RingtoneManager.TYPE_NOTIFICATION))
                                        }
                                        stallRingtonePicker.launch(intent)
                                    }) { Text("选择系统铃音") }
                                    FilledTonalButton(onClick = {
                                        dev.remote.terminal.ssh.AutoConfirmEngine.previewStallRingtone(context, stallRingtoneUri)
                                    }) { Text("试听铃音") }
                                }
                            }
                        }
                        SettingsSection.MODEL -> {
                            SettingsSegmentedTab(
                                items = listOf(false to "远端 CLI", true to "模型 API"),
                                selectedItem = jarvisUsesApi,
                                onSelect = { isApi ->
                                    if (isApi) {
                                        store.saveJarvisUsesModelApi(true)
                                        jarvisUsesApi = true
                                    } else {
                                        leaveModelApi {
                                            store.saveJarvisUsesModelApi(false)
                                            jarvisUsesApi = false
                                        }
                                    }
                                }
                            )
                            if (jarvisUsesApi) {
                                dev.remote.terminal.jarvis.ui.JarvisModelApiSettings(store) { dirty, busy ->
                                    apiDraftDirty = dirty
                                    apiFormBusy = busy
                                }
                            } else {
                                val selectedHostLabel = hosts.firstOrNull { it.id == jarvisTargetHostId }?.name ?: "自动/当前主机"
                                val selectedAgentLabel = agents.firstOrNull { it.command == jarvisTargetAgentCmd }?.name ?: "自动/当前开发者"
                                SettingsCard {
                                    SettingsCardHeader(
                                        title = "模型主机与 CLI 开发者",
                                        description = "选择特定主机环境下的开发者供贾维斯调用（当前：$selectedHostLabel · $selectedAgentLabel）"
                                    )
                                    Text("模型主机", color = Muted, fontSize = 12.sp, fontWeight = FontWeight.Medium)
                                    Row(
                                        modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                                    ) {
                                        val autoSelected = jarvisTargetHostId.isBlank()
                                        SettingsChoicePill(
                                            selected = autoSelected,
                                            onClick = {
                                                jarvisTargetHostId = ""
                                                store.saveJarvisTargetHostId("")
                                                dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.config.targetHostId = ""
                                            }
                                        ) { Text("自动", color = if (autoSelected) Mint else White, fontSize = 12.sp) }
                                        hosts.forEach { h ->
                                            val isSel = jarvisTargetHostId == h.id
                                            SettingsChoicePill(
                                                selected = isSel,
                                                onClick = {
                                                    jarvisTargetHostId = h.id
                                                    store.saveJarvisTargetHostId(h.id)
                                                    dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.config.targetHostId = h.id
                                                }
                                            ) { Text("${h.icon} ${h.name}".trim(), color = if (isSel) Mint else White, fontSize = 12.sp) }
                                        }
                                    }
                                    Text("CLI 入口", color = Muted, fontSize = 12.sp, fontWeight = FontWeight.Medium)
                                    Row(
                                        modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                                    ) {
                                        val autoAgentSel = jarvisTargetAgentCmd.isBlank()
                                        SettingsChoicePill(
                                            selected = autoAgentSel,
                                            onClick = {
                                                jarvisTargetAgentCmd = ""
                                                store.saveJarvisTargetAgentCommand("")
                                                dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.config.targetAgentCommand = ""
                                            }
                                        ) { Text("自动", color = if (autoAgentSel) Mint else White, fontSize = 12.sp) }
                                        agents.filter { dev.remote.terminal.jarvis.model.RemoteCliModel.supports(it.command, "") }.forEach { a ->
                                            val isSel = jarvisTargetAgentCmd == a.command
                                            SettingsChoicePill(
                                                selected = isSel,
                                                onClick = {
                                                    jarvisTargetAgentCmd = a.command
                                                    store.saveJarvisTargetAgentCommand(a.command)
                                                    dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.config.targetAgentCommand = a.command
                                                }
                                            ) {
                                                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                                                    AgentMark(a.icon, 14.dp)
                                                    Text(a.name, color = if (isSel) Mint else White, fontSize = 12.sp)
                                                }
                                            }
                                        }
                                    }
                                }

                                SettingsCard {
                                    SettingsCardHeader(
                                        title = "模型与思考等级",
                                        description = "选择预设模型或填入自定义模型名称，并设定推理思考强度。"
                                    )
                                    Text("模型预设", color = Muted, fontSize = 12.sp, fontWeight = FontWeight.Medium)
                                    val modelPresets = listOf(
                                        "" to "默认",
                                        "Gemini 3.8 Flash" to "Flash 3.8 (极速)",
                                        "Gemini 4 Hydrogen" to "Hydrogen 4",
                                        "Gemini 4 Neon" to "Neon 4",
                                        "Claude Sonnet 5.5" to "Sonnet 5.5",
                                        "gpt-6-luna" to "Codex 6 Luna",
                                        "gpt-5.6-luna" to "Codex 5.6 Luna",
                                        "gpt-5.6-terra" to "Codex 5.6 Terra"
                                    )
                                    Row(
                                        modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                                    ) {
                                        modelPresets.forEach { (value, label) ->
                                            val isSel = jarvisModel == value
                                            SettingsChoicePill(
                                                selected = isSel,
                                                onClick = {
                                                    jarvisModel = value
                                                    store.saveJarvisModel(value)
                                                    dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.config.targetModel = value
                                                }
                                            ) { Text(label, color = if (isSel) Mint else White, fontSize = 12.sp) }
                                        }
                                    }
                                    OutlinedTextField(
                                        value = jarvisModel,
                                        onValueChange = {
                                            jarvisModel = it
                                            store.saveJarvisModel(it)
                                            dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.config.targetModel = it
                                        },
                                        label = { Text("自定义模型名称（留空使用 CLI 默认模型）") },
                                        singleLine = true,
                                        modifier = Modifier.fillMaxWidth(),
                                        colors = settingsTextFieldColors()
                                    )

                                    Text("推理思考等级 (Effort)", color = Muted, fontSize = 12.sp, fontWeight = FontWeight.Medium)
                                    val effortPresets = listOf("low" to "低 (极速)", "medium" to "中", "high" to "高", "xhigh" to "极高", "max" to "极限", "auto" to "默认")
                                    Row(
                                        modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                                    ) {
                                        effortPresets.forEach { (value, label) ->
                                            val isSel = jarvisEffort == value
                                            SettingsChoicePill(
                                                selected = isSel,
                                                onClick = {
                                                    jarvisEffort = value
                                                    store.saveJarvisEffort(value)
                                                    dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.config.targetEffort = value
                                                }
                                            ) { Text(label, color = if (isSel) Mint else White, fontSize = 12.sp) }
                                        }
                                    }
                                }
                            }
                        }
                        SettingsSection.VOICE -> {
                            val jarvisPermissionLauncher = androidx.activity.compose.rememberLauncherForActivityResult(
                                androidx.activity.result.contract.ActivityResultContracts.RequestMultiplePermissions()
                            ) { permissions ->
                                val audioGranted = permissions[android.Manifest.permission.RECORD_AUDIO] == true ||
                                    androidx.core.content.ContextCompat.checkSelfPermission(context, android.Manifest.permission.RECORD_AUDIO) == android.content.pm.PackageManager.PERMISSION_GRANTED
                                if (audioGranted) {
                                    localJarvisEnabled = true
                                    onJarvisEnabledChange?.invoke(true) ?: run {
                                        store.saveJarvisEnabled(true)
                                        dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.toggleEnabled(true)
                                    }
                                } else {
                                    localJarvisEnabled = false
                                    onJarvisEnabledChange?.invoke(false) ?: run {
                                        store.saveJarvisEnabled(false)
                                        dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.toggleEnabled(false)
                                    }
                                    voiceMessage = "需要麦克风权限才能响应「贾维斯」唤醒"
                                }
                            }

                            SettingsCard {
                                SettingsCardHeader(
                                    title = "语音交互控制",
                                    description = "启用麦克风低功耗监听与唤醒词识别，支持放入口袋全盲操。"
                                )
                                SettingsSwitchRow(
                                    title = "启用贾维斯语音控制",
                                    description = "持续在后台监听唤醒词并在唤醒后执行语音命令",
                                    checked = localJarvisEnabled,
                                    onCheckedChange = { wantEnable ->
                                        voiceMessage = ""
                                        if (!wantEnable) {
                                            localJarvisEnabled = false
                                            onJarvisEnabledChange?.invoke(false) ?: run {
                                                store.saveJarvisEnabled(false)
                                                dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.toggleEnabled(false)
                                            }
                                        } else {
                                            val audioOk = androidx.core.content.ContextCompat.checkSelfPermission(context, android.Manifest.permission.RECORD_AUDIO) == android.content.pm.PackageManager.PERMISSION_GRANTED
                                            val btOk = android.os.Build.VERSION.SDK_INT < android.os.Build.VERSION_CODES.S ||
                                                androidx.core.content.ContextCompat.checkSelfPermission(context, android.Manifest.permission.BLUETOOTH_CONNECT) == android.content.pm.PackageManager.PERMISSION_GRANTED
                                            if (audioOk && btOk) {
                                                localJarvisEnabled = true
                                                onJarvisEnabledChange?.invoke(true) ?: run {
                                                    store.saveJarvisEnabled(true)
                                                    dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.toggleEnabled(true)
                                                }
                                            } else {
                                                val reqs = mutableListOf(android.Manifest.permission.RECORD_AUDIO)
                                                if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.S) {
                                                    reqs.add(android.Manifest.permission.BLUETOOTH_CONNECT)
                                                }
                                                jarvisPermissionLauncher.launch(reqs.toTypedArray())
                                            }
                                        }
                                    }
                                )
                                if (voiceMessage.isNotBlank()) {
                                    Text(voiceMessage, color = Coral, fontSize = 12.sp)
                                }
                                if (localJarvisEnabled) {
                                    val jarvisDiagStatus by dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.diagnosticStatus.collectAsState()
                                    OutlinedTextField(
                                        value = jarvisWakeWord,
                                        onValueChange = ::updateWakeWord,
                                        label = { Text("唤醒词") },
                                        singleLine = true,
                                        modifier = Modifier.fillMaxWidth(),
                                        colors = settingsTextFieldColors()
                                    )
                                    OutlinedButton(onClick = { updateWakeWord("老六") }) { Text("使用“老六”") }
                                    val coordinator = dev.remote.terminal.jarvis.coordinator.JarvisCoordinator
                                    val speakerEnrollment by coordinator.speakerEnrollment.collectAsState()
                                    val hasSpeaker = remember(speakerEnrollment) { store.loadJarvisSpeakerProfile() != null }
                                    Text("录入本人声纹后，自动筛掉明显不匹配的旁人语音。", color = Muted, fontSize = 12.sp)
                                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                        OutlinedButton(onClick = coordinator::enrollSpeaker) {
                                            Text(if (hasSpeaker) "重新录入声纹" else "录入本人声纹")
                                        }
                                        if (hasSpeaker) OutlinedButton(onClick = coordinator::clearSpeaker) { Text("删除声纹") }
                                    }
                                    if (speakerEnrollment.isNotBlank()) {
                                        Text(speakerEnrollment, color = Muted, fontSize = 12.sp)
                                    }
                                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                        Box(Modifier.size(8.dp).clip(CircleShape).background(Mint))
                                        Text("监听状态：$jarvisDiagStatus", color = Mint, fontSize = 12.sp)
                                    }
                                    SettingsSecondaryButton(
                                        text = "测试唤醒与发音",
                                        onClick = { dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.triggerManualWake(speakTestPhrase = true) },
                                        modifier = Modifier.fillMaxWidth(),
                                        icon = Icons.Default.Mic
                                    )
                                }
                            }

                            if (localJarvisEnabled) {
                                SettingsCard {
                                    SettingsCardHeader(
                                        title = "音频通道与通报",
                                        description = "管理耳机蓝牙通话通道与开发任务结束后的主动播报通知。"
                                    )
                                    SettingsSwitchRow(
                                        title = "蓝牙耳机 SCO 通话通道",
                                        description = "仅在拾音时短暂开启蓝牙 SCO，播报使用高清媒体通道确保清晰稳定音量",
                                        checked = jarvisBluetoothSco,
                                        onCheckedChange = {
                                            jarvisBluetoothSco = it
                                            store.saveJarvisBluetoothSco(it)
                                            dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.config.bluetoothScoEnabled = it
                                        }
                                    )
                                    SettingsSwitchRow(
                                        title = "任务完成主动耳语通报",
                                        description = "后台开发任务执行完毕退出时，耳机主动汇报完成状态与执行结果",
                                        checked = jarvisNotifyFinished,
                                        onCheckedChange = {
                                            jarvisNotifyFinished = it
                                            store.saveJarvisNotifyFinished(it)
                                            dev.remote.terminal.jarvis.coordinator.JarvisCoordinator.config.notifyOnTaskFinished = it
                                        }
                                    )
                                }

                                var cloudAsrEnabled by remember(store) { mutableStateOf(store.loadJarvisCloudAsrEnabled()) }
                                var cloudAsrUrl by remember(store) { mutableStateOf(store.loadJarvisCloudAsrUrl()) }
                                var cloudAsrModel by remember(store) { mutableStateOf(store.loadJarvisCloudAsrModel()) }
                                var cloudAsrHasKey by remember(store) { mutableStateOf(store.hasJarvisCloudAsrKey()) }
                                var cloudAsrKeyInput by remember { mutableStateOf("") }
                                var cloudAsrStatus by remember { mutableStateOf("") }

                                SettingsCard {
                                    SettingsCardHeader(
                                        title = "混合云端语音识别 (ASR)",
                                        description = "唤醒使用端侧模型；唤醒后对话优先走云端热词识别，断网自动回退本地。"
                                    )
                                    SettingsSwitchRow(
                                        title = "启用云端高精度识别 (Whisper / SenseVoice)",
                                        description = "提高复杂指令与英文编程专业词汇的识别精度",
                                        checked = cloudAsrEnabled,
                                        onCheckedChange = {
                                            cloudAsrEnabled = it
                                            store.saveJarvisCloudAsrEnabled(it)
                                        }
                                    )
                                    if (cloudAsrEnabled) {
                                        OutlinedTextField(
                                            value = cloudAsrUrl,
                                            onValueChange = { cloudAsrUrl = it; cloudAsrStatus = "" },
                                            label = { Text("ASR API Base URL (如 SiliconFlow / Groq / OpenAI)") },
                                            singleLine = true,
                                            modifier = Modifier.fillMaxWidth(),
                                            colors = settingsTextFieldColors()
                                        )
                                        OutlinedTextField(
                                            value = cloudAsrModel,
                                            onValueChange = { cloudAsrModel = it; cloudAsrStatus = "" },
                                            label = { Text("ASR 模型 (如 FunAudioLLM/SenseVoiceSmall / whisper-1)") },
                                            singleLine = true,
                                            modifier = Modifier.fillMaxWidth(),
                                            colors = settingsTextFieldColors()
                                        )
                                        OutlinedTextField(
                                            value = cloudAsrKeyInput,
                                            onValueChange = { cloudAsrKeyInput = it; cloudAsrStatus = "" },
                                            label = { Text(if (cloudAsrHasKey) "ASR API Key (已加密保存，留空不修改)" else "ASR API Key") },
                                            singleLine = true,
                                            modifier = Modifier.fillMaxWidth(),
                                            colors = settingsTextFieldColors()
                                        )
                                        Row(
                                            modifier = Modifier.fillMaxWidth(),
                                            horizontalArrangement = Arrangement.spacedBy(10.dp)
                                        ) {
                                            SettingsPrimaryButton(
                                                text = "保存 ASR 配置",
                                                onClick = {
                                                    store.saveJarvisCloudAsr(cloudAsrUrl, cloudAsrModel, cloudAsrKeyInput)
                                                    if (cloudAsrKeyInput.isNotBlank()) cloudAsrHasKey = true
                                                    cloudAsrKeyInput = ""
                                                    cloudAsrStatus = "混合云端 ASR 配置已保存"
                                                },
                                                modifier = Modifier.weight(1f)
                                            )
                                            if (cloudAsrHasKey) {
                                                SettingsSecondaryButton(
                                                    text = "清除 Key",
                                                    onClick = {
                                                        store.clearJarvisCloudAsrKey()
                                                        cloudAsrHasKey = false
                                                        cloudAsrKeyInput = ""
                                                        cloudAsrStatus = "已清除 ASR API Key"
                                                    },
                                                    modifier = Modifier.weight(1f)
                                                )
                                            }
                                        }
                                        if (cloudAsrStatus.isNotBlank()) {
                                            Text(cloudAsrStatus, color = Mint, fontSize = 12.sp)
                                        }
                                    }
                                }
                            }
                        }
                        SettingsSection.SYNC -> {
                            SettingsCard {
                                SettingsCardHeader(
                                    title = "同步服务器地址",
                                    description = "配置云端多端同步服务器地址并登录账号，支持多端会话与配置实时漫游。"
                                )
                                OutlinedTextField(
                                    value = draftSyncUrl,
                                    onValueChange = { draftSyncUrl = it },
                                    label = { Text("同步服务地址") },
                                    placeholder = { Text("https://地址:端口") },
                                    singleLine = true,
                                    modifier = Modifier.fillMaxWidth(),
                                    colors = settingsTextFieldColors()
                                )
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.SpaceBetween
                                ) {
                                    Text(
                                        when {
                                            offlineMode -> "离线模式（仅本机独立使用）"
                                            syncUsername.isBlank() -> "当前未登录同步账号"
                                            else -> "当前账号：$syncUsername"
                                        },
                                        color = if (syncUsername.isNotBlank() && !offlineMode) Mint else Muted,
                                        fontSize = 12.sp,
                                        fontWeight = FontWeight.Medium
                                    )
                                }
                                SettingsPrimaryButton(
                                    text = "登录同步账号",
                                    onClick = { saveSyncAddress(); onLogin() },
                                    modifier = Modifier.fillMaxWidth(),
                                    icon = Icons.Default.Refresh
                                )
                            }

                            SettingsCard {
                                SettingsCardHeader(
                                    title = "同步模式与策略",
                                    description = "控制数据同步频率与离线状态。"
                                )
                                SettingsSwitchRow(
                                    title = "离线模式",
                                    description = "开启后仅本机独立使用，不进行任何网络同步",
                                    checked = offlineMode,
                                    onCheckedChange = onOfflineModeChange
                                )
                                SettingsSwitchRow(
                                    title = "跨设备自动同步",
                                    description = "后台定时自动拉取更新；主机配置手动保存仍会上传",
                                    checked = autoSyncEnabled,
                                    onCheckedChange = onAutoSyncEnabledChange
                                )
                                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                    val syncInterval = ((draftSyncInterval / 5f).roundToInt() * 5).coerceIn(5, 300)
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                        verticalAlignment = Alignment.CenterVertically
                                    ) {
                                        Text("自动同步周期", color = White, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                                        Text("${syncInterval} 秒", color = Mint, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                                    }
                                    Slider(
                                        value = draftSyncInterval,
                                        onValueChange = { draftSyncInterval = it },
                                        onValueChangeFinished = { onSyncIntervalSecondsChange(((draftSyncInterval / 5f).roundToInt() * 5).coerceIn(5, 300)) },
                                        valueRange = 5f..300f,
                                        steps = 58,
                                        colors = settingsSliderColors()
                                    )
                                }
                            }
                        }
                        SettingsSection.SSH -> {
                            SettingsCard {
                                SettingsCardHeader(
                                    title = "本机 SSH 密钥对",
                                    description = "生成本机密钥后，将公钥添加到服务器用户的 ~/.ssh/authorized_keys。连接时会优先尝试密钥免密认证。"
                                )
                                if (publicKey == null) {
                                    SettingsPrimaryButton(
                                        text = if (generating) "正在生成密钥…" else "生成本机密钥",
                                        onClick = {
                                            generating = true
                                            scope.launch {
                                                val result = withContext(Dispatchers.IO) { runCatching { store.generateSshKey() } }
                                                result.onSuccess { publicKey = it; keyMessage = "密钥已生成" }
                                                    .onFailure { keyMessage = "生成失败：${it.localizedMessage ?: "未知错误"}" }
                                                generating = false
                                            }
                                        },
                                        enabled = !generating,
                                        modifier = Modifier.fillMaxWidth(),
                                        icon = Icons.Default.Dns
                                    )
                                } else {
                                    Surface(
                                        color = PanelRaised,
                                        shape = RoundedCornerShape(10.dp),
                                        border = BorderStroke(1.dp, Edge),
                                        modifier = Modifier.fillMaxWidth()
                                    ) {
                                        Text(
                                            text = publicKey.orEmpty(),
                                            color = White.copy(alpha = 0.9f),
                                            fontSize = 11.sp,
                                            fontFamily = FontFamily.Monospace,
                                            modifier = Modifier.padding(12.dp)
                                        )
                                    }
                                    SettingsPrimaryButton(
                                        text = "复制公钥",
                                        onClick = {
                                            val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                                            clipboard.setPrimaryClip(ClipData.newPlainText("SSH 公钥", publicKey.orEmpty()))
                                            keyMessage = "公钥已复制到剪贴板"
                                        },
                                        modifier = Modifier.fillMaxWidth(),
                                        icon = Icons.Default.ContentCopy
                                    )
                                }
                                if (keyMessage.isNotEmpty()) {
                                    Text(keyMessage, color = Mint, fontSize = 12.sp, fontWeight = FontWeight.Medium)
                                }
                            }

                            SettingsCard {
                                SettingsCardHeader(
                                    title = "配置指引",
                                    description = "1. 点击「复制公钥」将公钥复制到剪贴板。\n2. 在服务器终端执行：\n   mkdir -p ~/.ssh && chmod 700 ~/.ssh\n   echo '复制的公钥' >> ~/.ssh/authorized_keys\n   chmod 600 ~/.ssh/authorized_keys\n3. 之后新建或连接主机时即可无需密码自动鉴权登录。"
                                )
                            }
                        }
                        SettingsSection.TERMINAL -> {
                            SettingsCard {
                                SettingsCardHeader(
                                    title = "自动回车确认",
                                    description = "对命令行输出中默认“是”或预选中允许的确认提示自动执行回车确认。"
                                )
                                SettingsSwitchRow(
                                    title = "启用自动回车",
                                    description = "断线时暂停倒计时，恢复后重新等待；[y/N] 等默认否的提示需手动确认",
                                    checked = enabled,
                                    onCheckedChange = onEnabledChange
                                )
                                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                    val delaySec = draftDelay.roundToInt()
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                        verticalAlignment = Alignment.CenterVertically
                                    ) {
                                        Text("倒计时延迟", color = White, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                                        Text("${delaySec} 秒", color = Mint, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                                    }
                                    Slider(
                                        value = draftDelay,
                                        onValueChange = { draftDelay = it },
                                        onValueChangeFinished = { onDelaySecondsChange(draftDelay.roundToInt().coerceIn(1, 30)) },
                                        valueRange = 1f..30f,
                                        steps = 28,
                                        colors = settingsSliderColors()
                                    )
                                }
                                Text("倒计时期间在终端中手动输入任何内容将自动取消倒计时。", color = Muted, fontSize = 11.sp)
                            }

                            SettingsCard {
                                SettingsCardHeader(
                                    title = "开发者额度监控",
                                    description = "定期读取并统计远程服务器上各 AI 开发者的 Token 额度与可用状态。"
                                )
                                val quotaSeconds = ((draftQuotaInterval / 5f).roundToInt() * 5).coerceIn(15, 300)
                                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                        verticalAlignment = Alignment.CenterVertically
                                    ) {
                                        Text("刷新周期", color = White, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                                        Text("${quotaSeconds} 秒", color = Mint, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                                    }
                                    Slider(
                                        value = draftQuotaInterval,
                                        onValueChange = { draftQuotaInterval = it },
                                        onValueChangeFinished = { onQuotaIntervalChange(((draftQuotaInterval / 5f).roundToInt() * 5).coerceIn(15, 300)) },
                                        valueRange = 15f..300f,
                                        steps = 56,
                                        colors = settingsSliderColors()
                                    )
                                }
                            }
                        }
                        SettingsSection.AUTO_CONFIRM_RECORDS -> AutoConfirmRecordsSettings()
                        SettingsSection.LAYOUT -> {
                            var draftDeviceLayoutMode by remember(deviceLayoutMode) { mutableStateOf(deviceLayoutMode) }
                            val effectiveIsPad = when (draftDeviceLayoutMode) {
                                "pad" -> true
                                "phone" -> false
                                else -> isTablet
                            }

                            SettingsCard {
                                SettingsCardHeader(
                                    title = "界面布局模式",
                                    description = "针对当前设备屏幕尺寸与使用习惯，选择最适合的多任务界面呈现方式。"
                                )
                            }

                            val layoutOptions = listOf(
                                Triple(
                                    "auto",
                                    "自动检测",
                                    if (isTablet) "当前检测为平板 / 宽屏设备：自动启用 PC 端双栏与平铺多会话布局。"
                                    else "当前检测为手机设备：自动启用紧凑单栏与滑动切换模式。"
                                ),
                                Triple(
                                    "pad",
                                    "Pad 模式 (平板/宽屏)",
                                    "强制开启 PC 端双栏侧边栏、工作区直连以及平铺/多标签交互体验，充分利用屏幕宽度。"
                                ),
                                Triple(
                                    "phone",
                                    "手机模式 (紧凑单栏)",
                                    "强制采用单栏紧凑视图与独立工作区导航，专为单手握持与移动端竖屏操作设计。"
                                )
                            )

                            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                layoutOptions.forEach { (mode, title, desc) ->
                                    val isSelected = draftDeviceLayoutMode == mode
                                    SettingsRadioCard(
                                        title = title,
                                        description = desc,
                                        selected = isSelected,
                                        onClick = {
                                            draftDeviceLayoutMode = mode
                                            onDeviceLayoutModeChange(mode)
                                        }
                                    )
                                }
                            }

                            SettingsCard {
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(12.dp)
                                ) {
                                    Box(
                                        modifier = Modifier
                                            .size(36.dp)
                                            .background(Mint.copy(alpha = 0.12f), RoundedCornerShape(10.dp)),
                                        contentAlignment = Alignment.Center
                                    ) {
                                        Icon(Icons.Default.GridView, contentDescription = null, tint = Mint, modifier = Modifier.size(19.dp))
                                    }
                                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                        Text("当前生效布局", color = Muted, fontSize = 11.sp)
                                        Text(
                                            if (effectiveIsPad) "Pad 双栏工作区模式" else "手机紧凑单栏模式",
                                            color = Mint,
                                            fontSize = 14.sp,
                                            fontWeight = FontWeight.SemiBold
                                        )
                                    }
                                }
                            }
                        }
                        SettingsSection.APPEARANCE -> {
                            SettingsCard {
                                SettingsCardHeader(
                                    title = "界面主题",
                                    description = "球场经典采用夜场草坪绿；FC 红白风采用暖白底、主机红和复古硬边框。会同步到已登录的其他端。",
                                    badge = when (appTheme) { "football_classic" -> "球场经典"; "fc_red_white" -> "FC 红白风"; else -> null },
                                )
                            }
                            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                listOf(
                                    Triple("", "默认深色", "保留当前标准深色界面配色。"),
                                    Triple("football_classic", "球场经典", "深夜球场绿、明亮草坪绿与清晰的比赛状态色。"),
                                    Triple("fc_red_white", "FC 红白风", "暖白机身色、经典主机红和方正像素感边框。"),
                                ).forEach { (theme, title, description) ->
                                    SettingsRadioCard(
                                        title = title,
                                        description = description,
                                        selected = appTheme == theme,
                                        onClick = { onAppThemeChange(theme) },
                                    )
                                }
                            }
                        }
                        SettingsSection.BACKGROUND -> {
                            val isIgnoringBattery = remember { mutableStateOf(TerminalKeepAliveService.isIgnoringBatteryOptimizations(context)) }
                            SettingsCard {
                                SettingsCardHeader(
                                    title = "无限制后台运行 / 忽略电池优化",
                                    description = "保证手机息屏后终端长连接、定时同步与自动确认持续生效，防止系统冻结网络或杀死后台服务。"
                                )
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.SpaceBetween
                                ) {
                                    Row(
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                                        modifier = Modifier.weight(1f)
                                    ) {
                                        Box(
                                            modifier = Modifier
                                                .size(8.dp)
                                                .clip(CircleShape)
                                                .background(if (isIgnoringBattery.value) Mint else Coral)
                                        )
                                        Text(
                                            if (isIgnoringBattery.value) "系统已允许无限制后台运行" else "当前受系统电池优化限制",
                                            color = if (isIgnoringBattery.value) Mint else Coral,
                                            fontSize = 13.sp,
                                            fontWeight = FontWeight.Medium
                                        )
                                    }
                                    if (!isIgnoringBattery.value) {
                                        SettingsPrimaryButton(
                                            text = "去设置",
                                            onClick = { TerminalKeepAliveService.requestIgnoreBatteryOptimizations(context) }
                                        )
                                    }
                                }
                            }

                            SettingsCard {
                                SettingsCardHeader(
                                    title = "系统保活建议",
                                    description = "部分厂商系统会在手机息屏后冻结第三方后台应用网络或清理后台。如需确保任务夜间或熄屏不中断：\n1. 授予上述「忽略电池优化」权限。\n2. 在手机多任务卡片视图中，将本应用下滑加锁锁定。\n3. 允许应用后台自启动与网络权限。"
                                )
                            }
                        }
                        SettingsSection.WECHAT_CONTACTS -> WechatFriendOpenIdSettings(store)
                        SettingsSection.DOWNLOADS -> DownloadHistorySettings(store)
                        SettingsSection.MEETINGS -> MeetingRecordsSettings(context)
                    }
                }
            }
        }
    }
}

private enum class SettingsSection(val title: String) {
    MODEL("模型接入"), VOICE("语音与播报"), SYNC("账号与同步"), SSH("SSH 密钥"),
    TERMINAL("终端与额度"), AUTO_CONFIRM_RECORDS("自动确认记录"), LAYOUT("界面布局"), BACKGROUND("后台运行"),
    WECHAT_CONTACTS("微信好友 OpenID"), DOWNLOADS("下载内容"), MEETINGS("会议记录"),
    APP_UPDATE("应用更新"), MONITOR("监工模式"), APPEARANCE("外观与主题")
}

@Composable
private fun AutoConfirmRecordsSettings() {
    var records by remember { mutableStateOf(dev.remote.terminal.ssh.AutoConfirmEngine.loadDecisionRecords()) }
    Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        SettingsCard {
            SettingsCardHeader(
                title = "自动确认决策记录",
                description = "记录开发会话中已自动确认的高危/操作提示与选择，最多保留 200 条。",
                badge = "${records.size} 条"
            )
            Row(
                Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                SettingsSecondaryButton(
                    text = "刷新",
                    onClick = { records = dev.remote.terminal.ssh.AutoConfirmEngine.loadDecisionRecords() },
                    icon = Icons.Default.Refresh,
                    modifier = Modifier.weight(1f)
                )
                SettingsSecondaryButton(
                    text = "清空记录",
                    onClick = { dev.remote.terminal.ssh.AutoConfirmEngine.clearDecisionRecords(); records = emptyList() },
                    icon = Icons.Default.DeleteOutline,
                    modifier = Modifier.weight(1f)
                )
            }
        }
        if (records.isEmpty()) {
            SettingsCard {
                Text("暂无自动确认记录。", Modifier.fillMaxWidth().padding(vertical = 8.dp), color = Muted, fontSize = 13.sp)
            }
        } else {
            LazyColumn(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                items(records, key = { it.id }) { record ->
                    Surface(
                        color = Panel,
                        shape = RoundedCornerShape(14.dp),
                        border = BorderStroke(1.dp, Edge)
                    ) {
                        Column(
                            Modifier.fillMaxWidth().padding(14.dp),
                            verticalArrangement = Arrangement.spacedBy(8.dp)
                        ) {
                            Row(
                                Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.SpaceBetween,
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Text(
                                    record.taskName.ifBlank { "未命名任务" },
                                    color = White,
                                    fontSize = 14.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    modifier = Modifier.weight(1f),
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis
                                )
                                Box(
                                    Modifier
                                        .background(Mint.copy(alpha = 0.12f), RoundedCornerShape(6.dp))
                                        .padding(horizontal = 7.dp, vertical = 3.dp)
                                ) {
                                    Text(record.promptType, color = Mint, fontSize = 11.sp, fontWeight = FontWeight.Medium)
                                }
                            }
                            Text(
                                java.text.SimpleDateFormat("yyyy-MM-dd HH:mm:ss", java.util.Locale.getDefault()).format(java.util.Date(record.createdAt)),
                                color = Muted,
                                fontSize = 11.sp
                            )
                            Surface(
                                color = PanelRaised,
                                shape = RoundedCornerShape(8.dp),
                                border = BorderStroke(1.dp, Edge.copy(alpha = 0.5f))
                            ) {
                                Column(
                                    Modifier.fillMaxWidth().padding(10.dp),
                                    verticalArrangement = Arrangement.spacedBy(6.dp)
                                ) {
                                    Text("问题：${record.prompt}", color = White.copy(alpha = 0.9f), fontSize = 12.sp)
                                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                        Text("自动选择：", color = Muted, fontSize = 12.sp)
                                        Text(record.selection, color = Mint, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun DownloadHistorySettings(store: LocalStore) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var records by remember(store) { mutableStateOf(store.loadDownloadedFileRecords()) }
    var previewing by remember { mutableStateOf<DownloadPreviewFile?>(null) }

    Column(
        Modifier.fillMaxSize(),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        SettingsCard {
            SettingsCardHeader(
                title = "已下载文件",
                description = "已下载到本机的文件记录（最多保留 100 条）。可直接预览或通过微信分享面板转发给好友。",
                badge = "${records.size} 个文件"
            )
        }

        if (records.isEmpty()) {
            SettingsCard {
                Text("还没有下载记录。", Modifier.fillMaxWidth().padding(vertical = 8.dp), color = Muted, fontSize = 13.sp)
            }
        } else {
            LazyColumn(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                items(records, key = { it.id }) { record ->
                    Surface(color = Panel, shape = RoundedCornerShape(14.dp), border = BorderStroke(1.dp, Edge)) {
                        Column(Modifier.fillMaxWidth().padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            Row(
                                Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Box(
                                    Modifier
                                        .size(38.dp)
                                        .background(Mint.copy(alpha = 0.12f), RoundedCornerShape(10.dp)),
                                    contentAlignment = Alignment.Center
                                ) {
                                    Icon(Icons.Default.Description, contentDescription = null, tint = Mint, modifier = Modifier.size(20.dp))
                                }
                                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                    Text(
                                        record.displayName,
                                        color = White,
                                        fontSize = 14.sp,
                                        fontWeight = FontWeight.SemiBold,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis
                                    )
                                    Text(
                                        "${record.hostName} · ${formatFileSize(record.sizeBytes)} · ${java.text.SimpleDateFormat("MM-dd HH:mm", java.util.Locale.getDefault()).format(java.util.Date(record.downloadedAt))}",
                                        color = Muted,
                                        fontSize = 11.sp
                                    )
                                }
                                IconButton(
                                    onClick = {
                                        store.deleteDownloadedFileRecord(record.id)
                                        records = store.loadDownloadedFileRecords()
                                    },
                                    modifier = Modifier.size(34.dp)
                                ) {
                                    Icon(Icons.Default.DeleteOutline, contentDescription = "移除下载记录", tint = Coral, modifier = Modifier.size(18.dp))
                                }
                            }
                            Surface(
                                color = PanelRaised,
                                shape = RoundedCornerShape(8.dp),
                                border = BorderStroke(1.dp, Edge.copy(alpha = 0.5f))
                            ) {
                                Text(
                                    record.localPath.ifBlank { record.uri },
                                    modifier = Modifier.fillMaxWidth().padding(horizontal = 10.dp, vertical = 7.dp),
                                    color = Muted,
                                    fontSize = 11.sp,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    fontFamily = FontFamily.Monospace
                                )
                            }
                            Row(
                                Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                val isPreviewable = previewMimeType(record.displayName, record.sizeBytes) != null
                                SettingsSecondaryButton(
                                    text = if (isPreviewable) "预览" else "打开",
                                    onClick = {
                                        val mime = previewMimeType(record.displayName, record.sizeBytes)
                                        if (mime != null) {
                                            scope.launch {
                                                runCatching {
                                                    val downloaded = PhoneDownloadedFile(Uri.parse(record.uri), record.localPath, record.displayName, record.mimeType, record.sizeBytes)
                                                    val copy = cacheDownloadedFileForPreview(context, downloaded)
                                                    previewing = DownloadPreviewFile(copy, mime, record.displayName, Uri.parse(record.uri), record.localPath)
                                                }.onFailure { Toast.makeText(context, "无法打开文件：${it.message ?: "文件不可用"}", Toast.LENGTH_LONG).show() }
                                            }
                                        } else {
                                            runCatching {
                                                val intent = android.content.Intent(android.content.Intent.ACTION_VIEW).apply {
                                                    setDataAndType(Uri.parse(record.uri), record.mimeType)
                                                    addFlags(android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                                }
                                                context.startActivity(android.content.Intent.createChooser(intent, record.displayName))
                                            }.onFailure { Toast.makeText(context, "没有可打开此文件的应用。", Toast.LENGTH_LONG).show() }
                                        }
                                    },
                                    modifier = Modifier.weight(1f)
                                )
                                SettingsSecondaryButton(
                                    text = "发送好友",
                                    onClick = {
                                        runCatching {
                                            openWechatShare(context, fileUri = Uri.parse(record.uri), mimeType = record.mimeType, recipient = "选择好友")
                                        }.onFailure { Toast.makeText(context, "无法打开微信分享：${it.message ?: "请重试"}", Toast.LENGTH_LONG).show() }
                                    },
                                    icon = Icons.Default.Share,
                                    modifier = Modifier.weight(1f)
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    previewing?.let { file -> RemoteFilePreviewDialog(file, onDismiss = { file.file.delete(); previewing = null }) }
}

@Composable
private fun MeetingRecordsSettings(context: Context) {
    val meetingStore = remember(context) { dev.remote.terminal.jarvis.meeting.MeetingStore(context) }
    val runtime by dev.remote.terminal.jarvis.meeting.MeetingRecordingRuntime.state.collectAsState()
    val hasDeepSeekKey = remember(context) { LocalStore(context).hasJarvisModelApiKey() }
    var records by remember(meetingStore) { mutableStateOf(meetingStore.loadRecords()) }
    var selectedId by remember { mutableStateOf<String?>(null) }
    var clock by remember { mutableStateOf(System.currentTimeMillis()) }
    var exportId by remember { mutableStateOf<String?>(null) }
    var summaryProvider by remember(meetingStore) { mutableStateOf(meetingStore.loadSummaryProvider()) }

    val microphonePermission = rememberLauncherForActivityResult(
        androidx.activity.result.contract.ActivityResultContracts.RequestPermission(),
    ) { granted ->
        if (granted) dev.remote.terminal.jarvis.meeting.MeetingRecordingService.start(context)
        else Toast.makeText(context, "需要麦克风权限才能记录会议。", Toast.LENGTH_LONG).show()
    }
    val exportLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.CreateDocument("text/markdown"),
    ) { uri ->
        val record = exportId?.let(meetingStore::loadRecord)
        if (uri != null && record != null) {
            runCatching {
                context.contentResolver.openOutputStream(uri, "w")?.bufferedWriter(Charsets.UTF_8)?.use {
                    it.write(meetingStore.exportMarkdown(record))
                } ?: error("无法写入所选位置。")
            }.onSuccess { Toast.makeText(context, "会议纪要已导出。", Toast.LENGTH_SHORT).show() }
                .onFailure { Toast.makeText(context, "导出失败：${it.message ?: "请重试"}", Toast.LENGTH_LONG).show() }
        }
        exportId = null
    }

    LaunchedEffect(Unit) {
        val active = meetingStore.loadActiveMeeting()
        if (active != null && !runtime.isRecording) {
            dev.remote.terminal.jarvis.meeting.MeetingRecordingService.start(context, active.id)
        }
    }
    LaunchedEffect(runtime.isRecording, runtime.isSummarizing) {
        while (runtime.isRecording) {
            records = meetingStore.loadRecords()
            clock = System.currentTimeMillis()
            kotlinx.coroutines.delay(1000L)
        }
        records = meetingStore.loadRecords()
    }
    LaunchedEffect(runtime.record?.id, runtime.record?.status, runtime.record?.summary, runtime.record?.endedAt) {
        records = meetingStore.loadRecords()
    }

    val selectedRecord = selectedId?.let(meetingStore::loadRecord)
    if (selectedRecord != null) {
        MeetingRecordDetail(
            record = selectedRecord,
            store = meetingStore,
            onBack = { selectedId = null; records = meetingStore.loadRecords() },
            onExport = { record -> exportId = record.id; exportLauncher.launch("${record.title}.md") },
        )
        return
    }

    Column(
        Modifier.fillMaxSize(),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        SettingsCard(borderColor = if (runtime.isRecording) Mint.copy(alpha = .6f) else Edge) {
            SettingsCardHeader(
                title = "实时会议转写与纪要",
                description = "可从这里开始，也可语音说“贾维斯，开始会议记录”；结束时说“结束会议记录”。转写阶段不消耗模型 Token，内容分段落盘，异常退出后可恢复。"
            )
            Text("纪要整理方式", color = White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
            SettingsSegmentedTab(
                items = listOf("cli" to "远端 CLI", "deepseek" to "DeepSeek"),
                selectedItem = summaryProvider,
                onSelect = {
                    summaryProvider = it
                    meetingStore.saveSummaryProvider(it)
                }
            )
            Text(
                if (summaryProvider == "deepseek") {
                    if (hasDeepSeekKey)
                        "DeepSeek 使用已保存的 Jarvis API Key；请确认 API 地址为 api.deepseek.com。"
                    else "请先在设置的 Jarvis 模型 API 中配置 DeepSeek 地址和 Key。"
                } else "远端 CLI 使用 Jarvis 当前配置的开发者命令整理纪要。",
                color = Muted,
                fontSize = 11.sp,
            )
            if (runtime.isRecording) {
                val record = runtime.record
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    Box(
                        Modifier
                            .size(10.dp)
                            .clip(CircleShape)
                            .background(Mint)
                    )
                    Text(
                        "正在记录 · ${record?.title.orEmpty()}",
                        color = Mint,
                        fontWeight = FontWeight.SemiBold,
                        fontSize = 14.sp
                    )
                }
                record?.let {
                    Text(
                        "开始 ${dev.remote.terminal.jarvis.meeting.MeetingStore.formatDateTime(it.startedAt)} · 已记录 ${dev.remote.terminal.jarvis.meeting.MeetingStore.formatDuration((clock - it.startedAt).coerceAtLeast(0L))}",
                        color = Muted,
                        fontSize = 11.sp
                    )
                }
                if (runtime.message.isNotBlank()) {
                    Text(runtime.message, color = Muted, fontSize = 11.sp, maxLines = 2)
                }
                runtime.record?.transcript?.takeLast(260)?.takeIf { it.isNotBlank() }?.let {
                    Surface(
                        color = PanelRaised,
                        shape = RoundedCornerShape(8.dp),
                        border = BorderStroke(1.dp, Edge.copy(alpha = 0.5f))
                    ) {
                        Text(
                            "“$it”",
                            Modifier.fillMaxWidth().padding(10.dp),
                            color = White,
                            fontSize = 12.sp,
                            maxLines = 3,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                }
                SettingsPrimaryButton(
                    text = "结束会议并生成要点",
                    onClick = { dev.remote.terminal.jarvis.meeting.MeetingRecordingService.stop(context) },
                    containerColor = Coral,
                    textColor = White
                )
            } else if (runtime.isSummarizing) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    CircularProgressIndicator(
                        modifier = Modifier.size(16.dp),
                        strokeWidth = 2.dp,
                        color = Mint
                    )
                    Text("正在整理会议要点…", color = Mint, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
                }
            } else {
                SettingsPrimaryButton(
                    text = "开始记录会议",
                    icon = Icons.Default.Mic,
                    onClick = {
                        if (androidx.core.content.ContextCompat.checkSelfPermission(context, android.Manifest.permission.RECORD_AUDIO) == android.content.pm.PackageManager.PERMISSION_GRANTED) {
                            dev.remote.terminal.jarvis.meeting.MeetingRecordingService.start(context)
                        } else microphonePermission.launch(android.Manifest.permission.RECORD_AUDIO)
                    }
                )
                Text("会议记录会保存到本机；不会保存原始录音。", color = Muted, fontSize = 11.sp)
            }
        }

        Row(
            Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically
        ) {
            Text("历史会议", color = White, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
            Row(verticalAlignment = Alignment.CenterVertically) {
                TextButton(onClick = { records = meetingStore.loadRecords(); clock = System.currentTimeMillis() }) {
                    Text("刷新", color = Mint, fontSize = 12.sp)
                }
                Box(
                    Modifier
                        .background(PanelRaised, RoundedCornerShape(6.dp))
                        .border(BorderStroke(1.dp, Edge), RoundedCornerShape(6.dp))
                        .padding(horizontal = 8.dp, vertical = 2.dp)
                ) {
                    Text("${records.size} 场", color = Muted, fontSize = 11.sp, fontWeight = FontWeight.Medium)
                }
            }
        }

        if (records.isEmpty()) {
            SettingsCard {
                Text("暂无会议记录。开始一场会议后，转写和纪要会保存在这里。", Modifier.fillMaxWidth().padding(vertical = 8.dp), color = Muted, fontSize = 13.sp)
            }
        } else {
            LazyColumn(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                items(records, key = { it.id }) { record ->
                    Surface(
                        onClick = { selectedId = record.id },
                        color = Panel,
                        shape = RoundedCornerShape(14.dp),
                        border = BorderStroke(1.dp, if (record.status == "recording") Mint.copy(alpha = .55f) else Edge),
                    ) {
                        Column(Modifier.fillMaxWidth().padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Row(
                                Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.SpaceBetween,
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Text(
                                    record.title,
                                    color = White,
                                    fontSize = 14.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.weight(1f)
                                )
                                if (record.status == "recording") {
                                    Box(
                                        Modifier
                                            .background(Mint.copy(alpha = 0.15f), RoundedCornerShape(6.dp))
                                            .padding(horizontal = 7.dp, vertical = 3.dp)
                                    ) {
                                        Text("记录中", color = Mint, fontSize = 11.sp, fontWeight = FontWeight.Medium)
                                    }
                                } else if (record.status == "summarizing") {
                                    Box(
                                        Modifier
                                            .background(Blue.copy(alpha = 0.15f), RoundedCornerShape(6.dp))
                                            .padding(horizontal = 7.dp, vertical = 3.dp)
                                    ) {
                                        Text("整理中", color = Blue, fontSize = 11.sp, fontWeight = FontWeight.Medium)
                                    }
                                }
                            }
                            Surface(
                                color = PanelRaised,
                                shape = RoundedCornerShape(8.dp),
                                border = BorderStroke(1.dp, Edge.copy(alpha = 0.5f))
                            ) {
                                Row(
                                    Modifier.fillMaxWidth().padding(horizontal = 10.dp, vertical = 6.dp),
                                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                                ) {
                                    MeetingTimeField("开始", dev.remote.terminal.jarvis.meeting.MeetingStore.formatDateTime(record.startedAt), Modifier.weight(1.25f))
                                    MeetingTimeField("结束", if (record.endedAt > 0) dev.remote.terminal.jarvis.meeting.MeetingStore.formatDateTime(record.endedAt) else "进行中", Modifier.weight(1.25f))
                                    val duration = if (record.status == "recording") (clock - record.startedAt).coerceAtLeast(0L) else record.durationMillis
                                    MeetingTimeField("时长", dev.remote.terminal.jarvis.meeting.MeetingStore.formatDuration(duration), Modifier.weight(.8f))
                                }
                            }
                            MeetingListSummary(record)
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun MeetingTimeField(label: String, value: String, modifier: Modifier = Modifier) {
    Column(modifier, verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Text(label, color = Muted, fontSize = 10.sp)
        Text(value, color = White, fontSize = 11.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

@Composable
private fun MeetingListSummary(record: dev.remote.terminal.jarvis.meeting.MeetingRecord) {
    val summary = record.summary
    if (summary == null) {
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(
                if (record.status == "summarizing") "纪要整理中" else "暂未生成结构化要点",
                color = if (record.status == "summarizing") Blue else Muted,
                fontSize = 12.sp,
                fontWeight = FontWeight.Medium,
            )
            Text(
                record.transcript.take(360).ifBlank { "暂无转写内容。" },
                color = Muted,
                fontSize = 12.sp,
                lineHeight = 18.sp,
                maxLines = 5,
                overflow = TextOverflow.Ellipsis,
            )
        }
        return
    }

    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text("会议要点", color = Mint, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
        MeetingListSummaryItems("议题", summary.topics)
        MeetingListSummaryItems("结论", summary.conclusions)
        if (summary.todos.isNotEmpty()) {
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text("待办与责任人", color = White, fontSize = 11.sp, fontWeight = FontWeight.Medium)
                summary.todos.forEachIndexed { index, todo ->
                    Text(
                        "${index + 1}. ${todo.task}（负责人：${todo.owner.ifBlank { "待明确" }}）",
                        color = Muted,
                        fontSize = 12.sp,
                        lineHeight = 18.sp,
                    )
                }
            }
        }
        if (summary.topics.isEmpty() && summary.conclusions.isEmpty() && summary.todos.isEmpty()) {
            Text("暂未提取到结构化要点", color = Muted, fontSize = 12.sp)
        }
    }
}

@Composable
private fun MeetingListSummaryItems(label: String, items: List<String>) {
    if (items.isEmpty()) return
    Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
        Text(label, color = White, fontSize = 11.sp, fontWeight = FontWeight.Medium)
        items.forEachIndexed { index, item ->
            Text("${index + 1}. $item", color = Muted, fontSize = 12.sp, lineHeight = 18.sp)
        }
    }
}

@Composable
private fun MeetingRecordDetail(
    record: dev.remote.terminal.jarvis.meeting.MeetingRecord,
    store: dev.remote.terminal.jarvis.meeting.MeetingStore,
    onBack: () -> Unit,
    onExport: (dev.remote.terminal.jarvis.meeting.MeetingRecord) -> Unit,
) {
    val context = LocalContext.current
    var editingTitle by remember(record.id) { mutableStateOf(false) }
    var titleDraft by remember(record.id, record.title) { mutableStateOf(record.title) }
    var deleting by remember(record.id) { mutableStateOf(false) }
    val latest = remember(record.id, record.title, record.transcript, record.summary) { record }

    Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(
            Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically
        ) {
            SettingsSecondaryButton(
                text = "会议列表",
                icon = Icons.Default.ArrowBack,
                onClick = onBack
            )
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                SettingsSecondaryButton(
                    text = "重命名",
                    icon = Icons.Default.Edit,
                    onClick = { editingTitle = true }
                )
                IconButton(onClick = { deleting = true }, modifier = Modifier.size(38.dp)) {
                    Icon(Icons.Default.DeleteOutline, contentDescription = "删除会议", tint = Coral, modifier = Modifier.size(20.dp))
                }
            }
        }
        Column(
            Modifier.weight(1f).verticalScroll(rememberScrollState()),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Text(latest.title, color = White, fontSize = 18.sp, fontWeight = FontWeight.Bold)

            SettingsCard {
                SettingsCardHeader(title = "会议信息")
                Surface(
                    color = PanelRaised,
                    shape = RoundedCornerShape(8.dp),
                    border = BorderStroke(1.dp, Edge.copy(alpha = 0.5f))
                ) {
                    Column(
                        Modifier.fillMaxWidth().padding(12.dp),
                        verticalArrangement = Arrangement.spacedBy(6.dp)
                    ) {
                        Text("开始：${dev.remote.terminal.jarvis.meeting.MeetingStore.formatDateTime(latest.startedAt)}", color = Muted, fontSize = 12.sp)
                        Text("结束：${if (latest.endedAt > 0) dev.remote.terminal.jarvis.meeting.MeetingStore.formatDateTime(latest.endedAt) else "进行中"}", color = Muted, fontSize = 12.sp)
                        Text("时长：${dev.remote.terminal.jarvis.meeting.MeetingStore.formatDuration(latest.durationMillis)}", color = Muted, fontSize = 12.sp)
                    }
                }
            }

            latest.summary?.let { summary ->
                MeetingSummarySection("议题", summary.topics)
                MeetingSummarySection("结论", summary.conclusions)
                SettingsCard {
                    SettingsCardHeader(title = "待办事项与责任人", badge = "${summary.todos.size} 项")
                    if (summary.todos.isEmpty()) {
                        Text("没有明确的待办事项。", color = Muted, fontSize = 12.sp)
                    } else {
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            summary.todos.forEachIndexed { index, todo ->
                                Surface(
                                    color = PanelRaised,
                                    shape = RoundedCornerShape(8.dp),
                                    border = BorderStroke(1.dp, Edge.copy(alpha = 0.5f))
                                ) {
                                    Row(
                                        Modifier.fillMaxWidth().padding(10.dp),
                                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                                    ) {
                                        Text("${index + 1}.", color = Mint, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                                        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                            Text(todo.task, color = White, fontSize = 12.sp)
                                            Text("负责人：${todo.owner.ifBlank { "待明确" }}", color = Muted, fontSize = 11.sp)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            } ?: SettingsCard {
                Text(
                    if (latest.status == "summarizing") "会议要点正在生成…" else "会议结束后会自动生成要点纪要。",
                    color = Muted,
                    fontSize = 12.sp
                )
            }

            SettingsCard {
                SettingsCardHeader(title = "完整转写")
                Surface(
                    color = PanelRaised,
                    shape = RoundedCornerShape(8.dp),
                    border = BorderStroke(1.dp, Edge.copy(alpha = 0.5f))
                ) {
                    Text(
                        latest.transcript.ifBlank { "暂无转写内容。" },
                        Modifier.fillMaxWidth().padding(12.dp),
                        color = Muted,
                        fontSize = 12.sp,
                        lineHeight = 18.sp
                    )
                }
            }
        }

        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            SettingsSecondaryButton(
                text = "导出 .md",
                icon = Icons.Default.Download,
                onClick = { onExport(latest) },
                modifier = Modifier.weight(1f)
            )
            SettingsPrimaryButton(
                text = "转发好友",
                icon = Icons.Default.Share,
                onClick = {
                    runCatching {
                        val shareDirectory = java.io.File(context.cacheDir, "meeting-shares").apply { mkdirs() }
                        val safeTitle = latest.title.replace(Regex("[\\\\/:*?\"<>|]"), "_").take(48).ifBlank { "会议纪要" }
                        val markdownFile = java.io.File(shareDirectory, "$safeTitle-${latest.id.take(8)}.md")
                        markdownFile.writeText(store.exportMarkdown(latest), Charsets.UTF_8)
                        val uri = androidx.core.content.FileProvider.getUriForFile(
                            context,
                            "${context.packageName}.fileprovider",
                            markdownFile,
                        )
                        val send = android.content.Intent(android.content.Intent.ACTION_SEND).apply {
                            type = "text/markdown"
                            putExtra(android.content.Intent.EXTRA_SUBJECT, latest.title)
                            putExtra(android.content.Intent.EXTRA_STREAM, uri)
                            clipData = android.content.ClipData.newUri(context.contentResolver, latest.title, uri)
                            addFlags(android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        context.startActivity(android.content.Intent.createChooser(send, "选择微信等应用转发纪要文件"))
                    }.onFailure { Toast.makeText(context, "无法打开分享面板。", Toast.LENGTH_LONG).show() }
                },
                modifier = Modifier.weight(1f)
            )
        }
    }

    if (editingTitle) {
        AlertDialog(
            onDismissRequest = { editingTitle = false },
            containerColor = Panel,
            title = { Text("修改会议标题", color = White, fontSize = 16.sp, fontWeight = FontWeight.SemiBold) },
            text = {
                OutlinedTextField(
                    value = titleDraft,
                    onValueChange = { titleDraft = it.take(60) },
                    label = { Text("标题") },
                    singleLine = true,
                    colors = settingsTextFieldColors()
                )
            },
            confirmButton = {
                TextButton(onClick = {
                    runCatching { store.rename(latest.id, titleDraft) }
                        .onFailure { Toast.makeText(context, it.message ?: "修改失败。", Toast.LENGTH_SHORT).show() }
                    editingTitle = false
                    onBack()
                }) { Text("保存", color = Mint, fontWeight = FontWeight.SemiBold) }
            },
            dismissButton = { TextButton(onClick = { editingTitle = false }) { Text("取消", color = Muted) } },
        )
    }
    if (deleting) {
        ConfirmDeleteDialog(
            title = "删除会议记录",
            detail = "删除“${latest.title}”及其转写和要点纪要？此操作不可撤销。",
            onConfirm = { store.delete(latest.id); deleting = false; onBack() },
            onDismiss = { deleting = false },
        )
    }
}

@Composable
private fun MeetingSummarySection(title: String, lines: List<String>) {
    SettingsCard {
        SettingsCardHeader(title = title, badge = if (lines.isNotEmpty()) "${lines.size} 条" else null)
        if (lines.isEmpty()) {
            Text("暂无明确内容。", color = Muted, fontSize = 12.sp)
        } else {
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                lines.forEach { line ->
                    Surface(
                        color = PanelRaised,
                        shape = RoundedCornerShape(8.dp),
                        border = BorderStroke(1.dp, Edge.copy(alpha = 0.5f))
                    ) {
                        Text(line, Modifier.fillMaxWidth().padding(10.dp), color = White.copy(alpha = 0.9f), fontSize = 12.sp)
                    }
                }
            }
        }
    }
}

@Composable
private fun WechatFriendOpenIdSettings(store: LocalStore) {
    var mappings by remember(store) { mutableStateOf(store.loadWechatFriendOpenIdMappings()) }
    var editing by remember { mutableStateOf<WechatFriendOpenIdMapping?>(null) }
    var adding by remember { mutableStateOf(false) }
    var deleting by remember { mutableStateOf<WechatFriendOpenIdMapping?>(null) }
    var error by remember { mutableStateOf<String?>(null) }

    Column(
        Modifier.fillMaxSize(),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        SettingsCard {
            SettingsCardHeader(
                title = "微信好友 OpenID 映射",
                description = "维护好友昵称与微信 OpenID 的本机映射，供后续定向发送功能查询。数据加密保存在此设备；本页不发送微信消息或文件。",
                badge = "${mappings.size} 人"
            )
            SettingsPrimaryButton(
                text = "添加好友映射",
                icon = Icons.Default.Add,
                onClick = { adding = true; error = null }
            )
            error?.let { Text(it, color = Coral, fontSize = 12.sp) }
        }

        if (mappings.isEmpty()) {
            SettingsCard {
                Text("还没有保存好友映射。", Modifier.fillMaxWidth().padding(vertical = 8.dp), color = Muted, fontSize = 13.sp)
            }
        } else {
            LazyColumn(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                items(mappings, key = { it.id }) { mapping ->
                    Surface(color = Panel, shape = RoundedCornerShape(14.dp), border = BorderStroke(1.dp, Edge)) {
                        Row(
                            Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            Box(
                                Modifier
                                    .size(38.dp)
                                    .background(Mint.copy(alpha = 0.12f), RoundedCornerShape(10.dp)),
                                contentAlignment = Alignment.Center
                            ) {
                                Text(
                                    mapping.nickname.take(1).uppercase(),
                                    color = Mint,
                                    fontSize = 15.sp,
                                    fontWeight = FontWeight.Bold
                                )
                            }
                            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                Text(mapping.nickname, color = White, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                                Text(mapping.openId, color = Muted, fontSize = 11.sp, fontFamily = FontFamily.Monospace, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            }
                            IconButton(onClick = { editing = mapping; error = null }, modifier = Modifier.size(34.dp)) {
                                Icon(Icons.Default.Edit, contentDescription = "编辑 ${mapping.nickname}", tint = Mint, modifier = Modifier.size(18.dp))
                            }
                            IconButton(onClick = { deleting = mapping }, modifier = Modifier.size(34.dp)) {
                                Icon(Icons.Default.DeleteOutline, contentDescription = "删除 ${mapping.nickname}", tint = Coral, modifier = Modifier.size(18.dp))
                            }
                        }
                    }
                }
            }
        }
    }

    if (adding || editing != null) {
        val initial = editing
        WechatFriendOpenIdEditorDialog(
            initial = initial,
            onDismiss = { adding = false; editing = null },
            onSave = { nickname, openId ->
                val candidate = (initial ?: WechatFriendOpenIdMapping(UUID.randomUUID().toString(), nickname, openId))
                    .copy(nickname = nickname, openId = openId)
                val updated = if (initial == null) mappings + candidate else mappings.map { if (it.id == initial.id) candidate else it }
                runCatching { store.saveWechatFriendOpenIdMappings(updated) }
                    .fold(
                        onSuccess = {
                            mappings = updated
                            error = null
                            adding = false
                            editing = null
                            null
                        },
                        onFailure = { it.message ?: "保存失败，请重试。" },
                    )
            },
        )
    }

    deleting?.let { target ->
        ConfirmDeleteDialog(
            title = "删除好友映射",
            detail = "确定删除“${target.nickname}”对应的 OpenID 吗？",
            onConfirm = {
                val updated = mappings.filterNot { it.id == target.id }
                runCatching { store.saveWechatFriendOpenIdMappings(updated) }
                    .onSuccess { mappings = updated; error = null }
                    .onFailure { error = it.message ?: "删除失败，请重试。" }
                deleting = null
            },
            onDismiss = { deleting = null },
        )
    }
}

@Composable
private fun WechatFriendOpenIdEditorDialog(
    initial: WechatFriendOpenIdMapping?,
    onDismiss: () -> Unit,
    onSave: (nickname: String, openId: String) -> String?,
) {
    var nickname by remember(initial?.id) { mutableStateOf(initial?.nickname.orEmpty()) }
    var openId by remember(initial?.id) { mutableStateOf(initial?.openId.orEmpty()) }
    var error by remember(initial?.id) { mutableStateOf<String?>(null) }
    val cleanedNickname = nickname.trim()
    val cleanedOpenId = openId.trim()
    EditorDialogFrame(
        title = if (initial == null) "添加好友映射" else "编辑好友映射",
        onDismiss = onDismiss,
        canSave = cleanedNickname.isNotBlank() && cleanedOpenId.isNotBlank(),
        onConfirm = { error = onSave(cleanedNickname, cleanedOpenId) },
    ) {
        OutlinedTextField(
            value = nickname,
            onValueChange = { nickname = it.take(80) },
            label = { Text("好友昵称") },
            placeholder = { Text("用于本机查找的备注名") },
            singleLine = true,
            colors = settingsTextFieldColors(),
            modifier = Modifier.fillMaxWidth(),
        )
        OutlinedTextField(
            value = openId,
            onValueChange = { openId = it.take(256) },
            label = { Text("微信 OpenID") },
            placeholder = { Text("输入已获得的 OpenID") },
            singleLine = true,
            textStyle = TextStyle(fontFamily = FontFamily.Monospace),
            colors = settingsTextFieldColors(),
            modifier = Modifier.fillMaxWidth(),
        )
        error?.let { Text(it, color = Coral, fontSize = 12.sp) }
        Text("昵称和 OpenID 都必须唯一。OpenID 需由合法授权或联系人数据来源获得。", color = Muted, fontSize = 11.sp)
    }
}

@Composable
private fun SettingsGroup(title: String, content: @Composable ColumnScope.() -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(title, Modifier.padding(start = 4.dp), color = Muted, fontSize = 12.sp, fontWeight = FontWeight.Medium)
        Column(verticalArrangement = Arrangement.spacedBy(6.dp), content = content)
    }
}

@Composable
private fun SettingsLink(
    section: SettingsSection,
    summary: String,
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    onClick: () -> Unit
) {
    Surface(
        onClick = onClick,
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(14.dp),
        color = Panel,
        border = BorderStroke(1.dp, Edge)
    ) {
        Row(
            Modifier.padding(horizontal = 14.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Box(Modifier.size(36.dp).background(Mint.copy(alpha = .10f), RoundedCornerShape(10.dp)),
                contentAlignment = Alignment.Center) {
                Icon(icon, contentDescription = null, tint = Mint, modifier = Modifier.size(19.dp))
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(section.title, color = White, fontSize = 14.sp, fontWeight = FontWeight.Medium)
                Text(summary, color = Muted, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Icon(Icons.Default.ArrowForward, contentDescription = null, tint = Muted, modifier = Modifier.size(16.dp))
        }
    }
}

@Composable
private fun HostEditorDialog(initial: HostProfile?, onDismiss: () -> Unit, onSave: (HostProfile) -> Unit) {
    val initialLan = initial?.lanAddress.orEmpty()
    val initialExt = initial?.externalAddress.orEmpty()
    val initialAddr = initial?.address.orEmpty()
    val defaultLan = if (initialLan.isBlank() && initialExt.isBlank()) initialAddr else initialLan
    val defaultPort = initial?.port?.takeIf { it in 1..65535 }?.toString().orEmpty()
    var name by remember(initial) { mutableStateOf(initial?.name.orEmpty()) }
    var lanAddress by remember(initial) { mutableStateOf(defaultLan) }
    var lanPort by remember(initial) { mutableStateOf(if (initialLan.isBlank() && initialExt.isBlank()) defaultPort else initial?.lanPort?.takeIf { it in 1..65535 }?.toString().orEmpty().ifBlank { defaultPort }) }
    var externalAddress by remember(initial) { mutableStateOf(initialExt) }
    var externalPort by remember(initial) { mutableStateOf(initial?.externalPort?.takeIf { it in 1..65535 }?.toString().orEmpty().ifBlank { defaultPort }) }
    var username by remember(initial) { mutableStateOf(initial?.username.orEmpty()) }
    var password by remember(initial) { mutableStateOf(initial?.password.orEmpty()) }
    var icon by remember(initial) { mutableStateOf(initial?.icon ?: "⌘") }
    val primary = lanAddress.trim().ifBlank { externalAddress.trim() }
    val parsedLanPort = lanPort.toIntOrNull()?.takeIf { it in 1..65535 }
    val parsedExternalPort = externalPort.toIntOrNull()?.takeIf { it in 1..65535 }
    val portsValid = (lanAddress.isBlank() || parsedLanPort != null) && (externalAddress.isBlank() || parsedExternalPort != null)
    EditorDialogFrame(if (initial == null) "添加主机" else "编辑主机", onDismiss, canSave = name.isNotBlank() && primary.isNotBlank() && username.isNotBlank() && portsValid, onConfirm = {
        val lan = lanAddress.trim()
        val external = externalAddress.trim()
        val lPort = parsedLanPort ?: parsedExternalPort ?: 0
        val ePort = parsedExternalPort ?: parsedLanPort ?: 0
        val legacyPort = if (lan.isNotBlank()) lPort else ePort
        onSave(HostProfile(initial?.id ?: UUID.randomUUID().toString(), name.trim(), lan.ifBlank { external }, legacyPort, username.trim(), password, icon.ifBlank { "⌘" }, initial?.directories.orEmpty(), initial?.syncFingerprint.orEmpty(), initial?.syncId.orEmpty(), lan, external, initial?.legacyAddress ?: initial?.address.orEmpty(), lanPort = lPort, externalPort = ePort))
    }) {
        OutlinedTextField(name, { name = it }, label = { Text("主机名称") }, placeholder = { Text("例如：Mac Studio") }, singleLine = true, modifier = Modifier.fillMaxWidth())
        IconPicker(icon, { icon = it }, listOf("⌘", "🖥️", "☁️", "🐧", "⚡", "🧪", "🏠", "💻", "🔧", "🌐"))
        Row(horizontalArrangement = Arrangement.spacedBy(9.dp)) {
            OutlinedTextField(lanAddress, { lanAddress = it }, label = { Text("内网地址（优先）") }, placeholder = { Text("例如：192.168.1.20") }, singleLine = true, modifier = Modifier.weight(1f))
            OutlinedTextField(lanPort, { lanPort = it.filter(Char::isDigit).take(5) }, label = { Text("内网端口") }, placeholder = { Text("必填") }, singleLine = true, modifier = Modifier.width(96.dp))
        }
        Row(horizontalArrangement = Arrangement.spacedBy(9.dp)) {
            OutlinedTextField(externalAddress, { externalAddress = it }, label = { Text("外网地址（备用）") }, placeholder = { Text("域名或公网 IP") }, singleLine = true, modifier = Modifier.weight(1f))
            OutlinedTextField(externalPort, { externalPort = it.filter(Char::isDigit).take(5) }, label = { Text("外网端口") }, placeholder = { Text("必填") }, singleLine = true, modifier = Modifier.width(96.dp))
        }
        OutlinedTextField(username, { username = it }, label = { Text("用户名") }, singleLine = true, modifier = Modifier.fillMaxWidth())
        Text("优先连接内网地址；无法连接时自动切换外网地址。主机配置会按同步账号分发。", color = Muted, fontSize = 11.sp)
        OutlinedTextField(password, { password = it }, label = { Text("SSH 密码") }, placeholder = { Text("密码保存在本机加密区") }, singleLine = true,
            visualTransformation = PasswordVisualTransformation(), modifier = Modifier.fillMaxWidth())
    }
}

@Composable
private fun DirectoryEditorDialog(host: HostProfile, store: LocalStore, initial: ProjectDirectory?, onDismiss: () -> Unit, onSave: (ProjectDirectory) -> Unit) {
    var name by remember(host.id, initial?.id) { mutableStateOf(initial?.name.orEmpty()) }
    var path by remember(host.id, initial?.id) { mutableStateOf(initial?.path.orEmpty()) }
    var icon by remember(host.id, initial?.id) { mutableStateOf(initial?.icon ?: "📁") }
    var showDirectoryPicker by remember(host.id, initial?.id) { mutableStateOf(false) }
    EditorDialogFrame(if (initial == null) "添加开发目录" else "编辑开发目录", onDismiss, canSave = name.isNotBlank() && path.isNotBlank(), onConfirm = {
        onSave(ProjectDirectory(initial?.id ?: UUID.randomUUID().toString(), name.trim(), path.trim(), icon.ifBlank { "📁" }))
    }) {
        OutlinedTextField(name, { name = it }, label = { Text("目录名称") }, placeholder = { Text("例如：API 服务") }, singleLine = true, modifier = Modifier.fillMaxWidth())
        IconPicker(icon, { icon = it }, listOf("📁", "📂", "📦", "🧩", "🌿", "🛠️", "🚀", "🧪", "📱", "🖥️"))
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            OutlinedTextField(path, { path = it }, label = { Text("服务器目录路径") }, placeholder = { Text("选择远端目录") }, singleLine = true,
                textStyle = TextStyle(fontFamily = FontFamily.Monospace), modifier = Modifier.weight(1f))
            TextButton(onClick = { showDirectoryPicker = true }) {
                Icon(Icons.Default.FolderOpen, null, tint = Mint, modifier = Modifier.size(17.dp))
                Spacer(Modifier.width(3.dp))
                Text("浏览", color = Mint)
            }
        }
        Text("启动 Agent 时会先切换到这个目录。", color = Muted, fontSize = 11.sp)
    }
    if (showDirectoryPicker) RemoteDirectoryPickerDialog(
        host = host,
        store = store,
        initialPath = path,
        onDismiss = { showDirectoryPicker = false },
        onSelect = { selectedPath ->
            path = selectedPath
            if (name.isBlank()) name = selectedPath.trimEnd('/').substringAfterLast('/').ifBlank { "root" }
            showDirectoryPicker = false
        },
    )
}

@Composable
private fun RemoteDirectoryPickerDialog(
    host: HostProfile,
    store: LocalStore,
    initialPath: String,
    onDismiss: () -> Unit,
    onSelect: (String) -> Unit,
) {
    var currentPath by remember(host.id) { mutableStateOf(initialPath) }
    var directories by remember(host.id) { mutableStateOf<List<RemoteDirectoryEntry>>(emptyList()) }
    var loading by remember(host.id) { mutableStateOf(false) }
    var errorMessage by remember(host.id) { mutableStateOf<String?>(null) }
    var pendingApproval by remember(host.id) { mutableStateOf<HostKeyApprovalRequiredException?>(null) }
    var directoryQuery by remember(host.id) { mutableStateOf("") }
    val filteredDirectories = remember(directories, directoryQuery) {
        if (directoryQuery.isBlank()) directories
        else directories.filter { it.name.contains(directoryQuery.trim(), ignoreCase = true) }
    }
    val scope = rememberCoroutineScope()

    fun loadDirectory(path: String) {
        currentPath = path
        directories = emptyList()
        directoryQuery = ""
        scope.launch {
            loading = true
            errorMessage = null
            try {
                val listing = withContext(Dispatchers.IO) {
                    RemoteDirectoryBrowser.listDirectories(host, store, path)
                }
                currentPath = listing.path
                directories = listing.directories
            } catch (approval: HostKeyApprovalRequiredException) {
                pendingApproval = approval
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                errorMessage = error.message?.takeIf { it.isNotBlank() } ?: "读取目录失败"
            } finally {
                loading = false
            }
        }
    }

    LaunchedEffect(host.id) { loadDirectory(initialPath) }

    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = Panel,
        title = { Text("选择远端目录", color = White, fontWeight = FontWeight.SemiBold) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(currentPath.ifBlank { "正在读取路径…" }, color = Mint, fontFamily = FontFamily.Monospace, fontSize = 11.sp, maxLines = 2)
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    TextButton(onClick = { loadDirectory(remoteParentPath(currentPath)) }, enabled = !loading && currentPath != "/") {
                        Text("上一级", color = if (loading || currentPath == "/") Muted else Mint)
                    }
                    TextButton(onClick = { loadDirectory("/") }, enabled = !loading && currentPath != "/") {
                        Text("根目录", color = if (loading || currentPath == "/") Muted else Mint)
                    }
                    OutlinedTextField(
                        value = directoryQuery,
                        onValueChange = { directoryQuery = it },
                        modifier = Modifier.weight(1f),
                        placeholder = { Text("搜索文件夹", fontSize = 11.sp, maxLines = 1) },
                        leadingIcon = { Icon(Icons.Default.Search, contentDescription = null, modifier = Modifier.size(17.dp)) },
                        singleLine = true,
                        textStyle = TextStyle(fontSize = 12.sp),
                        shape = RoundedCornerShape(10.dp),
                    )
                }
                if (loading) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(9.dp)) {
                        CircularProgressIndicator(modifier = Modifier.size(18.dp), strokeWidth = 2.dp, color = Mint)
                        Text("正在读取远端目录…", color = Muted, fontSize = 12.sp)
                    }
                }
                errorMessage?.let { Text(it, color = Coral, fontSize = 11.sp) }
                if (!loading && errorMessage == null && directories.isEmpty()) {
                    Text("此目录下没有子目录。可以直接选择当前目录。", color = Muted, fontSize = 11.sp)
                }
                if (!loading && errorMessage == null && directories.isNotEmpty() && filteredDirectories.isEmpty()) {
                    Text("当前路径下没有匹配的文件夹。", color = Muted, fontSize = 11.sp)
                }
                LazyColumn(Modifier.heightIn(max = 310.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    items(filteredDirectories, key = { it.path }) { directory ->
                        Surface(
                            onClick = { loadDirectory(directory.path) },
                            enabled = !loading,
                            color = PanelRaised,
                            shape = RoundedCornerShape(8.dp),
                            border = androidx.compose.foundation.BorderStroke(1.dp, Edge),
                        ) {
                            Row(Modifier.fillMaxWidth().padding(horizontal = 10.dp, vertical = 9.dp), verticalAlignment = Alignment.CenterVertically) {
                                Icon(Icons.Default.FolderOpen, null, tint = Mint, modifier = Modifier.size(17.dp))
                                Spacer(Modifier.width(8.dp))
                                Text(directory.name, color = White, fontSize = 12.sp, maxLines = 1)
                            }
                        }
                    }
                }
            }
        },
        confirmButton = {
            TextButton(onClick = { onSelect(currentPath) }, enabled = !loading && currentPath.isNotBlank()) {
                Text("选择此目录", color = if (loading || currentPath.isBlank()) Muted else Mint)
            }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text("取消", color = Muted) } },
    )

    pendingApproval?.let { approval ->
        AlertDialog(
            onDismissRequest = {
                pendingApproval = null
                errorMessage = "未确认主机指纹，无法浏览目录。"
            },
            containerColor = Panel,
            title = { Text("首次连接这台主机？", color = White, fontWeight = FontWeight.SemiBold) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("请核对 SSH 主机指纹。接受后会保存在本机，后续连接会自动校验。", color = Muted)
                    Text("${approval.address}:${approval.port}", color = White, fontWeight = FontWeight.Medium)
                    Text(approval.fingerprint, color = Mint, fontFamily = FontFamily.Monospace, fontSize = 12.sp)
                }
            },
            confirmButton = {
                TextButton(onClick = {
                    store.trustHostKey(approval.address, approval.port, approval.fingerprint)
                    pendingApproval = null
                    loadDirectory(currentPath)
                }) { Text("信任并继续", color = Mint) }
            },
            dismissButton = {
                TextButton(onClick = {
                    pendingApproval = null
                    errorMessage = "未确认主机指纹，无法浏览目录。"
                }) { Text("取消", color = Muted) }
            },
        )
    }
}

@Composable
private fun DownloadActionPill(
    text: String,
    selected: Boolean,
    enabled: Boolean,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    Surface(
        onClick = onClick,
        enabled = enabled,
        modifier = modifier,
        color = when {
            !enabled -> PanelRaised.copy(alpha = .55f)
            selected -> Mint
            else -> PanelRaised
        },
        shape = CircleShape,
        border = BorderStroke(1.dp, if (selected && enabled) Mint else Edge),
    ) {
        Box(Modifier.fillMaxWidth().padding(horizontal = 6.dp, vertical = 11.dp), contentAlignment = Alignment.Center) {
            Text(
                text,
                color = if (selected && enabled) Color(0xFF071411) else if (enabled) White else Muted,
                fontSize = 11.sp,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
private fun RemoteFileDownloadDialog(
    host: HostProfile,
    store: LocalStore,
    onDismiss: () -> Unit,
    onPreview: (DownloadPreviewFile) -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var currentPath by remember(host.id) { mutableStateOf("") }
    var entries by remember(host.id) { mutableStateOf<List<RemoteFileEntry>>(emptyList()) }
    var loading by remember(host.id) { mutableStateOf(false) }
    var downloading by remember(host.id) { mutableStateOf(false) }
    var downloadedBytes by remember(host.id) { mutableStateOf(0L) }
    var selectedFile by remember(host.id) { mutableStateOf<RemoteFileEntry?>(null) }
    var query by remember(host.id) { mutableStateOf("") }
    var errorMessage by remember(host.id) { mutableStateOf<String?>(null) }
    var resultMessage by remember(host.id) { mutableStateOf<String?>(null) }
    var pendingApproval by remember(host.id) { mutableStateOf<HostKeyApprovalRequiredException?>(null) }
    var retryAfterTrust by remember(host.id) { mutableStateOf<(() -> Unit)?>(null) }
    var pendingSave by remember(host.id) { mutableStateOf<RemoteFileEntry?>(null) }
    var folderListExpanded by remember(host.id) { mutableStateOf(true) }
    val filteredEntries = remember(entries, query) {
        if (query.isBlank()) entries else entries.filter { it.name.contains(query.trim(), ignoreCase = true) }
    }
    val folderEntries = remember(filteredEntries) { filteredEntries.filter { it.isDirectory } }
    val fileEntries = remember(filteredEntries) { filteredEntries.filterNot { it.isDirectory } }

    fun downloadAndShare(file: RemoteFileEntry, recipient: String) {
        downloading = true
        selectedFile = file
        downloadedBytes = 0L
        errorMessage = null
        resultMessage = null
        scope.launch {
            try {
                val saved = withContext(Dispatchers.IO) {
                    downloadRemoteFileToPhone(context, host, store, file) { transferred, _ ->
                        scope.launch(Dispatchers.Main.immediate) { downloadedBytes = transferred }
                    }
                }
                openWechatShare(context, fileUri = saved.uri, mimeType = saved.mimeType, recipient = recipient)
                resultMessage = "已下载 ${saved.displayName} 并打开微信分享面板，请选择“$recipient”并确认发送。"
                onDismiss()
            } catch (approval: HostKeyApprovalRequiredException) {
                pendingApproval = approval
                retryAfterTrust = { downloadAndShare(file, recipient) }
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                errorMessage = "下载或分享失败：${error.message ?: "连接异常"}"
            } finally {
                downloading = false
            }
        }
    }

    fun loadDirectory(path: String) {
        if (downloading) return
        currentPath = path
        entries = emptyList()
        selectedFile = null
        query = ""
        scope.launch {
            loading = true
            errorMessage = null
            resultMessage = null
            try {
                val listing = withContext(Dispatchers.IO) {
                    RemoteDirectoryBrowser.listEntries(host, store, path)
                }
                currentPath = listing.path
                entries = listing.entries
            } catch (approval: HostKeyApprovalRequiredException) {
                pendingApproval = approval
                retryAfterTrust = { loadDirectory(path) }
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                errorMessage = error.message?.takeIf { it.isNotBlank() } ?: "读取目录失败"
            } finally {
                loading = false
            }
        }
    }

    fun beginTransfer(
        file: RemoteFileEntry,
        openDestination: () -> java.io.OutputStream,
        complete: (Long) -> Unit,
        failed: (Exception) -> Unit,
    ) {
        downloading = true
        downloadedBytes = 0L
        errorMessage = null
        resultMessage = null
        scope.launch {
            try {
                val count = withContext(Dispatchers.IO) {
                    openDestination().use { output ->
                        RemoteDirectoryBrowser.downloadFile(host, store, file.path, output) { transferred, _ ->
                            scope.launch(Dispatchers.Main.immediate) { downloadedBytes = transferred }
                        }
                    }
                }
                downloading = false
                complete(count)
            } catch (approval: HostKeyApprovalRequiredException) {
                downloading = false
                pendingApproval = approval
                retryAfterTrust = {
                    beginTransfer(file, openDestination, complete, failed)
                }
            } catch (cancelled: CancellationException) {
                downloading = false
                throw cancelled
            } catch (error: Exception) {
                downloading = false
                failed(error)
            }
        }
    }

    fun startPreview(file: RemoteFileEntry, mimeType: String) {
        downloading = true
        selectedFile = file
        downloadedBytes = 0L
        errorMessage = null
        resultMessage = null
        scope.launch {
            try {
                val saved = withContext(Dispatchers.IO) {
                    downloadRemoteFileToPhone(context, host, store, file) { transferred, _ ->
                        scope.launch(Dispatchers.Main.immediate) { downloadedBytes = transferred }
                    }
                }
                resultMessage = "下载完成，正在打开预览…（${formatFileSize(saved.sizeBytes)}）"
                val previewCopy = cacheDownloadedFileForPreview(context, saved)
                onPreview(DownloadPreviewFile(previewCopy, mimeType, saved.displayName, saved.uri, saved.absolutePath))
                onDismiss()
            } catch (approval: HostKeyApprovalRequiredException) {
                pendingApproval = approval
                retryAfterTrust = { startPreview(file, mimeType) }
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                errorMessage = "下载失败：${error.message ?: "连接异常"}"
            } finally {
                downloading = false
            }
        }
    }

    val createDocument = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("*/*")) { uri ->
        val file = pendingSave
        if (uri == null) {
            resultMessage = "已取消保存位置选择。"
        } else if (file != null) {
            beginTransfer(file, {
                context.contentResolver.openOutputStream(uri, "w") ?: error("无法写入所选位置。")
            }, { count ->
                    store.addDownloadedFileRecord(
                        DownloadedFileRecord(
                            id = java.util.UUID.randomUUID().toString(),
                            hostName = host.name,
                            remotePath = file.path,
                            localPath = uri.toString(),
                            uri = uri.toString(),
                            displayName = file.name,
                            mimeType = android.webkit.MimeTypeMap.getSingleton().getMimeTypeFromExtension(file.name.substringAfterLast('.', "").lowercase()) ?: "application/octet-stream",
                            sizeBytes = count,
                            downloadedAt = System.currentTimeMillis(),
                        ),
                    )
                    resultMessage = "已保存 ${file.name}（${formatFileSize(count)}）"
                }, { error ->
                    runCatching { android.provider.DocumentsContract.deleteDocument(context.contentResolver, uri) }
                    errorMessage = "下载失败：${error.message ?: "连接异常"}"
                })
        }
        pendingSave = null
    }

    LaunchedEffect(host.id) { loadDirectory("") }
    val chosen = selectedFile
    val previewMime = chosen?.let { previewMimeType(it.name, it.size) }

    AlertDialog(
        modifier = Modifier.fillMaxWidth(.96f).widthIn(max = 560.dp),
        properties = DialogProperties(usePlatformDefaultWidth = false),
        onDismissRequest = { if (!downloading) onDismiss() },
        containerColor = Panel,
        title = {
            Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text("下载文件", color = White, fontSize = 20.sp, fontWeight = FontWeight.SemiBold)
                Text("${host.name} · SSH 文件浏览", color = Muted, fontSize = 12.sp, fontWeight = FontWeight.Normal)
            }
        },
        text = {
            Column(
                Modifier.fillMaxWidth().heightIn(max = (LocalConfiguration.current.screenHeightDp.dp * .70f)),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Surface(color = PanelRaised, shape = RoundedCornerShape(10.dp), border = BorderStroke(1.dp, Edge)) {
                    Text(
                        currentPath.ifBlank { "正在读取主机目录…" },
                        Modifier.fillMaxWidth().padding(horizontal = 11.dp, vertical = 8.dp),
                        color = Mint,
                        fontFamily = FontFamily.Monospace,
                        fontSize = 11.sp,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    TextButton(onClick = { loadDirectory(remoteParentPath(currentPath)) }, enabled = !loading && !downloading && currentPath != "/") {
                        Text("上一级", color = if (loading || downloading || currentPath == "/") Muted else Mint)
                    }
                    TextButton(onClick = { loadDirectory("/") }, enabled = !loading && !downloading && currentPath != "/") {
                        Text("根目录", color = if (loading || downloading || currentPath == "/") Muted else Mint)
                    }
                }
                Surface(
                    color = PanelRaised,
                    shape = RoundedCornerShape(13.dp),
                    border = BorderStroke(1.dp, if (query.isNotBlank()) Mint.copy(alpha = .55f) else Edge),
                ) {
                    Row(Modifier.fillMaxWidth().padding(horizontal = 11.dp), verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Default.Search, contentDescription = null, tint = Mint, modifier = Modifier.size(19.dp))
                        OutlinedTextField(
                            value = query,
                            onValueChange = { query = it },
                            modifier = Modifier.weight(1f),
                            placeholder = { Text("搜索当前目录的文件或文件夹", fontSize = 12.sp, color = Muted) },
                            singleLine = true,
                            textStyle = TextStyle(fontSize = 13.sp, color = White),
                            shape = RoundedCornerShape(10.dp),
                            colors = androidx.compose.material3.OutlinedTextFieldDefaults.colors(
                                focusedBorderColor = Color.Transparent,
                                unfocusedBorderColor = Color.Transparent,
                                disabledBorderColor = Color.Transparent,
                                focusedContainerColor = Color.Transparent,
                                unfocusedContainerColor = Color.Transparent,
                                disabledContainerColor = Color.Transparent,
                                cursorColor = Mint,
                            ),
                            enabled = !downloading,
                        )
                        if (query.isNotBlank()) {
                            IconButton(onClick = { query = "" }, enabled = !downloading, modifier = Modifier.size(32.dp)) {
                                Icon(Icons.Default.Close, contentDescription = "清空搜索", tint = Muted, modifier = Modifier.size(16.dp))
                            }
                        }
                    }
                }
                if (loading || downloading) {
                    val currentFileSize = selectedFile?.size ?: 0L
                    val fraction = if (downloading && currentFileSize > 0) downloadedBytes.toFloat() / currentFileSize else 0f
                    if (downloading && currentFileSize > 0) {
                        androidx.compose.material3.LinearProgressIndicator(
                            progress = { fraction.coerceIn(0f, 1f) },
                            modifier = Modifier.fillMaxWidth(),
                            color = Mint,
                            trackColor = Edge,
                        )
                    } else {
                        androidx.compose.material3.LinearProgressIndicator(modifier = Modifier.fillMaxWidth(), color = Mint, trackColor = Edge)
                    }
                    Text(
                        if (downloading) "正在下载 ${selectedFile?.name.orEmpty()} · ${formatFileSize(downloadedBytes)}${if (currentFileSize > 0) " / ${formatFileSize(currentFileSize)}" else ""}"
                        else "正在读取远端目录…",
                        color = Muted,
                        fontSize = 11.sp,
                        maxLines = 2,
                    )
                }
                errorMessage?.let { Text(it, color = Coral, fontSize = 11.sp) }
                resultMessage?.let { Text(it, color = Mint, fontSize = 11.sp) }
                if (!loading && errorMessage == null && filteredEntries.isEmpty()) {
                    Surface(color = PanelRaised, shape = RoundedCornerShape(12.dp), border = BorderStroke(1.dp, Edge)) {
                        Column(
                            Modifier.fillMaxWidth().padding(vertical = 16.dp, horizontal = 12.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(5.dp),
                        ) {
                            Icon(Icons.Default.FolderOpen, contentDescription = null, tint = Mint, modifier = Modifier.size(24.dp))
                            Text(if (entries.isEmpty()) "这个目录暂时没有文件" else "没有匹配的文件", color = White, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                            Text("可以返回上一级，或搜索其他名称。", color = Muted, fontSize = 11.sp)
                        }
                    }
                }
                if (filteredEntries.isNotEmpty()) LazyColumn(Modifier.heightIn(max = 260.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    if (folderEntries.isNotEmpty()) item(key = "folders-header") {
                        Surface(
                            onClick = { folderListExpanded = !folderListExpanded },
                            color = Color.Transparent,
                            shape = RoundedCornerShape(8.dp),
                        ) {
                            Row(Modifier.fillMaxWidth().padding(horizontal = 6.dp, vertical = 5.dp), verticalAlignment = Alignment.CenterVertically) {
                                Icon(if (folderListExpanded) Icons.Default.KeyboardArrowDown else Icons.Default.ArrowForward,
                                    contentDescription = null, tint = Mint, modifier = Modifier.size(17.dp))
                                Text("文件夹", color = White, fontSize = 11.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
                                Text("${folderEntries.size}", color = Muted, fontSize = 10.sp)
                            }
                        }
                    }
                    if (folderListExpanded) items(folderEntries, key = { it.path }) { entry ->
                        val selected = selectedFile?.path == entry.path
                        Surface(
                            onClick = { loadDirectory(entry.path) },
                            enabled = !loading && !downloading,
                            color = if (selected) SelectedSurface else PanelRaised,
                            shape = RoundedCornerShape(8.dp),
                            border = BorderStroke(1.dp, if (selected) Mint.copy(alpha = .7f) else Edge),
                        ) {
                            Row(Modifier.fillMaxWidth().padding(horizontal = 10.dp, vertical = 9.dp), verticalAlignment = Alignment.CenterVertically) {
                                Icon(Icons.Default.FolderOpen, contentDescription = null, tint = Mint, modifier = Modifier.size(17.dp))
                                Spacer(Modifier.width(8.dp))
                                Text(entry.name, color = White, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                                Icon(Icons.Default.ArrowForward, contentDescription = "打开目录", tint = Muted, modifier = Modifier.size(15.dp))
                            }
                        }
                    }
                    if (fileEntries.isNotEmpty()) item(key = "files-header") {
                        Text("文件", Modifier.padding(start = 6.dp, top = 6.dp, bottom = 3.dp), color = Muted, fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
                    }
                    items(fileEntries, key = { it.path }) { entry ->
                        val selected = selectedFile?.path == entry.path
                        Surface(
                            onClick = { selectedFile = entry },
                            enabled = !loading && !downloading,
                            color = if (selected) SelectedSurface else PanelRaised,
                            shape = RoundedCornerShape(8.dp),
                            border = BorderStroke(1.dp, if (selected) Mint.copy(alpha = .7f) else Edge),
                        ) {
                            Row(Modifier.fillMaxWidth().padding(horizontal = 10.dp, vertical = 9.dp), verticalAlignment = Alignment.CenterVertically) {
                                Icon(
                                    Icons.Default.Description,
                                    contentDescription = null,
                                    tint = if (selected) Mint else Blue,
                                    modifier = Modifier.size(17.dp),
                                )
                                Spacer(Modifier.width(8.dp))
                                Text(entry.name, color = White, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                                if (!entry.isDirectory) Text(formatFileSize(entry.size), color = Muted, fontSize = 10.sp)
                            }
                        }
                    }
                }
            }
        },
        confirmButton = {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                DownloadActionPill(
                    text = if (previewMime != null) "下载并预览" else "保存到手机",
                    selected = true,
                    enabled = !loading && !downloading && chosen != null,
                    modifier = Modifier.weight(1f),
                    onClick = {
                        if (chosen != null && previewMime != null) startPreview(chosen, previewMime)
                        else if (chosen != null) {
                            pendingSave = chosen
                            createDocument.launch(chosen.name)
                        }
                    },
                )
                DownloadActionPill(
                    text = "下载并发送",
                    selected = false,
                    enabled = !loading && !downloading && chosen != null,
                    modifier = Modifier.weight(1f),
                    onClick = { chosen?.let { downloadAndShare(it, "选择好友") } },
                )
                DownloadActionPill(
                    text = "关闭",
                    selected = false,
                    enabled = !downloading,
                    modifier = Modifier.weight(.72f),
                    onClick = onDismiss,
                )
            }
        },
    )

    pendingApproval?.let { approval ->
        AlertDialog(
            onDismissRequest = {
                pendingApproval = null
                retryAfterTrust = null
                errorMessage = "未确认主机指纹，无法浏览或下载文件。"
            },
            containerColor = Panel,
            title = { Text("首次连接这台主机？", color = White, fontWeight = FontWeight.SemiBold) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("请核对 SSH 主机指纹。接受后会保存在本机，后续连接会自动校验。", color = Muted)
                    Text("${approval.address}:${approval.port}", color = White, fontWeight = FontWeight.Medium)
                    Text(approval.fingerprint, color = Mint, fontFamily = FontFamily.Monospace, fontSize = 12.sp)
                }
            },
            confirmButton = {
                TextButton(onClick = {
                    store.trustHostKey(approval.address, approval.port, approval.fingerprint)
                    pendingApproval = null
                    retryAfterTrust?.invoke()
                    retryAfterTrust = null
                }) { Text("信任并继续", color = Mint) }
            },
            dismissButton = {
                TextButton(onClick = {
                    pendingApproval = null
                    retryAfterTrust = null
                    errorMessage = "未确认主机指纹，无法浏览或下载文件。"
                }) { Text("取消", color = Muted) }
            },
        )
    }
}

private fun previewMimeType(name: String, size: Long): String? {
    val extension = name.substringAfterLast('.', "").lowercase()
    return when (extension) {
        "html", "htm", "svg" -> "text/html".takeIf { size <= 5L * 1024 * 1024 }
        "pdf" -> "application/pdf"
        "png" -> "image/png"
        "jpg", "jpeg" -> "image/jpeg"
        "gif" -> "image/gif"
        "webp" -> "image/webp"
        "bmp" -> "image/bmp"
        "txt", "log", "md", "markdown", "json", "xml", "csv", "tsv", "yaml", "yml", "ini", "conf", "properties", "kt", "java", "py", "js", "ts", "css", "sh", "toml", "sql", "gradle", "kts", "c", "h", "cpp", "hpp", "rs", "go", "swift" ->
            "text/plain".takeIf { size <= 5L * 1024 * 1024 }
        else -> null
    }
}

private fun formatFileSize(bytes: Long): String {
    if (bytes < 1024) return "$bytes B"
    val units = listOf("KB", "MB", "GB", "TB")
    var value = bytes.toDouble()
    var unit = -1
    while (value >= 1024 && unit < units.lastIndex) {
        value /= 1024
        unit++
    }
    return "%.1f %s".format(java.util.Locale.ROOT, value, units[unit])
}

@Composable
private fun RemoteFilePreviewDialog(file: DownloadPreviewFile, onDismiss: () -> Unit) {
    val context = LocalContext.current
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(
            modifier = Modifier.fillMaxSize(),
            color = Panel,
            shape = RoundedCornerShape(0.dp),
        ) {
            Column(Modifier.fillMaxSize()) {
                Row(
                    Modifier.fillMaxWidth().padding(start = 16.dp, end = 10.dp, top = 8.dp, bottom = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(Modifier.weight(1f)) {
                        Text(file.displayName, color = White, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text("${file.mimeType} · 已下载到手机", color = Muted, fontSize = 10.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    IconButton(onClick = onDismiss, modifier = Modifier.size(36.dp)) {
                        Icon(Icons.Default.Close, contentDescription = "关闭预览", tint = Muted)
                    }
                }
                Box(Modifier.weight(1f).fillMaxWidth()) {
                    when {
                        file.mimeType == "application/pdf" -> PdfFilePreview(file.file, Modifier.fillMaxSize())
                        file.mimeType.startsWith("image/") -> ImageFilePreview(file.file, Modifier.fillMaxSize())
                        file.mimeType == "text/html" -> HtmlFilePreview(file.file, Modifier.fillMaxSize())
                        else -> TextFilePreview(file.file, Modifier.fillMaxSize())
                    }
                }
                Button(
                    onClick = {
                        runCatching {
                            val uri = file.shareUri ?: androidx.core.content.FileProvider.getUriForFile(
                                context,
                                "${context.packageName}.fileprovider",
                                file.file,
                            )
                            openWechatShare(context, fileUri = uri, mimeType = file.mimeType, recipient = "选择好友")
                        }.onFailure { Toast.makeText(context, "无法打开微信分享：${it.message ?: "请重试"}", Toast.LENGTH_LONG).show() }
                    },
                    modifier = Modifier.fillMaxWidth().navigationBarsPadding().padding(horizontal = 16.dp, vertical = 10.dp).height(52.dp),
                    shape = RoundedCornerShape(18.dp),
                    colors = ButtonDefaults.buttonColors(containerColor = Mint, contentColor = Color(0xFF071411)),
                ) {
                    Icon(Icons.Default.Share, contentDescription = null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(8.dp))
                    Text("发送给好友", fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                }
            }
        }
    }
}

@Composable
private fun ImageFilePreview(file: java.io.File, modifier: Modifier) {
    var bitmap by remember(file.path) { mutableStateOf<androidx.compose.ui.graphics.ImageBitmap?>(null) }
    var error by remember(file.path) { mutableStateOf<String?>(null) }
    LaunchedEffect(file.path) {
        val result = withContext(Dispatchers.IO) {
            runCatching {
                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeFile(file.absolutePath, bounds)
                var sample = 1
                while (bounds.outWidth / sample > 1800 || (bounds.outWidth / sample).toLong() * (bounds.outHeight / sample) > 6_000_000L) sample *= 2
                BitmapFactory.decodeFile(file.absolutePath, BitmapFactory.Options().apply { inSampleSize = sample })?.asImageBitmap()
                    ?: error("无法解码图片")
            }
        }
        result.onSuccess { bitmap = it }.onFailure { error = it.message ?: "无法显示图片" }
    }
    Box(modifier.fillMaxWidth().background(Ink, RoundedCornerShape(10.dp)), contentAlignment = Alignment.Center) {
        when {
            error != null -> Text(error.orEmpty(), color = Coral, modifier = Modifier.padding(16.dp))
            bitmap == null -> CircularProgressIndicator(color = Mint)
            else -> Image(bitmap = bitmap!!, contentDescription = file.name, contentScale = ContentScale.Fit, modifier = Modifier.fillMaxSize().padding(8.dp))
        }
    }
}

@Composable
private fun TextFilePreview(file: java.io.File, modifier: Modifier) {
    var content by remember(file.path) { mutableStateOf<String?>(null) }
    var error by remember(file.path) { mutableStateOf<String?>(null) }
    LaunchedEffect(file.path) {
        runCatching { withContext(Dispatchers.IO) { file.readText(Charsets.UTF_8) } }
            .onSuccess { content = it }
            .onFailure { error = it.message ?: "无法读取文本" }
    }
    Box(modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).background(Ink).padding(12.dp)) {
        when {
            error != null -> Text(error.orEmpty(), color = Coral)
            content == null -> CircularProgressIndicator(color = Mint)
            else -> Text(content.orEmpty(), color = White, fontFamily = FontFamily.Monospace, fontSize = 12.sp, lineHeight = 17.sp, modifier = Modifier.fillMaxSize().verticalScroll(rememberScrollState()))
        }
    }
}

@Composable
private fun HtmlFilePreview(file: java.io.File, modifier: Modifier) {
    var html by remember(file.path) { mutableStateOf<String?>(null) }
    var error by remember(file.path) { mutableStateOf<String?>(null) }
    LaunchedEffect(file.path) {
        runCatching { withContext(Dispatchers.IO) { file.readText(Charsets.UTF_8) } }
            .onSuccess { html = it }
            .onFailure { error = it.message ?: "无法读取 HTML" }
    }
    when {
        error != null -> Text(error.orEmpty(), color = Coral, modifier = modifier)
        html == null -> Box(modifier.fillMaxWidth(), contentAlignment = Alignment.Center) { CircularProgressIndicator(color = Mint) }
        else -> {
            val source = html.orEmpty()
            val context = LocalContext.current
            val webView = remember(file.path, source) {
                android.webkit.WebView(context).apply {
                    settings.javaScriptEnabled = false
                    settings.domStorageEnabled = false
                    settings.allowFileAccess = false
                    settings.blockNetworkLoads = true
                    webViewClient = android.webkit.WebViewClient()
                    loadDataWithBaseURL("https://remote-file-preview.invalid/", source, "text/html", "UTF-8", null)
                }
            }
            androidx.compose.runtime.DisposableEffect(webView) { onDispose { webView.destroy() } }
            AndroidView(factory = { webView }, modifier = modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)))
        }
    }
}

@Composable
private fun PdfFilePreview(file: java.io.File, modifier: Modifier) {
    var pageIndex by remember(file.path) { mutableIntStateOf(0) }
    var pageCount by remember(file.path) { mutableIntStateOf(0) }
    var bitmap by remember(file.path, pageIndex) { mutableStateOf<androidx.compose.ui.graphics.ImageBitmap?>(null) }
    var error by remember(file.path) { mutableStateOf<String?>(null) }
    LaunchedEffect(file.path, pageIndex) {
        val rendered = withContext(Dispatchers.IO) {
            runCatching {
                val descriptor = android.os.ParcelFileDescriptor.open(file, android.os.ParcelFileDescriptor.MODE_READ_ONLY)
                android.graphics.pdf.PdfRenderer(descriptor).use { renderer ->
                    val count = renderer.pageCount
                    require(count > 0) { "PDF 没有可预览页面" }
                    val index = pageIndex.coerceIn(0, count - 1)
                    renderer.openPage(index).use { page ->
                        val width = minOf(1400, maxOf(1, (5000L * page.width / page.height).toInt()))
                        val height = maxOf(1, (width.toLong() * page.height / page.width).toInt())
                        val image = android.graphics.Bitmap.createBitmap(width, height, android.graphics.Bitmap.Config.ARGB_8888)
                        page.render(image, null, null, android.graphics.pdf.PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                        count to image.asImageBitmap()
                    }
                }
            }
        }
        rendered.onSuccess { (count, pageImage) ->
            pageCount = count
            bitmap = pageImage
            error = null
        }.onFailure { error = it.message ?: "无法打开 PDF" }
    }
    Column(modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.Center) {
            TextButton(onClick = { pageIndex = (pageIndex - 1).coerceAtLeast(0) }, enabled = pageIndex > 0) { Text("上一页", color = if (pageIndex > 0) Mint else Muted) }
            Text("${if (pageCount == 0) "--" else pageIndex + 1} / ${if (pageCount == 0) "--" else pageCount}", color = White, fontFamily = FontFamily.Monospace, fontSize = 12.sp)
            TextButton(onClick = { pageIndex = (pageIndex + 1).coerceAtMost(pageCount - 1) }, enabled = pageCount > 0 && pageIndex < pageCount - 1) { Text("下一页", color = if (pageIndex < pageCount - 1) Mint else Muted) }
        }
        Box(Modifier.fillMaxWidth().weight(1f).background(Ink, RoundedCornerShape(10.dp)), contentAlignment = Alignment.Center) {
            when {
                error != null -> Text(error.orEmpty(), color = Coral, modifier = Modifier.padding(16.dp))
                bitmap == null -> CircularProgressIndicator(color = Mint)
                else -> Image(bitmap = bitmap!!, contentDescription = "PDF 第 ${pageIndex + 1} 页", contentScale = ContentScale.Fit, modifier = Modifier.fillMaxSize().padding(8.dp))
            }
        }
    }
}

private fun remoteParentPath(path: String): String {
    val normalized = path.trimEnd('/').ifEmpty { "/" }
    if (normalized == "/") return "/"
    val parent = normalized.substringBeforeLast('/', "")
    return parent.ifEmpty { "/" }
}

@Composable
private fun AgentEditorDialog(initial: AgentPreset?, onDismiss: () -> Unit, onSave: (AgentPreset) -> Unit) {
    var name by remember(initial?.id) { mutableStateOf(initial?.name.orEmpty()) }
    var command by remember(initial?.id) { mutableStateOf(initial?.command.orEmpty()) }
    var icon by remember(initial?.id) { mutableStateOf(initial?.icon ?: "✳") }
    EditorDialogFrame(if (initial == null) "添加开发者" else "编辑开发者", onDismiss, canSave = name.isNotBlank() && command.isNotBlank(), onConfirm = {
        onSave(AgentPreset(initial?.id ?: UUID.randomUUID().toString(), name.trim(), command.trim(), icon.ifBlank { "✳" }))
    }) {
        OutlinedTextField(name, { name = it }, label = { Text("显示名称") }, placeholder = { Text("例如：Codex") }, singleLine = true, modifier = Modifier.fillMaxWidth())
        OutlinedTextField(command, { command = it }, label = { Text("启动命令") }, placeholder = { Text("codex --full-auto") }, singleLine = true,
            textStyle = TextStyle(fontFamily = FontFamily.Monospace), modifier = Modifier.fillMaxWidth())
        Text("支持带参数的命令（codex resume）和登录 Shell 别名（auto codex）；别名需在 SSH 用户的 Shell 配置中定义。", color = Muted, fontSize = 11.sp)
        AgentIconPicker(icon) { icon = it }
    }
}

private val agentBrandKey = Regex("[a-z0-9-]+")

@Composable
private fun AgentMark(value: String, size: Dp) {
    val assets = LocalContext.current.assets
    val bitmap = remember(assets, value) {
        val key = value.removePrefix("brand:")
        if (key != value && agentBrandKey.matches(key)) {
            runCatching {
                assets.open("agent-icons/$key.png").use { BitmapFactory.decodeStream(it)?.asImageBitmap() }
            }.getOrNull()
        } else null
    }
    if (bitmap != null) {
        Image(bitmap, contentDescription = null, modifier = Modifier.size(size))
    } else {
        val symbol = if (value.isBlank() || value.startsWith("brand:")) "✳" else value
        Text(symbol, fontSize = (size.value * 0.85f).sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

@Composable
private fun AgentIconPicker(value: String, onChange: (String) -> Unit) {
    val assets = LocalContext.current.assets
    val options = remember(assets) {
        runCatching {
            val catalog = assets.open("agent-icons/catalog.json").bufferedReader().use { JSONObject(it.readText()) }
            catalog.keys().asSequence().map { "brand:$it" to catalog.getString(it) }.toList()
        }.getOrDefault(emptyList())
    }
    Text("图标", color = Muted, fontSize = 12.sp)
    for (row in options.chunked(2)) {
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            for ((key, label) in row) {
                val selected = value == key
                Surface(
                    color = if (selected) SelectedSurface else PanelRaised,
                    shape = RoundedCornerShape(10.dp),
                    border = BorderStroke(1.dp, if (selected) Mint else Edge),
                    modifier = Modifier.weight(1f).clip(RoundedCornerShape(10.dp))
                        .selectable(selected = selected, role = Role.RadioButton, onClick = { onChange(key) }),
                ) {
                    Row(
                        modifier = Modifier.padding(horizontal = 8.dp, vertical = 7.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        AgentMark(key, 21.dp)
                        Text(label, color = White, fontSize = 12.sp)
                    }
                }
            }
            if (row.size == 1) Spacer(Modifier.weight(1f))
        }
    }
    val customIcon = value.takeUnless { it.startsWith("brand:") }.orEmpty()
    IconPicker(customIcon, onChange, listOf("✳", "◈", "⌘", "\$_", "⚙️", "🧠", "🤖", "✨", "🛠️"))
}

@Composable
private fun EditorDialogFrame(title: String, onDismiss: () -> Unit, canSave: Boolean, onConfirm: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss, containerColor = Panel,
        properties = DialogProperties(usePlatformDefaultWidth = false),
        title = { Text(title, color = White, fontWeight = FontWeight.SemiBold) },
        text = {
            Column(Modifier.fillMaxWidth().heightIn(max = 510.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(11.dp), content = content)
        },
        confirmButton = { TextButton(onClick = onConfirm, enabled = canSave) { Text("保存", color = if (canSave) Mint else Muted) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text("取消", color = Muted) } },
    )
}

@Composable
private fun IconPicker(value: String, onChange: (String) -> Unit, options: List<String>) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        OutlinedTextField(value, onChange, label = { Text("自定义图标 / Emoji") }, singleLine = true, modifier = Modifier.fillMaxWidth())
        LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            items(options) { option ->
                Surface(onClick = { onChange(option) }, color = if (value == option) SelectedSurface else PanelRaised, shape = RoundedCornerShape(10.dp),
                    border = androidx.compose.foundation.BorderStroke(1.dp, if (value == option) Mint.copy(alpha = .6f) else Edge)) {
                    Box(Modifier.size(36.dp), contentAlignment = Alignment.Center) { Text(option, fontSize = 17.sp) }
                }
            }
        }
    }
}

@Composable
private fun ConfirmDeleteDialog(title: String, detail: String, onConfirm: () -> Unit, onDismiss: () -> Unit, confirmLabel: String = "删除") {
    AlertDialog(
        onDismissRequest = onDismiss, containerColor = Panel,
        title = { Text(title, color = White, fontWeight = FontWeight.SemiBold) },
        text = { Text(detail, color = Muted) },
        confirmButton = { TextButton(onClick = onConfirm) { Text(confirmLabel, color = Coral) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text("取消", color = Muted) } },
    )
}

private fun normalizeWorkspacePath(path: String): String {
    val trimmed = path.trim()
    if (trimmed == "/") return "/"
    return trimmed.trimEnd('/')
}

private fun isSameAgent(a: AgentPreset, b: AgentPreset): Boolean {
    if (a.id.isNotBlank() && a.id == b.id) return true
    val cmdA = a.command.trim()
    val cmdB = b.command.trim()
    if (cmdA.isNotBlank() && cmdB.isNotBlank() && cmdA == cmdB) return true
    return a.id.isBlank() && b.id.isBlank() && a.name.trim() == b.name.trim()
}

private fun findOpenWorkspaceSessionIndex(
    sessions: List<TerminalSessionState>,
    hostId: String,
    directory: ProjectDirectory,
    agent: AgentPreset? = null,
): Int {
    if (hostId.isBlank()) return -1
    val normalizedPath = normalizeWorkspacePath(directory.path)
    return sessions.indexOfFirst { session ->
        session.task.host.id == hostId && (
            session.task.directory.id == directory.id ||
                (normalizedPath.isNotBlank() && normalizeWorkspacePath(session.task.directory.path) == normalizedPath)
            ) && (agent == null || isSameAgent(session.task.agent, agent))
    }
}
