package dev.remote.terminal.jarvis.meeting

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import dev.remote.terminal.MainActivity
import dev.remote.terminal.R
import dev.remote.terminal.jarvis.coordinator.JarvisCoordinator
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import org.json.JSONObject
import java.util.Locale

data class MeetingRecordingUiState(
    val record: MeetingRecord? = null,
    val isRecording: Boolean = false,
    val isSummarizing: Boolean = false,
    val message: String = "",
)

object MeetingRecordingRuntime {
    private val mutableState = MutableStateFlow(MeetingRecordingUiState())
    val state: StateFlow<MeetingRecordingUiState> = mutableState.asStateFlow()
    internal fun update(value: MeetingRecordingUiState) { mutableState.value = value }
}

class MeetingRecordingService : Service() {
    private val logTag = "MeetingRecorder"
    private val mainHandler by lazy { Handler(Looper.getMainLooper()) }
    private val mainScope by lazy { CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate) }
    private val ioScope by lazy { CoroutineScope(SupervisorJob() + Dispatchers.IO) }
    private val writeMutex = Mutex()
    private lateinit var store: MeetingStore
    private var recognizer: SpeechRecognizer? = null
    private var activeId: String? = null
    private var partialText = ""
    private var lastFinalText = ""
    private var listening = false
    private var stopping = false
    private var finalizing = false
    private var jarvisMicPaused = false
    private var meetingWakeDetectedAt = 0L
    private var wakeLock: PowerManager.WakeLock? = null
    private var partialSave: Runnable? = null
    private var restartTask: Runnable? = null
    private var maxDurationTask: Runnable? = null

    override fun onCreate() {
        super.onCreate()
        store = MeetingStore(applicationContext)
        createNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                finishRecording()
                return START_NOT_STICKY
            }
            ACTION_SUMMARIZE -> {
                val id = intent.getStringExtra(EXTRA_MEETING_ID)
                if (!id.isNullOrBlank()) resumeSummarization(id) else stopSelf()
                return START_NOT_STICKY
            }
            ACTION_START, null -> {
                val id = intent?.getStringExtra(EXTRA_MEETING_ID)
                val existing = id?.let(store::loadRecord) ?: store.loadActiveMeeting()
                if (existing?.status == "summarizing") {
                    resumeSummarization(existing.id)
                    return START_NOT_STICKY
                }
                if (!startForegroundCompat()) return START_NOT_STICKY
                beginRecording(id)
                return START_STICKY
            }
            else -> return START_NOT_STICKY
        }
    }

    private fun beginRecording(meetingId: String?) {
        if (activeId != null && listening) return
        if (androidx.core.content.ContextCompat.checkSelfPermission(this, android.Manifest.permission.RECORD_AUDIO) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
            MeetingRecordingRuntime.update(MeetingRecordingUiState(message = "请先允许麦克风权限，再开始会议记录。"))
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return
        }
        if (!SpeechRecognizer.isRecognitionAvailable(this)) {
            MeetingRecordingRuntime.update(MeetingRecordingUiState(message = "这台设备暂时没有可用的语音识别服务。"))
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return
        }
        val record = meetingId?.let(store::loadRecord)
            ?.takeIf { it.status == "recording" }
            ?: store.loadActiveMeeting()?.takeIf { it.status == "recording" }
            ?: store.createMeeting()
        activeId = record.id
        partialText = ""
        lastFinalText = record.transcript.lineSequence().lastOrNull().orEmpty()
        stopping = false
        finalizing = false
        jarvisMicPaused = JarvisCoordinator.pauseMicrophoneForMeeting()
        scheduleMaximumDuration(record.startedAt)
        acquireWakeLock()
        MeetingRecordingRuntime.update(MeetingRecordingUiState(record, isRecording = true, message = "实时转写已开启；Jarvis 已退出唤醒态，最长记录 2 小时。"))
        startRecognition()
    }

    private fun scheduleMaximumDuration(startedAt: Long) {
        maxDurationTask?.let(mainHandler::removeCallbacks)
        val remainingMs = (startedAt + MAX_MEETING_DURATION_MS - System.currentTimeMillis()).coerceAtLeast(0L)
        val task = Runnable {
            Log.i(logTag, "Maximum meeting recording duration reached; finalizing meeting")
            finishRecording()
        }
        maxDurationTask = task
        mainHandler.postDelayed(task, remainingMs)
    }

    private fun startRecognition() {
        if (stopping || activeId == null) return
        runCatching { recognizer?.destroy() }
        val speechRecognizer = runCatching { SpeechRecognizer.createSpeechRecognizer(this) }.getOrElse {
            MeetingRecordingRuntime.update(MeetingRecordingUiState(store.loadRecord(activeId.orEmpty()), isRecording = true, message = "语音识别暂时中断，正在重试。"))
            scheduleRestart(1800L)
            return
        }
        recognizer = speechRecognizer
        speechRecognizer.setRecognitionListener(object : RecognitionListener {
            override fun onReadyForSpeech(params: android.os.Bundle?) {
                listening = true
                publishCurrent("正在记录会议内容。")
            }
            override fun onBeginningOfSpeech() = Unit
            override fun onRmsChanged(rmsdB: Float) = Unit
            override fun onBufferReceived(buffer: ByteArray?) = Unit
            override fun onEndOfSpeech() { listening = false }
            override fun onError(error: Int) {
                listening = false
                if (stopping) return
                if (error == SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS) {
                    MeetingRecordingRuntime.update(MeetingRecordingUiState(store.loadRecord(activeId.orEmpty()), isRecording = true, message = "麦克风权限已关闭，会议记录暂停。"))
                } else {
                    scheduleRestart(if (error == SpeechRecognizer.ERROR_RECOGNIZER_BUSY) 1300L else 550L)
                }
            }
            override fun onResults(results: android.os.Bundle?) {
                listening = false
                val text = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull().orEmpty().trim()
                acceptFinal(text.ifBlank { partialText })
            }
            override fun onPartialResults(partialResults: android.os.Bundle?) {
                val text = partialResults?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull().orEmpty().trim()
                if (text.isBlank()) return
                if (isStopMeetingCommand(text)) {
                    partialText = ""
                    finishRecording()
                    return
                }
                partialText = text
                publishCurrent("正在听写：$text")
                schedulePartialSave(text)
            }
            override fun onEvent(eventType: Int, params: android.os.Bundle?) = Unit
        })
        val request = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, "zh-CN")
            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
        }
        runCatching { speechRecognizer.startListening(request) }
            .onFailure { scheduleRestart(1000L) }
    }

    private fun acceptFinal(value: String) {
        val clean = value.replace(Regex("\\s+"), " ").trim()
        val id = activeId ?: return
        if (isStopMeetingCommand(clean)) {
            partialText = ""
            finishRecording()
            return
        }
        if (isWakeOnlyCommand(clean)) {
            partialText = ""
            ioScope.launch { writeMutex.withLock { store.savePartialSegment(id, "") } }
            scheduleRestart(280L)
            return
        }
        mainHandler.removeCallbacks(partialSave ?: Runnable {})
        partialSave = null
        if (clean.isNotBlank() && clean != lastFinalText) {
            lastFinalText = clean
            partialText = ""
            ioScope.launch {
                writeMutex.withLock { store.appendFinalSegment(id, clean) }
                withContext(Dispatchers.Main) { publishCurrent("已保存一段转写，继续记录中。") }
            }
        } else {
            partialText = ""
            ioScope.launch { writeMutex.withLock { store.savePartialSegment(id, "") } }
        }
        scheduleRestart(280L)
    }

    private fun schedulePartialSave(text: String) {
        partialSave?.let(mainHandler::removeCallbacks)
        val job = Runnable {
            val id = activeId ?: return@Runnable
            ioScope.launch {
                writeMutex.withLock { store.savePartialSegment(id, text) }
                withContext(Dispatchers.Main) { publishCurrent("正在实时转写。") }
            }
        }
        partialSave = job
        mainHandler.postDelayed(job, PARTIAL_SAVE_INTERVAL_MS)
    }

    private fun scheduleRestart(delayMs: Long) {
        restartTask?.let(mainHandler::removeCallbacks)
        val task = Runnable { startRecognition() }
        restartTask = task
        mainHandler.postDelayed(task, delayMs)
    }

    private fun publishCurrent(message: String) {
        val id = activeId ?: return
        val base = store.loadRecord(id)
        MeetingRecordingRuntime.update(MeetingRecordingUiState(base, isRecording = !stopping, message = message))
    }

    private fun finishRecording() {
        if (finalizing || activeId == null) return
        finalizing = true
        stopping = true
        listening = false
        restartTask?.let(mainHandler::removeCallbacks)
        maxDurationTask?.let(mainHandler::removeCallbacks)
        maxDurationTask = null
        partialSave?.let(mainHandler::removeCallbacks)
        val id = activeId ?: return
        runCatching { recognizer?.stopListening() }
        runCatching { recognizer?.cancel() }
        runCatching { recognizer?.destroy() }
        recognizer = null
        MeetingRecordingRuntime.update(MeetingRecordingUiState(store.loadRecord(id), isSummarizing = true, message = "会议已结束，正在整理要点。"))
        mainScope.launch {
            val record = withContext(Dispatchers.IO) {
                writeMutex.withLock {
                    if (partialText.isNotBlank()) store.appendFinalSegment(id, partialText)
                    store.savePartialSegment(id, "")
                    store.markSummarizing(id, endedAt = System.currentTimeMillis())
                    store.loadRecord(id)
                }
            }
            if (record == null) {
                completeService("会议记录暂时无法读取。")
                return@launch
            }
            summarizeAndSave(record)
        }
    }

    private fun resumeSummarization(id: String) {
        if (finalizing) return
        val record = store.loadRecord(id)
        if (record == null || record.status != "summarizing") {
            stopSelf()
            return
        }
        activeId = id
        stopping = true
        finalizing = true
        MeetingRecordingRuntime.update(MeetingRecordingUiState(record, isSummarizing = true, message = "正在继续整理已保存的会议记录。"))
        mainScope.launch { summarizeAndSave(record) }
    }

    private suspend fun summarizeAndSave(record: MeetingRecord) {
        val provider = store.loadSummaryProvider()
        val summaryResult = JarvisCoordinator.summarizeMeetingTranscript(record.title, record.transcript, provider)
        val parsed = MeetingSummaryParser.parse(summaryResult.getOrNull(), record.transcript)
        val saveResult = withContext(Dispatchers.IO) {
            runCatching { store.finishMeeting(record.id, parsed.summary, parsed.title) }
        }
        val saved = saveResult.getOrNull()
        val statusMessage = when {
            saved == null -> "纪要写入失败，转写内容仍已保存在本机。请重试整理。"
            summaryResult.isSuccess -> "会议纪要已整理并保存。"
            else -> "整理服务暂不可用，基础要点已保存。"
        }
        MeetingRecordingRuntime.update(MeetingRecordingUiState(saved, message = statusMessage))
        completeService(statusMessage)
    }

    private fun isStopMeetingCommand(text: String): Boolean {
        val normalized = text.lowercase()
        val wakeWords = listOf(JarvisCoordinator.config.wakeWord, "贾维斯", "老六", "jarvis")
            .filter { it.isNotBlank() }
        if (wakeWords.any { normalized.contains(it.lowercase()) }) meetingWakeDetectedAt = System.currentTimeMillis()
        val wakeIsRecent = meetingWakeDetectedAt > 0L &&
            System.currentTimeMillis() - meetingWakeDetectedAt <= WAKE_TO_STOP_WINDOW_MS
        return wakeIsRecent && STOP_MEETING_COMMAND.containsMatchIn(text)
    }

    private fun isWakeOnlyCommand(text: String): Boolean {
        val normalized = text.lowercase().replace(Regex("[\\s，,。.!！?？、]"), "")
        return listOf(JarvisCoordinator.config.wakeWord, "贾维斯", "老六", "jarvis")
            .filter { it.isNotBlank() }
            .any { normalized == it.lowercase() }
    }

    private fun completeService(message: String) {
        MeetingRecordingRuntime.update(MeetingRecordingUiState(store.loadRecords().firstOrNull { it.id == activeId }, message = message))
        if (jarvisMicPaused) JarvisCoordinator.resumeMicrophoneAfterMeeting()
        jarvisMicPaused = false
        releaseWakeLock()
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun startForegroundCompat(): Boolean = runCatching {
        createNotificationChannel()
        val notification = buildNotification()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }.onFailure {
        Log.e(logTag, "Unable to start meeting foreground service", it)
        MeetingRecordingRuntime.update(MeetingRecordingUiState(message = "系统未允许会议录音服务启动，请回到前台后重试。"))
        stopSelf()
    }.isSuccess

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(CHANNEL_ID, "会议记录", NotificationManager.IMPORTANCE_LOW).apply {
                description = "会议进行时持续转写并保存纪要"
                setShowBadge(false)
            },
        )
    }

    private fun buildNotification(): Notification {
        val openApp = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val stop = PendingIntent.getService(
            this, 1, Intent(this, MeetingRecordingService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_terminal_notification)
            .setContentTitle("会议正在记录")
            .setContentText("转写已分段保存，最长 2 小时；唤醒老六并说“退出会议记录”可结束")
            .setContentIntent(openApp)
            .addAction(0, "结束会议", stop)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .build()
    }

    private fun acquireWakeLock() {
        if (wakeLock?.isHeld == true) return
        wakeLock = (getSystemService(Context.POWER_SERVICE) as PowerManager)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "$packageName:meeting-transcription")
            .apply { setReferenceCounted(false); acquire() }
    }

    private fun releaseWakeLock() {
        wakeLock?.let { lock -> if (lock.isHeld) lock.release() }
        wakeLock = null
    }

    override fun onDestroy() {
        stopping = true
        maxDurationTask?.let(mainHandler::removeCallbacks)
        maxDurationTask = null
        restartTask?.let(mainHandler::removeCallbacks)
        partialSave?.let(mainHandler::removeCallbacks)
        runCatching { recognizer?.cancel() }
        runCatching { recognizer?.destroy() }
        recognizer = null
        releaseWakeLock()
        if (!finalizing && jarvisMicPaused) JarvisCoordinator.resumeMicrophoneAfterMeeting()
        mainScope.cancel()
        ioScope.cancel()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    companion object {
        private const val CHANNEL_ID = "meeting_recording"
        private const val NOTIFICATION_ID = 4023
        private const val ACTION_START = "dev.remote.terminal.action.START_MEETING_RECORDING"
        private const val ACTION_STOP = "dev.remote.terminal.action.STOP_MEETING_RECORDING"
        private const val ACTION_SUMMARIZE = "dev.remote.terminal.action.SUMMARIZE_MEETING"
        private const val EXTRA_MEETING_ID = "meeting_id"
        private const val PARTIAL_SAVE_INTERVAL_MS = 700L
        private const val MAX_MEETING_DURATION_MS = 2L * 60L * 60L * 1000L
        private const val WAKE_TO_STOP_WINDOW_MS = 20_000L
        private val STOP_MEETING_COMMAND = Regex("(?:结束|停止|关闭|暂停|退出)(?:一下|掉)?(?:当前)?(?:的)?(?:会议记录|会议转写|会议纪要|会议|录音)")

        fun start(context: Context, meetingId: String? = null) {
            val isSummarizing = meetingId?.let { MeetingStore(context).loadRecord(it)?.status == "summarizing" } == true
            val intent = Intent(context, MeetingRecordingService::class.java)
                .setAction(if (isSummarizing) ACTION_SUMMARIZE else ACTION_START)
            if (meetingId != null) intent.putExtra(EXTRA_MEETING_ID, meetingId)
            if (isSummarizing) context.startService(intent) else ContextCompat.startForegroundService(context, intent)
        }

        fun stop(context: Context) {
            runCatching { context.startService(Intent(context, MeetingRecordingService::class.java).setAction(ACTION_STOP)) }
        }
    }
}

private data class ParsedMeetingSummary(val title: String, val summary: MeetingSummary)

private object MeetingSummaryParser {
    fun parse(raw: String?, transcript: String): ParsedMeetingSummary {
        val jsonText = raw.orEmpty().let { value ->
            val start = value.indexOf('{')
            val end = value.lastIndexOf('}')
            if (start >= 0 && end > start) value.substring(start, end + 1) else ""
        }
        val json = runCatching { JSONObject(jsonText) }.getOrNull()
        if (json != null) {
            val summary = MeetingSummary(
                topics = json.optJSONArray("topics").strings().take(8),
                conclusions = json.optJSONArray("conclusions").strings().take(8),
                todos = json.optJSONArray("todos").objects().mapNotNull { item ->
                    item.optString("task").trim().takeIf { it.isNotBlank() }
                        ?.let { MeetingTodo(it, item.optString("owner").trim()) }
                }.take(8),
            )
            if (summary.topics.isNotEmpty() || summary.conclusions.isNotEmpty() || summary.todos.isNotEmpty()) {
                val title = json.optString("title").trim().takeIf { it.isNotBlank() } ?: makeTitle(transcript)
                return ParsedMeetingSummary(title.take(40), summary)
            }
        }
        return fallback(transcript)
    }

    private fun fallback(transcript: String): ParsedMeetingSummary {
        val sentences = transcript.split(Regex("[。！？!?；;\\n]")).map { it.trim() }.filter { it.length >= 5 }
        val topics = sentences.take(3).ifEmpty { listOf("会议讨论") }
        val conclusions = sentences.filter { it.contains(Regex("决定|确认|结论|采用|改为|同意|定为")) }.take(6)
        val todoRegex = Regex("(?:由|负责人[:：]?)([^，。；;]+?)(?:负责|跟进|完成|处理)([^，。；;]+)")
        val todos = sentences.mapNotNull { line ->
            todoRegex.find(line)?.let { match -> MeetingTodo("${match.groupValues[1]}${match.groupValues[2]}".trim(), match.groupValues[1].trim()) }
        }.take(8)
        return ParsedMeetingSummary(makeTitle(transcript), MeetingSummary(topics, conclusions, todos))
    }

    private fun makeTitle(transcript: String): String {
        val first = transcript.split(Regex("[。！？!?；;\\n]")).firstOrNull { it.trim().length >= 4 }?.trim().orEmpty()
        return first.take(22).ifBlank { "会议纪要" }
    }

    private fun org.json.JSONArray?.strings(): List<String> = this?.let { array ->
        (0 until array.length()).map { array.optString(it).trim() }.filter { it.isNotBlank() }
    }.orEmpty()

    private fun org.json.JSONArray?.objects(): List<JSONObject> = this?.let { array ->
        (0 until array.length()).mapNotNull { array.optJSONObject(it) }
    }.orEmpty()
}
