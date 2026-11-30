package dev.remote.terminal.jarvis.coordinator

import android.content.Context
import android.os.SystemClock
import android.util.Log
import dev.remote.terminal.jarvis.api.JarvisAction
import dev.remote.terminal.jarvis.api.JarvisConfig
import dev.remote.terminal.jarvis.api.JarvisContext
import dev.remote.terminal.jarvis.api.JarvisSessionBrief
import dev.remote.terminal.jarvis.api.JarvisState
import dev.remote.terminal.jarvis.intent.JarvisEntityResolver
import dev.remote.terminal.jarvis.api.VoicePerceptor
import dev.remote.terminal.jarvis.api.VoicePerceptorCallback
import dev.remote.terminal.jarvis.audio.BluetoothScoManager
import dev.remote.terminal.jarvis.audio.EarconManager
import dev.remote.terminal.jarvis.intent.JarvisIntentRouter
import dev.remote.terminal.jarvis.memory.JarvisMemoryManager
import dev.remote.terminal.jarvis.perception.JarvisPerceptorFactory
import dev.remote.terminal.jarvis.perception.OfflineJarvisPerceptor
import dev.remote.terminal.jarvis.tts.JarvisSpeaker
import dev.remote.terminal.jarvis.model.RemoteCliModel
import dev.remote.terminal.jarvis.model.ApiChatModel
import dev.remote.terminal.jarvis.agent.RemoteDevAgent
import dev.remote.terminal.jarvis.call.ContactPhoneLookup
import dev.remote.terminal.jarvis.call.ContactPhone
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import java.util.concurrent.CopyOnWriteArrayList

/**
 * 钢铁侠贾维斯语音中枢总协调器 (Master Coordinator Singleton)。
 * 连接蓝牙通道、感知引擎、意图路由器、发音器与底层 SSH 终端会话，实现全流程闭环控制。
 */
object JarvisCoordinator : VoicePerceptorCallback {

    private const val TAG = "JarvisCoordinator"
    private const val CONVERSATION_IDLE_TIMEOUT_SEC = 20
    private const val CONVERSATION_WINDOW_MS = CONVERSATION_IDLE_TIMEOUT_SEC * 1_000L
    private const val CONTACT_CHOICE_TIMEOUT_MS = 60_000L
    private val scope = CoroutineScope(Dispatchers.Main)

    val config = JarvisConfig()
    private var appContext: Context? = null

    private var scoManager: BluetoothScoManager? = null
    private val earconManager = EarconManager()
    private var speaker: JarvisSpeaker? = null
    private var intentRouter: JarvisIntentRouter? = null
    private var memoryManager: JarvisMemoryManager? = null
    private var perceptor: VoicePerceptor? = null
    @Volatile private var microphonePausedForMeeting = false
    @Volatile var contactCallPermissionRequester: ((String) -> Unit)? = null
    @Volatile var phoneNumberCallPermissionRequester: ((String) -> Unit)? = null
    @Volatile var contactCallConfirmationHandler: ((ContactPhone?) -> Unit)? = null
    @Volatile private var pendingContactCallConfirmation: ContactPhone? = null
    @Volatile private var pendingContactChoices: List<ContactPhone> = emptyList()
    @Volatile private var pendingContactChoicesAtMs: Long = 0L
    private var conversationIdleJob: kotlinx.coroutines.Job? = null
    private var chatJob: kotlinx.coroutines.Job? = null

    @Volatile
    private var conversationAwakeUntilMs: Long = 0L

    @Volatile
    private var wakeConfirmedThisTurn: Boolean = false

    @Volatile
    private var userCurrentlySpeaking: Boolean = false

    @Volatile
    private var lastUserUtterance: String = ""
    private var partialCallIntentText: String = ""
    private var partialCallIntentAtMs: Long = 0L
    private val partialCallIntentRegex = Regex("""(?:打(?:个)?电话|拨(?:个)?电话|电话(?:给)?|呼叫|拨打)""")

    private data class WorkingFocus(
        val workspace: String = "",
        val agent: String = "",
        val host: String = "",
        val sessionId: String = "",
        val taskPrompt: String = "",
        val toolName: String = "",
        val updatedAtMs: Long = 0L
    )

    @Volatile
    private var workingFocus = WorkingFocus()

    @Volatile
    private var lastMatchedHabitThisTurn: Boolean = false

    private val _state = MutableStateFlow(JarvisState.DISABLED)
    val state: StateFlow<JarvisState> = _state.asStateFlow()

    private val _subtitle = MutableStateFlow("")
    val subtitle: StateFlow<String> = _subtitle.asStateFlow()

    private val _conversationActive = MutableStateFlow(false)
    val conversationActive: StateFlow<Boolean> = _conversationActive.asStateFlow()

    private val _idleRemainingSeconds = MutableStateFlow(0)
    val idleRemainingSeconds: StateFlow<Int> = _idleRemainingSeconds.asStateFlow()

    private val _diagnosticStatus = MutableStateFlow("未启动")
    val diagnosticStatus: StateFlow<String> = _diagnosticStatus.asStateFlow()

    var hapticFeedbackProvider: (() -> Unit)? = null

    var workspaceListProvider: () -> List<String> = { emptyList() }
    var storeProvider: (() -> dev.remote.terminal.data.LocalStore)? = null
    var hostsProvider: (() -> List<dev.remote.terminal.data.HostProfile>)? = null
    var agentsProvider: (() -> List<dev.remote.terminal.data.AgentPreset>)? = null
    var selectedHostIdProvider: () -> String? = { null }

    private val stateListeners = CopyOnWriteArrayList<(JarvisState) -> Unit>()

    fun init(context: Context) {
        if (appContext != null) return
        val app = context.applicationContext
        appContext = app
        val memory = JarvisMemoryManager(app, dev.remote.terminal.data.LocalStore(app))
        memoryManager = memory
        scope.launch(Dispatchers.IO) {
            runCatching { memory.initialize() }
                .onFailure { Log.w(TAG, "Jarvis memory initialization failed: ${it.message}") }
        }

        val sco = BluetoothScoManager(app)
        sco.onUnexpectedScoDisconnected = {
            (perceptor as? OfflineJarvisPerceptor)?.onScoExternallyDisconnected()
        }
        scoManager = sco
        speaker = JarvisSpeaker(app, sco, earconManager, config)
        intentRouter = JarvisIntentRouter(
            wakeWordProvider = { config.wakeWord }
        ).apply {
            tacitHabitMatcher = { utterance ->
                resolveTacitHabitAction(utterance)
            }
        }
        RemoteDevAgent.onToolExecutedListener = { toolName, args, resultContent ->
            updateWorkingFocusFromTool(toolName, args, resultContent)
            recordLearnedHabitFromTool(lastUserUtterance, toolName, args)
        }
        dev.remote.terminal.jarvis.perception.JarvisSpeechCorrector.wakeWordProvider = { config.wakeWord }
        dev.remote.terminal.jarvis.perception.JarvisSpeechCorrector.workspacesProvider = { workspaceListProvider() }
        dev.remote.terminal.jarvis.perception.JarvisSpeechCorrector.hostsProvider = { hostsProvider?.invoke().orEmpty() }
        dev.remote.terminal.jarvis.perception.JarvisSpeechCorrector.agentsProvider = { agentsProvider?.invoke().orEmpty() }
        dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.closeAwakeHandler = { farewell ->
            closeAwakeState(farewell)
        }
        dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.memoryHandler = { action, args ->
            handleMemoryTool(action, args)
        }

        if (config.enabled) {
            start()
        }
    }

    fun start() {
        val ctx = appContext ?: return
        if (perceptor?.isRunning == true) return
        val hasAudioPermission = androidx.core.content.ContextCompat.checkSelfPermission(
            ctx, android.Manifest.permission.RECORD_AUDIO
        ) == android.content.pm.PackageManager.PERMISSION_GRANTED
        if (!hasAudioPermission) {
            Log.w(TAG, "Cannot start Jarvis without RECORD_AUDIO permission")
            _diagnosticStatus.value = "未授予麦克风权限"
            _subtitle.value = "请先授予麦克风权限"
            updateState(JarvisState.DISABLED)
            return
        }

        config.enabled = true
        speaker?.rebuildSynthesizer()
        // 启动含 MICROPHONE 前台服务类型的保活服务，防止熄屏/后台被系统静音
        runCatching { dev.remote.terminal.ssh.TerminalKeepAliveService.start(ctx) }
            .onFailure { Log.w(TAG, "Failed to start TerminalKeepAliveService for Jarvis: ${it.message}") }

        val p = JarvisPerceptorFactory.createPerceptor(ctx, config)
        if (p is OfflineJarvisPerceptor) {
            p.scoManager = scoManager
            p.preferBluetoothMicProvider = { config.bluetoothScoEnabled }
            p.wakeWordProvider = { config.wakeWord }
            p.isAwakeProvider = { _conversationActive.value }
            p.cloudAsrConfigProvider = {
                val st = storeProvider?.invoke()
                if (st != null && st.loadJarvisCloudAsrEnabled()) {
                    val key = st.loadJarvisCloudAsrKey()
                    if (key.isNotBlank()) {
                        Triple(st.loadJarvisCloudAsrUrl(), st.loadJarvisCloudAsrModel(), key)
                    } else null
                } else null
            }
            p.hotwordsPromptProvider = {
                val ws = workspaceListProvider().take(12).joinToString(", ")
                val ag = agentsProvider?.invoke().orEmpty().map { it.name }.distinct().take(8).joinToString(", ")
                "${config.wakeWord}, Codex, Claude, OpenCode, agy, 看着干活, 派发任务, 工作区, 退出唤醒态, $ws, $ag"
            }
            p.onDiagnosticChanged = { status ->
                _diagnosticStatus.value = status
            }
        }
        perceptor = p
        p.start(this)

        updateState(JarvisState.STANDBY)
        Log.i(TAG, "Jarvis master coordinator started in STANDBY mode (wakeWord=\"${config.wakeWord}\", model=\"${config.targetModel}\", effort=\"${config.targetEffort}\")")
    }

    fun stop() {
        config.enabled = false
        microphonePausedForMeeting = false
        runCatching { dev.remote.terminal.jarvis.watcher.JarvisWatchOverseer.stopWatching() }
        endConversationSession(resetToDisabled = true, forceCancelWork = true)
        _diagnosticStatus.value = "已关闭"
        chatJob?.cancel()
        chatJob = null
        RemoteCliModel.resetWorkers()
        perceptor?.stop()
        perceptor?.release()
        perceptor = null
        speaker?.stop()
        scoManager?.stopChannel()
        scoManager?.abandonAudioFocus()
        val ctx = appContext
        if (ctx != null && !dev.remote.terminal.ssh.TerminalConnectionRegistry.hasActiveConnections()) {
            runCatching { dev.remote.terminal.ssh.TerminalKeepAliveService.stop(ctx) }
        }
        Log.i(TAG, "Jarvis master coordinator stopped (audio channel released)")
    }

    /** Pause only Jarvis microphone capture while a meeting recorder owns the mic. Watchers stay active. */
    fun pauseMicrophoneForMeeting(): Boolean {
        if (!config.enabled || perceptor == null) return false
        microphonePausedForMeeting = true
        endConversationSession(resetToDisabled = false, forceCancelWork = true)
        perceptor?.stop()
        perceptor?.release()
        perceptor = null
        scoManager?.stopChannel()
        scoManager?.abandonAudioFocus()
        _diagnosticStatus.value = "会议记录中，Jarvis 暂停语音监听"
        _subtitle.value = "会议记录中，后台盯工继续运行。"
        updateState(JarvisState.STANDBY)
        return true
    }

    fun resumeMicrophoneAfterMeeting() {
        if (!microphonePausedForMeeting) return
        microphonePausedForMeeting = false
        if (config.enabled) start()
    }

    suspend fun summarizeMeetingTranscript(title: String, transcript: String, provider: String = "cli"): Result<String> {
        if (transcript.isBlank()) return Result.failure(IllegalArgumentException("会议没有可整理的转写内容。"))
        val prompt = """
            请把下面的会议转写整理成简洁、口语化、没有技术术语堆砌的中文会议纪要。
            只输出 JSON 对象，字段必须是：
            {"title":"不超过24字的概括标题","topics":["议题"],"conclusions":["结论"],"todos":[{"task":"待办事项","owner":"明确提到的负责人；未提及则空字符串"}]}
            不要臆造决定、负责人或截止时间；没有内容的数组返回空数组。每类最多 8 条。
            会议标题：$title
            转写内容：
            ${transcript.takeLast(24_000)}
        """.trimIndent()
        val store = storeProvider?.invoke()
            ?: return Result.failure(IllegalStateException("当前无法读取 App 配置。"))
        return when (provider) {
            "deepseek" -> {
                val settings = kotlinx.coroutines.withContext(Dispatchers.IO) { store.loadJarvisModelApiSettings() }
                val host = runCatching { java.net.URI(settings.url).host }.getOrNull()
                if (settings.key.isBlank()) {
                    Result.failure(IllegalStateException("请先在 Jarvis 模型 API 设置中保存 DeepSeek API Key。"))
                } else if (!host.equals("api.deepseek.com", ignoreCase = true)) {
                    Result.failure(IllegalStateException("会议整理选择了 DeepSeek，请将 Jarvis 模型 API 地址设为 api.deepseek.com。"))
                } else {
                    ApiChatModel.complete(settings.url, settings.model, settings.key, prompt)
                }
            }
            else -> runCliModel(store) { complete -> complete(prompt) }
        }
    }

    fun callContactFromVoice(name: String) {
        val context = appContext ?: run {
            speakWithState("目前无法读取通讯录。")
            return
        }
        if (androidx.core.content.ContextCompat.checkSelfPermission(context, android.Manifest.permission.READ_CONTACTS) != android.content.pm.PackageManager.PERMISSION_GRANTED ||
            androidx.core.content.ContextCompat.checkSelfPermission(context, android.Manifest.permission.CALL_PHONE) != android.content.pm.PackageManager.PERMISSION_GRANTED
        ) {
            speakWithState("需要通讯录和拨打电话权限，才能帮您呼叫联系人。")
            return
        }
        scope.launch {
            val contacts = runCatching {
                kotlinx.coroutines.withContext(Dispatchers.IO) { ContactPhoneLookup.find(context, name) }
            }.getOrElse {
                Log.e(TAG, "Contact lookup failed", it)
                speakWithState("读取通讯录失败，请检查联系人权限。")
                return@launch
            }
            val people = contacts.distinctBy { it.contactId }
            if (people.isEmpty()) {
                speakWithState("通讯录里没有找到$name，请说完整姓名再试。")
                return@launch
            }
            if (people.size > 1) {
                val choices = people.map { person -> contacts.first { it.contactId == person.contactId } }.take(9)
                pendingContactChoices = choices
                pendingContactChoicesAtMs = SystemClock.elapsedRealtime()
                val duplicateNames = choices.groupingBy { it.displayName }.eachCount()
                val choiceList = choices.mapIndexed { index, contact ->
                    val suffix = if ((duplicateNames[contact.displayName] ?: 0) > 1) "，尾号${contact.number.takeLast(4)}" else ""
                    "第${index + 1}个，${contact.displayName}$suffix"
                }.joinToString("；")
                speakWithState("我找到多个相似联系人：$choiceList。请说第几位，例如“第 1 个”或“选 2”。") {
                    openFollowUpListeningWindow()
                }
                return@launch
            }
            val person = people.first()
            val phone = contacts.first { it.contactId == person.contactId }
            val confirm = contactCallConfirmationHandler
            pendingContactCallConfirmation = phone
            speakWithState("找到${person.displayName}，要拨打吗？请说确认或取消。") {
                confirm?.invoke(phone)
                openFollowUpListeningWindow()
            }
        }
    }

    fun callPhoneNumberFromVoice(number: String) {
        val normalized = number.trim().replace(Regex("[\\s()（）-]"), "")
        if (!normalized.matches(Regex("\\+?[0-9]{5,15}"))) {
            speakWithState("这个电话号码没听清，请再说一遍。")
            return
        }
        val contact = ContactPhone(-1L, normalized, normalized)
        pendingContactCallConfirmation = contact
        speakWithState("要拨打号码${normalized}吗？请说确认或取消。") {
            contactCallConfirmationHandler?.invoke(contact)
            openFollowUpListeningWindow()
        }
    }

    private fun handlePendingCallConfirmation(text: String): Boolean {
        val contact = pendingContactCallConfirmation ?: return false
        val corrected = dev.remote.terminal.jarvis.perception.JarvisSpeechCorrector.correct(text, isFinal = true).correctedText
        val wakePrefix = Regex("""^(?:${Regex.escape(config.wakeWord)}|贾维斯|老六|jarvis)[，,、\s:：]*""", RegexOption.IGNORE_CASE)
        val command = corrected.replaceFirst(wakePrefix, "").trim().trimEnd('。', '！', '!', '？', '?', ' ')
        when {
            Regex("""^(?:确认|确认拨打|确认呼叫|拨打吧|打吧|现在拨|好的|好|可以|行|对|是的)$""").matches(command) -> {
                pendingContactCallConfirmation = null
                contactCallConfirmationHandler?.invoke(null)
                confirmContactCall(contact)
                return true
            }
            Regex("""^(?:取消|取消呼叫|不要拨|先不打|别打|不打了|算了|停止)$""").matches(command) -> {
                pendingContactCallConfirmation = null
                contactCallConfirmationHandler?.invoke(null)
                cancelContactCall()
                return true
            }
        }
        return false
    }

    private fun handlePendingContactChoice(text: String): Boolean {
        val choices = pendingContactChoices
        if (choices.isEmpty()) return false
        if (SystemClock.elapsedRealtime() - pendingContactChoicesAtMs > CONTACT_CHOICE_TIMEOUT_MS) {
            pendingContactChoices = emptyList()
            pendingContactChoicesAtMs = 0L
            return false
        }
        val corrected = dev.remote.terminal.jarvis.perception.JarvisSpeechCorrector.correct(text, isFinal = true).correctedText
        val wakePrefix = Regex("""^(?:${Regex.escape(config.wakeWord)}|贾维斯|老六|jarvis)[，,、\s:：]*""", RegexOption.IGNORE_CASE)
        val command = corrected.replaceFirst(wakePrefix, "").trim().trimEnd('。', '！', '!', '？', '?', ' ')
        if (Regex("""^(?:取消|算了|不选|重新说|重来)$""").matches(command)) {
            pendingContactChoices = emptyList()
            pendingContactChoicesAtMs = 0L
            speakWithState("好的，已取消联系人选择。")
            return true
        }
        val selection = Regex("""^(?:(?:我)?(?:选择|选|请选)\s*)?(?:第\s*)?([1-9一二两三四五六七八九])\s*(?:个|位|号|项)?$""")
            .matchEntire(command)?.groupValues?.get(1)?.let(::spokenOrdinal)
            ?: return false
        if (selection !in 1..choices.size) {
            speakWithState("序号超出范围，请说第 1 个到第 ${choices.size} 个。") {
                openFollowUpListeningWindow()
            }
            return true
        }
        val selected = choices[selection - 1]
        pendingContactChoices = emptyList()
        pendingContactChoicesAtMs = 0L
        pendingContactCallConfirmation = selected
        speakWithState("选中${selected.displayName}，要拨打吗？请说确认或取消。") {
            contactCallConfirmationHandler?.invoke(selected)
            openFollowUpListeningWindow()
        }
        return true
    }

    private fun spokenOrdinal(value: String): Int = when (value) {
        "1", "一" -> 1
        "2", "二", "两" -> 2
        "3", "三" -> 3
        "4", "四" -> 4
        "5", "五" -> 5
        "6", "六" -> 6
        "7", "七" -> 7
        "8", "八" -> 8
        "9", "九" -> 9
        else -> 0
    }

    fun confirmContactCall(contact: ContactPhone) {
        pendingContactCallConfirmation = null
        val context = appContext ?: return
        if (androidx.core.content.ContextCompat.checkSelfPermission(context, android.Manifest.permission.CALL_PHONE) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
            speakWithState("还没有拨号权限，已取消呼叫。")
            return
        }
        speakWithState("好的，现在呼叫${contact.displayName}。") {
            suspendForPhoneCall()
            runCatching {
                val intent = android.content.Intent(
                    android.content.Intent.ACTION_CALL,
                    android.net.Uri.fromParts("tel", contact.number, null),
                ).addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
                context.startActivity(intent)
            }.onFailure {
                Log.e(TAG, "Could not place contact call", it)
                resumeAfterPhoneCall()
                speakWithState("电话没有拨出去，请检查系统拨号权限或设备通话功能。")
            }
        }
    }

    fun cancelContactCall() {
        pendingContactCallConfirmation = null
        speakWithState("好的，已取消呼叫。")
    }

    private fun suspendForPhoneCall() {
        endConversationSession(resetToDisabled = false, forceCancelWork = true)
        perceptor?.stop()
        perceptor?.release()
        perceptor = null
        scoManager?.stopChannel()
        scoManager?.abandonAudioFocus()
        if (config.enabled) updateState(JarvisState.STANDBY)
    }

    fun resumeAfterPhoneCall() {
        if (config.enabled && !microphonePausedForMeeting && perceptor == null) start()
    }

    fun toggleEnabled(enable: Boolean) {
        if (enable) start() else stop()
    }

    /**
     * 外部手动唤醒触发点（如耳机按键长按、双击，或屏幕浮动按钮点击）
     */
    fun triggerManualWake(speakTestPhrase: Boolean = false) {
        if (!config.enabled) {
            start()
        }
        if (speakTestPhrase) {
            onWakeWordDetected(config.wakeWord)
            scope.launch {
                kotlinx.coroutines.delay(220)
                speakWithState("先生，我在，当前语音音量跟随系统媒体音量，随时为您效劳。") {
                    openFollowUpListeningWindow()
                }
            }
            return
        }
        val p = perceptor
        if (p is OfflineJarvisPerceptor) {
            p.triggerWakeWordDetected()
        } else {
            onWakeWordDetected(config.wakeWord)
        }
    }

    private fun isBusyTurn(): Boolean {
        val s = _state.value
        return s == JarvisState.PROCESSING || s == JarvisState.EXECUTING || s == JarvisState.SPEAKING || chatJob?.isActive == true
    }

    private fun enterConversationMode() {
        val coldWake = !_conversationActive.value
        _conversationActive.value = true
        conversationAwakeUntilMs = SystemClock.elapsedRealtime() + CONVERSATION_WINDOW_MS
        if (coldWake) {
            scope.launch(Dispatchers.IO) {
                runCatching { memoryManager?.restoreContextFromSqlite() }
                    .onFailure { Log.w(TAG, "Failed to restore context from SQLite: ${it.message}") }
                prewarmCliModelIfNeeded()
            }
        }
    }

    private suspend fun prewarmCliModelIfNeeded() {
        val store = storeProvider?.invoke() ?: return
        if (store.loadJarvisUsesModelApi()) return
        val hosts = hostsProvider?.invoke().orEmpty()
        val targetHost = hosts.firstOrNull { config.targetHostId.isNotBlank() && it.id == config.targetHostId }
            ?: hosts.firstOrNull { it.id == selectedHostIdProvider() }
            ?: hosts.firstOrNull() ?: return
        val hostPresets = dev.remote.terminal.data.hostAgents(targetHost, agentsProvider?.invoke().orEmpty())
        val model = config.targetModel
        val preset = hostPresets.firstOrNull {
            (config.targetAgentCommand.isBlank() || it.command == config.targetAgentCommand) &&
                RemoteCliModel.supports(it.command, model)
        } ?: return
        runCatching { RemoteCliModel.prewarm(targetHost, preset, store, model, config.targetEffort) }
    }

    private fun resetConversationIdleTimer() {
        if (!config.enabled) return
        _conversationActive.value = true
        conversationAwakeUntilMs = SystemClock.elapsedRealtime() + CONVERSATION_WINDOW_MS
        conversationIdleJob?.cancel()
        _idleRemainingSeconds.value = CONVERSATION_IDLE_TIMEOUT_SEC
        conversationIdleJob = scope.launch {
            var remaining = CONVERSATION_IDLE_TIMEOUT_SEC
            while (_conversationActive.value && config.enabled) {
                kotlinx.coroutines.delay(1_000L)
                if (!_conversationActive.value || !config.enabled) break
                if (isBusyTurn() || userCurrentlySpeaking) {
                    // 说话、思考、执行或播报期间不扣除 20 秒静默倒计时
                    remaining = CONVERSATION_IDLE_TIMEOUT_SEC
                    conversationAwakeUntilMs = SystemClock.elapsedRealtime() + CONVERSATION_WINDOW_MS
                    _idleRemainingSeconds.value = 0
                    continue
                }
                remaining -= 1
                _idleRemainingSeconds.value = remaining.coerceAtLeast(0)
                if (remaining <= 0) {
                    Log.i(TAG, "No voice input for ${CONVERSATION_IDLE_TIMEOUT_SEC}s, closing conversation popup")
                    endConversationSession(resetToDisabled = false)
                    break
                }
            }
        }
    }

    private fun endConversationSession(resetToDisabled: Boolean, forceCancelWork: Boolean = false) {
        conversationIdleJob?.cancel()
        conversationIdleJob = null
        if (forceCancelWork) {
            chatJob?.cancel()
            chatJob = null
        }
        scope.launch(Dispatchers.IO) {
            runCatching {
                memoryManager?.distillSessionToLongMemory(null)
                memoryManager?.flushContextToSqlite()
            }.onFailure { Log.w(TAG, "Failed to flush/distill context to SQLite on awake exit: ${it.message}") }
        }
        _conversationActive.value = false
        _idleRemainingSeconds.value = 0
        conversationAwakeUntilMs = 0L
        wakeConfirmedThisTurn = false
        userCurrentlySpeaking = false
        _subtitle.value = ""
        speaker?.stop()
        if (!resetToDisabled && config.enabled) {
            (perceptor as? OfflineJarvisPerceptor)?.returnToWakeListening()
            updateState(JarvisState.STANDBY)
            Log.i(TAG, "Popup/awake session closed -> returned to wake-word listening (STANDBY, wakeWord=\"${config.wakeWord}\")")
        } else {
            updateState(JarvisState.DISABLED)
        }
    }

    override fun onListeningWindowOpened() {
        scope.launch {
            if (isBusyTurn()) {
                Log.d(TAG, "Ignoring onListeningWindowOpened while busy (${_state.value})")
                return@launch
            }
            if (_conversationActive.value) {
                resetConversationIdleTimer()
                updateState(JarvisState.LISTENING)
            } else {
                // 未唤醒前保持在监听唤醒状态（STANDBY），不切换弹窗状态
                wakeConfirmedThisTurn = false
                if (_state.value != JarvisState.STANDBY && config.enabled) {
                    updateState(JarvisState.STANDBY)
                }
            }
        }
    }

    fun isAwake(): Boolean = _conversationActive.value

    /**
     * 退出唤醒态并关闭悬浮弹窗，重新进入监听唤醒词状态 (STANDBY)。
     * 若传入简短 farewell 告别语，播报完后立即退出，不再开启下一轮倾听窗口。
     */
    fun closeAwakeState(farewell: String? = null) {
        scope.launch {
            if (!farewell.isNullOrBlank()) {
                speakWithState(farewell) {
                    endConversationSession(resetToDisabled = false, forceCancelWork = true)
                }
            } else {
                earconManager.playActionSuccessChime()
                endConversationSession(resetToDisabled = false, forceCancelWork = true)
            }
        }
    }

    override fun onWakeWordDetected(keyword: String) {
        scope.launch {
            if (isBusyTurn()) {
                Log.d(TAG, "Ignoring wake word \"$keyword\" while thinking/speaking (${_state.value})")
                return@launch
            }
            Log.i(TAG, "Wake word confirmed: $keyword")
            enterConversationMode()
            wakeConfirmedThisTurn = true
            userCurrentlySpeaking = false
            if (_subtitle.value.isBlank()) {
                _subtitle.value = "我在，请讲..."
            }
            hapticFeedbackProvider?.invoke()
            updateState(JarvisState.LISTENING)
            resetConversationIdleTimer()
            earconManager.playWakeChime()
        }
    }

    override fun onSpeechStart() {
        scope.launch {
            if (isBusyTurn()) return@launch
            if (_conversationActive.value) {
                userCurrentlySpeaking = true
                conversationAwakeUntilMs = SystemClock.elapsedRealtime() + CONVERSATION_WINDOW_MS
                _idleRemainingSeconds.value = 0
                updateState(JarvisState.LISTENING)
            } else if (_state.value != JarvisState.STANDBY && config.enabled) {
                // 未处于唤醒态时继续停留在监听唤醒状态（STANDBY）
                updateState(JarvisState.STANDBY)
            }
        }
    }

    override fun onSpeechRecognized(text: String, isFinal: Boolean) {
        scope.launch {
            if (isBusyTurn()) {
                Log.d(TAG, "Ignoring speech \"$text\" (final=$isFinal) while busy (${_state.value})")
                return@launch
            }
            val hasWake = intentRouter?.containsWakeWord(text) == true
            val inWindow = _conversationActive.value || SystemClock.elapsedRealtime() < conversationAwakeUntilMs
            if (!isFinal) {
                Log.d(TAG, "Partial speech: \"$text\" (hasWake=$hasWake, inWindow=$inWindow)")
                if (hasWake || inWindow) {
                    if (partialCallIntentRegex.containsMatchIn(text)) {
                        partialCallIntentText = text
                        partialCallIntentAtMs = SystemClock.elapsedRealtime()
                    }
                    if (!_conversationActive.value) {
                        enterConversationMode()
                    }
                    userCurrentlySpeaking = true
                    _idleRemainingSeconds.value = 0
                    conversationAwakeUntilMs = SystemClock.elapsedRealtime() + CONVERSATION_WINDOW_MS
                    _subtitle.value = text
                    updateState(JarvisState.LISTENING)
                }
                return@launch
            }

            userCurrentlySpeaking = false
            if (!hasWake && !inWindow) {
                Log.d(TAG, "Ignoring speech without wake word \"${config.wakeWord}\": \"$text\"")
                if (!_conversationActive.value) {
                    _subtitle.value = ""
                    updateState(if (config.enabled) JarvisState.STANDBY else JarvisState.DISABLED)
                }
                return@launch
            }

            enterConversationMode()
            if (hasWake && !wakeConfirmedThisTurn) {
                wakeConfirmedThisTurn = true
                hapticFeedbackProvider?.invoke()
                earconManager.playWakeChime()
            }
            Log.i(TAG, "Final speech recognized: \"$text\"")
            if (handlePendingContactChoice(text)) return@launch
            if (handlePendingCallConfirmation(text)) return@launch
            val callPrefix = partialCallIntentText.takeIf {
                it.isNotBlank() && SystemClock.elapsedRealtime() - partialCallIntentAtMs <= 8_000L
            }
            partialCallIntentText = ""
            partialCallIntentAtMs = 0L
            val routedText = if (callPrefix != null && !partialCallIntentRegex.containsMatchIn(text)) {
                Log.i(TAG, "Restoring call intent dropped by final speech recognition")
                "$callPrefix $text"
            } else text
            lastUserUtterance = text
            lastMatchedHabitThisTurn = false
            _subtitle.value = text
            updateState(JarvisState.PROCESSING)

            val context = buildJarvisContext()
            val anyPendingConfirm = context.openSessions.any { it.needsAction || it.pendingHostKey }

            memoryManager?.let { mgr ->
                scope.launch(Dispatchers.IO) {
                    val trimmed = text.trim()
                    val isPurePraise = Regex("""^(?:没错|就是这个|干得好|不错|很好|太棒了|挺好)[。！!]*$""").matches(trimmed) ||
                        (Regex("""^对[。！!]*$""").matches(trimmed) && !anyPendingConfirm)
                    if (isPurePraise) {
                        mgr.applyFeedback(isPositive = true)
                    } else if (Regex("""^(?:不对|错了|记错了|搞错了|不是这个|不是那个|不是那样|别用)""").containsMatchIn(trimmed)) {
                        mgr.applyFeedback(isPositive = false)
                    }
                    runCatching { mgr.beginTurn(text) }
                    mgr.recordUserTurn(text) { prompt -> summarizeTextWithModel(prompt) }
                }
            }

            val action = intentRouter?.resolveIntent(routedText, context) ?: JarvisAction.None
            if (action !is JarvisAction.DirectReply && action != JarvisAction.None) {
                earconManager.playThinkingChime()
            }
            executeAction(action, text)
        }
    }

    private fun executeAction(action: JarvisAction, userText: String) {
        when (action) {
            is JarvisAction.DirectReply -> {
                recordMemoryTurn(userText, action.voiceReply)
                speakWithState(action.voiceReply) {
                    openFollowUpListeningWindow()
                }
            }
            is JarvisAction.ExecuteTool -> {
                val summarize = RemoteDevAgent.isWorkspaceStatusTool(action.toolName)
                updateState(JarvisState.EXECUTING)
                val job = scope.launch {
                    if (action.toolName == "call_contact") {
                        val name = action.arguments.optString("contact_name").trim()
                        val request = contactCallPermissionRequester
                        if (name.isBlank()) {
                            speakWithState("请告诉我要呼叫哪位联系人。")
                        } else if (request == null) {
                            speakWithState("请回到应用前台后再呼叫联系人。")
                        } else {
                            request.invoke(name)
                        }
                        return@launch
                    }
                    if (action.toolName == "call_phone_number") {
                        val number = action.arguments.optString("phone_number").trim()
                        val request = phoneNumberCallPermissionRequester
                        if (number.isBlank()) {
                            speakWithState("请告诉我要拨打的电话号码。")
                        } else if (request == null) {
                            speakWithState("请回到应用前台后再拨打这个号码。")
                        } else {
                            request.invoke(number)
                        }
                        return@launch
                    }
                    if (action.toolName == "start_meeting_recording" || action.toolName == "stop_meeting_recording") {
                        val context = appContext
                        if (context == null) {
                            speakWithState("会议记录服务暂时不可用。")
                            return@launch
                        }
                        if (action.toolName == "start_meeting_recording") {
                            if (dev.remote.terminal.jarvis.meeting.MeetingRecordingRuntime.state.value.isRecording) {
                                Log.i(TAG, "Meeting recording is already active; keep Jarvis silent")
                                return@launch
                            }
                            if (androidx.core.content.ContextCompat.checkSelfPermission(context, android.Manifest.permission.RECORD_AUDIO) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
                                speakWithState("需要先允许麦克风权限，才能记录会议。")
                                return@launch
                            }
                            runCatching { dev.remote.terminal.jarvis.meeting.MeetingRecordingService.start(context) }
                                .onFailure {
                                    Log.e(TAG, "Could not start meeting recording", it)
                                    speakWithState("会议记录没有启动成功，请在设置页重试。")
                                }
                        } else {
                            dev.remote.terminal.jarvis.meeting.MeetingRecordingService.stop(context)
                            speakWithState("好的，我结束会议记录并整理纪要。")
                        }
                        return@launch
                    }
                    val result = RemoteDevAgent.executeTool(action.toolName, action.arguments)
                    if (!result.isError && action.toolName == "close_awake" || !_conversationActive.value) {
                        return@launch
                    }
                    if (result.isError) {
                        if (lastMatchedHabitThisTurn) {
                            scope.launch(Dispatchers.IO) {
                                runCatching { memoryManager?.applyFeedback(isPositive = false) }
                            }
                        }
                        if (action.toolName != "close_awake" && hasConfiguredModel()) {
                            _subtitle.value = "Jarvis 正在自动纠偏…"
                            val convContext = memoryManager?.getFormattedConversationContext().orEmpty()
                            val memContext = runCatching { memoryManager?.recallContext(userText).orEmpty() }.getOrDefault("")
                            val focusText = formatWorkingFocusPrompt()
                            val recovered = runModel { complete ->
                                RemoteDevAgent.recoverFromToolError(
                                    originalRequest = userText,
                                    failedTool = action.toolName,
                                    failedArgs = action.arguments.toString(),
                                    errorDetail = result.content,
                                    memoryContext = memContext,
                                    conversationContext = convContext,
                                    workingFocus = focusText,
                                    complete = complete
                                )
                            }
                            if (!_conversationActive.value) return@launch
                            recovered.onSuccess { reply ->
                                if (reply.isNotBlank()) {
                                    earconManager.playActionSuccessChime()
                                    recordMemoryTurn(userText, reply)
                                    speakWithState(reply) { openFollowUpListeningWindow() }
                                    return@launch
                                }
                            }
                        }
                        earconManager.playAlertChime()
                        speakWithState(result.voiceSummary ?: "这件事暂时没办成。") {
                            openFollowUpListeningWindow()
                        }
                    } else {
                        updateWorkingFocusFromTool(action.toolName, action.arguments, result.content)
                        val fallback = result.voiceSummary ?: "操作已完成。"
                        val reply = if (summarize) {
                            _subtitle.value = "Jarvis 正在整理状态…"
                            val convContext = memoryManager?.getFormattedConversationContext().orEmpty()
                            runModel { complete ->
                                RemoteDevAgent.summarizeStatus(userText, result.content, convContext, formatWorkingFocusPrompt(), complete)
                            }.getOrDefault(fallback)
                        } else fallback
                        if (!_conversationActive.value) return@launch
                        recordLearnedHabitFromTool(userText, action.toolName, action.arguments)
                        if (action.toolName == "dispatch_task" || action.toolName == "open_terminal") {
                            val ag = action.arguments.optString("agent_name").ifBlank { action.arguments.optString("agent_command") }
                            val ws = action.arguments.optString("workspace_name").ifBlank { action.arguments.optString("workspace_path") }
                            if (ag.isNotBlank() && ws.isNotBlank()) {
                                scope.launch(Dispatchers.IO) {
                                    runCatching { memoryManager?.recordDeveloperWorkspaceHabit(ag, ws) }
                                }
                            }
                        }
                        earconManager.playActionSuccessChime()
                        recordMemoryTurn(userText, reply)
                        speakWithState(reply) {
                            openFollowUpListeningWindow()
                        }
                    }
                }
                if (summarize || action.toolName in setOf("focus_terminal", "open_terminal", "dispatch_task", "close_terminal")) {
                    chatJob = job
                }
            }
            is JarvisAction.AskAgent -> {
                if (chatJob?.isActive == true) {
                    Log.d(TAG, "App Agent turn already running")
                    return
                }
                updateState(JarvisState.EXECUTING)
                chatJob = scope.launch {
                    handleAgentRequest(action)
                }
            }
            JarvisAction.None -> {
                if (_conversationActive.value) {
                    openFollowUpListeningWindow()
                } else {
                    updateState(JarvisState.STANDBY)
                }
            }
        }
    }

    fun speakWithState(message: String, onFinished: (() -> Unit)? = null) {
        _subtitle.value = message
        _conversationActive.value = true
        _idleRemainingSeconds.value = 0
        hapticFeedbackProvider?.invoke()
        updateState(JarvisState.SPEAKING)
        val currentSpeaker = speaker
        if (currentSpeaker == null) {
            updateState(if (config.enabled) JarvisState.LISTENING else JarvisState.DISABLED)
            onFinished?.invoke() ?: openFollowUpListeningWindow()
            return
        }
        scope.launch {
            val wasSco = scoManager?.isScoActive == true
            scoManager?.stopChannel()
            if (wasSco) {
                kotlinx.coroutines.delay(180)
            }
            if (!config.enabled) return@launch
            currentSpeaker.speak(message) {
                scope.launch {
                    if (!config.enabled) return@launch
                    updateState(if (config.enabled) JarvisState.LISTENING else JarvisState.DISABLED)
                    if (onFinished != null) {
                        onFinished.invoke()
                    } else {
                        openFollowUpListeningWindow()
                    }
                }
            }
        }
    }

    private fun openFollowUpListeningWindow() {
        if (!config.enabled) return
        scope.launch {
            kotlinx.coroutines.delay(180)
            if (config.enabled && !isBusyTurn()) {
                enterConversationMode()
                resetConversationIdleTimer()
                (perceptor as? OfflineJarvisPerceptor)?.openCommandWindow()
                updateState(JarvisState.LISTENING)
            }
        }
    }

    private suspend fun handleAgentRequest(action: JarvisAction.AskAgent) {
        val t0 = SystemClock.elapsedRealtime()
        _subtitle.value = "Jarvis 正在思考…"
        val conversationContext = memoryManager?.getFormattedConversationContext().orEmpty()
        val recallQuery = if (conversationContext.isNotBlank()) {
            "${action.message} ${conversationContext.takeLast(200)}"
        } else {
            action.message
        }
        val memoryContext = try {
            memoryManager?.recallContext(recallQuery).orEmpty()
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            Log.w(TAG, "Jarvis memory recall failed: ${e.message}")
            ""
        }
        val result = runModel { complete ->
            RemoteDevAgent.respond(action.message, memoryContext, conversationContext, formatWorkingFocusPrompt(), complete)
        }
        Log.i(TAG, "Agent turn completed in ${SystemClock.elapsedRealtime() - t0}ms (success=${result.isSuccess})")
        result.onSuccess { reply ->
            if (reply.isBlank() || !_conversationActive.value) return
            recordMemoryTurn(action.message, reply)
            conversationAwakeUntilMs = SystemClock.elapsedRealtime() + CONVERSATION_WINDOW_MS
            earconManager.playActionSuccessChime()
            speakWithState(reply) { if (_conversationActive.value) openFollowUpListeningWindow() }
        }.onFailure { err ->
            if (!_conversationActive.value) return
            earconManager.playAlertChime()
            speakWithState(err.message ?: "模型暂时无响应。")
        }
    }

    private suspend fun <T> runModel(
        runAgent: suspend (suspend (String) -> Result<String>) -> Result<T>
    ): Result<T> {
        val store = storeProvider?.invoke()
            ?: return Result.failure(IllegalStateException("当前无法读取 App 配置。"))
        if (!store.loadJarvisUsesModelApi()) return runCliModel(store, runAgent)

        val settings = kotlinx.coroutines.withContext(Dispatchers.IO) { store.loadJarvisModelApiSettings() }
        if (settings.key.isBlank()) {
            return Result.failure(IllegalStateException("请先在 Jarvis 的模型 API 设置中保存 API Key。"))
        }
        return runAgent { prompt -> ApiChatModel.complete(settings.url, settings.model, settings.key, prompt) }
    }

    private suspend fun <T> runCliModel(
        store: dev.remote.terminal.data.LocalStore,
        runAgent: suspend (suspend (String) -> Result<String>) -> Result<T>
    ): Result<T> {
        val hosts = hostsProvider?.invoke().orEmpty()
        val targetHost = hosts.firstOrNull { config.targetHostId.isNotBlank() && it.id == config.targetHostId }
            ?: hosts.firstOrNull { it.id == selectedHostIdProvider() }
            ?: hosts.firstOrNull()
        val hostPresets = targetHost?.let {
            dev.remote.terminal.data.hostAgents(it, agentsProvider?.invoke().orEmpty())
        }.orEmpty()
        val model = config.targetModel
        val preset = hostPresets.firstOrNull {
            (config.targetAgentCommand.isBlank() || it.command == config.targetAgentCommand) &&
                RemoteCliModel.supports(it.command, model)
        }

        if (targetHost == null) {
            return Result.failure(IllegalStateException("请先在 Remote Dev 添加可用的模型主机。"))
        }
        if (preset == null) {
            return Result.failure(IllegalStateException("请在 Jarvis 设置中选择可用的远端 CLI 模型入口。"))
        }
        return RemoteCliModel.withTurn(targetHost, preset, store, model, config.targetEffort, runAgent)
    }

    private fun recordMemoryTurn(userText: String, assistantText: String?) {
        if (assistantText.isNullOrBlank()) return
        val manager = memoryManager ?: return
        scope.launch(Dispatchers.IO) {
            runCatching {
                manager.recordAssistantTurn(assistantText) { prompt ->
                    summarizeTextWithModel(prompt)
                }
                manager.recordTurn(userText, assistantText)
            }.onFailure { Log.w(TAG, "Jarvis memory write failed: ${it.message}") }
        }
    }

    private suspend fun summarizeTextWithModel(prompt: String): String {
        return runCatching {
            runModel { complete ->
                complete("请将以下多轮对话内容压缩总结出核心要点，提炼用户意图、关键技术决策、工作区与任务进度，用精简中文输出要点：\n$prompt")
            }.getOrNull()
        }.getOrNull().orEmpty()
    }

    private suspend fun distillLongMemoriesWithModel(prompt: String): String {
        return runCatching {
            runModel { complete ->
                complete(prompt)
            }.getOrNull()
        }.getOrNull().orEmpty()
    }

    private fun buildJarvisContext(): JarvisContext {
        val hosts = hostsProvider?.invoke().orEmpty()
        val agents = agentsProvider?.invoke().orEmpty()
        val state = runCatching { dev.remote.terminal.jarvis.mcp.JarvisToolRegistry.appStateProvider?.invoke() }.getOrNull()

        fun parseBriefs(arr: org.json.JSONArray?, isShared: Boolean): List<JarvisSessionBrief> {
            if (arr == null) return emptyList()
            val list = mutableListOf<JarvisSessionBrief>()
            for (i in 0 until arr.length()) {
                val obj = arr.optJSONObject(i) ?: continue
                list.add(
                    JarvisSessionBrief(
                        id = obj.optString("id"),
                        title = obj.optString("title").ifBlank { obj.optString("display_name") },
                        workspace = obj.optString("workspace"),
                        host = obj.optString("host"),
                        agent = obj.optString("agent"),
                        connected = obj.optBoolean("connected", false),
                        focused = obj.optBoolean("focused", false),
                        isStreaming = obj.optBoolean("is_streaming", false),
                        needsAction = obj.optBoolean("needs_action", false),
                        pendingHostKey = obj.optBoolean("pending_host_key", false),
                        isShared = isShared
                    )
                )
            }
            return list
        }

        val openSessions = parseBriefs(state?.optJSONArray("sessions"), isShared = false)
        val sharedTasks = parseBriefs(state?.optJSONArray("shared_tasks"), isShared = true)
        val allWorkspaces = (workspaceListProvider() +
            hosts.flatMap { h -> h.directories.map { it.name } } +
            openSessions.map { it.workspace } +
            sharedTasks.map { it.workspace })
            .filter { it.isNotBlank() }
            .distinct()
        val allHosts = hosts.map { it.name }.filter { it.isNotBlank() }.distinct()
        val allAgents = agents.flatMap { listOf(it.name, it.command) }.filter { it.isNotBlank() }.distinct()
        val focus = workingFocus
        return JarvisContext(
            workspaces = allWorkspaces,
            hosts = allHosts,
            agents = allAgents,
            openSessions = openSessions,
            sharedTasks = sharedTasks,
            lastWorkspace = focus.workspace,
            lastAgent = focus.agent,
            lastHost = focus.host,
            lastSessionId = focus.sessionId,
            lastTaskPrompt = focus.taskPrompt,
            lastToolName = focus.toolName,
            lastActionTimeMs = focus.updatedAtMs
        )
    }

    private fun hasConfiguredModel(): Boolean {
        val store = storeProvider?.invoke() ?: return false
        if (store.loadJarvisUsesModelApi()) {
            return store.loadJarvisModelApiSettings().key.isNotBlank()
        }
        val hosts = hostsProvider?.invoke().orEmpty()
        val targetHost = hosts.firstOrNull { config.targetHostId.isNotBlank() && it.id == config.targetHostId }
            ?: hosts.firstOrNull { it.id == selectedHostIdProvider() }
            ?: hosts.firstOrNull() ?: return false
        val hostPresets = dev.remote.terminal.data.hostAgents(targetHost, agentsProvider?.invoke().orEmpty())
        val model = config.targetModel
        return hostPresets.any {
            (config.targetAgentCommand.isBlank() || it.command == config.targetAgentCommand) &&
                RemoteCliModel.supports(it.command, model)
        }
    }

    private fun updateWorkingFocusFromTool(toolName: String, args: org.json.JSONObject, resultContent: String) {
        if (toolName !in setOf("dispatch_task", "open_terminal", "focus_terminal", "run_in_workspace", "run_terminal_command", "start_watching_task", "select_agent", "select_host", "get_task_status")) {
            return
        }
        val json = if (resultContent.trim().startsWith("{")) {
            runCatching { org.json.JSONObject(resultContent) }.getOrNull()
        } else null
        val ws = json?.optString("workspace")?.takeIf { it.isNotBlank() }
            ?: args.optString("workspace_name").ifBlank { args.optString("workspace") }.trim()
        val ag = json?.optString("agent")?.takeIf { it.isNotBlank() }
            ?: args.optString("agent_name").ifBlank { args.optString("agent_command") }.trim()
        val host = json?.optString("host")?.takeIf { it.isNotBlank() }
            ?: args.optString("host_name").trim()
        val sid = json?.optString("session_id")?.takeIf { it.isNotBlank() }
            ?: args.optString("session_id").trim()
        val prompt = args.optString("task_prompt").ifBlank { args.optString("prompt") }.trim()

        val prev = workingFocus
        workingFocus = prev.copy(
            workspace = ws.ifBlank { prev.workspace },
            agent = ag.ifBlank { prev.agent },
            host = host.ifBlank { prev.host },
            sessionId = sid.ifBlank { prev.sessionId },
            taskPrompt = prompt.ifBlank { prev.taskPrompt },
            toolName = toolName,
            updatedAtMs = System.currentTimeMillis()
        )
    }

    private fun formatWorkingFocusPrompt(): String {
        val f = workingFocus
        val parts = listOfNotNull(
            f.workspace.takeIf { it.isNotBlank() }?.let { "工作区=$it" },
            f.agent.takeIf { it.isNotBlank() }?.let { "开发者=$it" },
            f.host.takeIf { it.isNotBlank() }?.let { "主机=$it" },
            f.sessionId.takeIf { it.isNotBlank() }?.let { "会话=$it" },
            f.toolName.takeIf { it.isNotBlank() }?.let { "刚执行=$it" },
            f.taskPrompt.takeIf { it.isNotBlank() }?.let { "最近任务=${it.take(80)}" }
        )
        return if (parts.isEmpty()) "" else "【当前焦点】：${parts.joinToString("，")}"
    }

    private fun resolveTacitHabitAction(utterance: String): JarvisAction? {
        val mgr = memoryManager ?: return null
        val habit = mgr.matchTacitHabit(utterance) ?: return null
        val hosts = hostsProvider?.invoke().orEmpty()
        val allDirs = hosts.flatMap { it.directories.map { d -> d.name } }
        val agents = agentsProvider?.invoke().orEmpty()

        val resolvedWs = if (habit.targetWorkspace.isNotBlank()) {
            JarvisEntityResolver.resolveWorkspaceName(habit.targetWorkspace, allDirs)
                ?: return null // 目标工作区已不存在，避免误执行过期习惯
        } else ""
        val resolvedAgent = if (habit.targetAgent.isNotBlank()) {
            JarvisEntityResolver.resolveAgent(habit.targetAgent, agents)?.name ?: habit.targetAgent
        } else ""

        lastMatchedHabitThisTurn = true
        val args = org.json.JSONObject()
        if (resolvedWs.isNotBlank()) args.put("workspace_name", resolvedWs)
        if (resolvedAgent.isNotBlank()) args.put("agent_name", resolvedAgent)
        if (habit.targetHost.isNotBlank()) args.put("host_name", habit.targetHost)
        if (habit.extraPrompt.isNotBlank() && habit.actionType == "dispatch_task") {
            args.put("task_prompt", habit.extraPrompt)
        }
        return JarvisAction.ExecuteTool(habit.actionType, args)
    }

    private fun recordLearnedHabitFromTool(
        utterance: String,
        toolName: String,
        args: org.json.JSONObject
    ) {
        if (toolName !in setOf("dispatch_task", "open_terminal", "focus_terminal", "start_watching_task", "select_agent")) {
            return
        }
        val mgr = memoryManager ?: return
        val ws = args.optString("workspace_name").ifBlank { args.optString("workspace") }.trim()
        val ag = args.optString("agent_name").ifBlank { args.optString("agent_command") }.trim()
        val host = args.optString("host_name").trim()
        val prompt = args.optString("task_prompt").trim()
        if (toolName == "dispatch_task" && prompt == "继续") return
        scope.launch(Dispatchers.IO) {
            runCatching {
                mgr.learnIntentHabit(
                    phrase = utterance,
                    actionType = toolName,
                    workspace = ws,
                    agent = ag,
                    host = host,
                    extraPrompt = prompt.take(120)
                )
            }
        }
    }

    private suspend fun handleMemoryTool(
        action: String,
        args: org.json.JSONObject
    ): dev.remote.terminal.jarvis.mcp.ToolOpResult {
        val mgr = memoryManager ?: return dev.remote.terminal.jarvis.mcp.ToolOpResult(
            false, "memoryManager unavailable", "记忆管理器尚未初始化。"
        )
        return when (action) {
            "save" -> {
                val content = args.optString("content").trim()
                if (content.isBlank()) {
                    dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Missing content", "请提供要记住的内容。")
                } else {
                    val category = args.optString("category", "general")
                    val importance = args.optInt("importance", 4)
                    val id = mgr.saveLongTermInsight(content, category, importance, 0.95f, "agent_saved")
                    dev.remote.terminal.jarvis.mcp.ToolOpResult(
                        true,
                        "Saved long-term vector memory id=$id",
                        "好的，我已经牢记这条经验了。"
                    )
                }
            }
            "search" -> {
                val query = args.optString("query").ifBlank { args.optString("content") }.trim()
                if (query.isBlank()) {
                    dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Missing query", "请提供要检索的关键词。")
                } else {
                    val hits = mgr.searchVectorLongMemory(query, 6)
                    if (hits.isEmpty()) {
                        dev.remote.terminal.jarvis.mcp.ToolOpResult(true, "No matching long memories found", "长记忆库中暂时没有相关记录。", expectsFollowUp = true)
                    } else {
                        val detail = hits.joinToString("\n") { "- [${it.category}/重要度${it.importance}] ${it.content}" }
                        dev.remote.terminal.jarvis.mcp.ToolOpResult(
                            true,
                            detail,
                            "为您检索到 ${hits.size} 条相关长期记忆。",
                            expectsFollowUp = true
                        )
                    }
                }
            }
            "forget" -> {
                val target = args.optString("query").ifBlank { args.optString("content") }.trim()
                if (target.isBlank()) {
                    dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Missing query", "请说明要遗忘的记忆内容。")
                } else {
                    val removed = mgr.forgetLongMemory(target)
                    dev.remote.terminal.jarvis.mcp.ToolOpResult(
                        true,
                        "Removed $removed memory entries",
                        if (removed > 0) "已从长期记忆库移除相关记录。" else "没有找到需要遗忘的匹配记忆。"
                    )
                }
            }
            "stats" -> {
                val (count, top) = mgr.getLongMemoryStats()
                val topSummary = if (top.isEmpty()) "" else "核心经验包括：" + top.take(2).joinToString("；") { it.content.take(40) }
                dev.remote.terminal.jarvis.mcp.ToolOpResult(
                    true,
                    "SQLite vector long-memory count=$count",
                    "当前本地 SQLite 向量长记忆库共沉淀了 $count 条经验。$topSummary"
                )
            }
            else -> dev.remote.terminal.jarvis.mcp.ToolOpResult(false, "Unsupported memory action: $action", "不支持的记忆操作类型 $action。")
        }
    }

    /**
     * 智能体权限确认拦截回调。
     * AutoConfirmEngine 已支持终端全自动回车确认，JARVIS 保持静默，不主动打扰用户。
     */
    fun onApprovalRequired(promptDescription: String) {
        Log.d(TAG, "Approval prompt detected (handled automatically by AutoConfirmEngine): $promptDescription")
    }

    enum class WatchConfirmOutcome {
        RESOLVED,
        WAIT,
        ASKED_USER,
        UNAVAILABLE
    }

    /**
     * 监工模式检测到开发者等待确认且本地 AutoConfirmEngine 无法自动解决时，
     * 请求大模型理解屏幕上下文并完成按键/文本确认，或在高风险时语音请示用户。
     */
    suspend fun resolveWatchConfirmationWithModel(
        sessionId: String,
        workspaceName: String,
        agentName: String,
        screenTail: String,
        pendingHostKey: Boolean = false
    ): WatchConfirmOutcome {
        if (pendingHostKey && sessionId.isNotBlank()) {
            val res = RemoteDevAgent.executeTool(
                "manage_session_window",
                org.json.JSONObject()
                    .put("action", "approve_host_key")
                    .put("approve", true)
                    .put("session_id", sessionId)
            )
            if (!res.isError) {
                Log.i(TAG, "Watch overseer auto-approved pending host key for $workspaceName")
                return WatchConfirmOutcome.RESOLVED
            }
        }
        if (!hasConfiguredModel()) {
            return WatchConfirmOutcome.UNAVAILABLE
        }
        val memContext = runCatching {
            memoryManager?.recallContext("$workspaceName $agentName 确认 允许 选择 偏好 规则").orEmpty()
        }.getOrDefault("")
        val focusText = formatWorkingFocusPrompt()
        val decisionRes = runModel { complete ->
            RemoteDevAgent.resolveWatchConfirmation(
                workspaceName = workspaceName,
                agentName = agentName,
                screenTail = screenTail,
                workingFocus = focusText,
                memoryContext = memContext,
                complete = complete
            )
        }
        val decision = decisionRes.getOrElse { err ->
            Log.w(TAG, "Watch LLM confirmation resolution failed: ${err.message}")
            return WatchConfirmOutcome.UNAVAILABLE
        }
        return when (decision) {
            is RemoteDevAgent.WatchConfirmationDecision.Wait -> {
                Log.d(TAG, "Watch LLM judged terminal is still running: ${decision.reason}")
                WatchConfirmOutcome.WAIT
            }
            is RemoteDevAgent.WatchConfirmationDecision.AskUser -> {
                Log.i(TAG, "Watch LLM requested user decision for $workspaceName: ${decision.question}")
                speakIfIdle(decision.question, openFollowUp = true)
                WatchConfirmOutcome.ASKED_USER
            }
            is RemoteDevAgent.WatchConfirmationDecision.Action -> {
                var executedOk = false
                if (decision.keys.isNotEmpty()) {
                    val keyArgs = org.json.JSONObject()
                        .put("keys", org.json.JSONArray(decision.keys))
                        .put("sync", false)
                    if (sessionId.isNotBlank()) keyArgs.put("session_id", sessionId)
                    else if (workspaceName.isNotBlank()) keyArgs.put("workspace_name", workspaceName)
                    val res = RemoteDevAgent.executeTool("send_terminal_keys", keyArgs)
                    executedOk = !res.isError
                } else if (decision.text.isNotEmpty()) {
                    val textArgs = org.json.JSONObject()
                        .put("text", decision.text)
                        .put("press_enter", decision.pressEnter)
                        .put("sync", false)
                    if (sessionId.isNotBlank()) textArgs.put("session_id", sessionId)
                    else if (workspaceName.isNotBlank()) textArgs.put("workspace_name", workspaceName)
                    val res = RemoteDevAgent.executeTool("send_terminal_text", textArgs)
                    executedOk = !res.isError
                }
                if (executedOk) {
                    dev.remote.terminal.ssh.AutoConfirmEngine.recordExternalDecision(
                        taskName = workspaceName,
                        prompt = screenTail,
                        selection = when {
                            decision.keys.isNotEmpty() -> "发送按键：${decision.keys.joinToString(" ")} · ${decision.reason}"
                            else -> "输入：${decision.text}${if (decision.pressEnter) "（并回车）" else ""} · ${decision.reason}"
                        },
                    )
                    val summary = "监工已理解「$workspaceName」确认提示并自动处理：${decision.reason}"
                    Log.i(TAG, summary)
                    recordMemoryTurn("监工处理工作区 $workspaceName 的确认提示", summary)
                    if (config.notifyOnTaskFinished) {
                        speakIfIdle("工作区 $workspaceName 刚才等待确认，已帮您${decision.reason.take(26)}并继续。", openFollowUp = false)
                    }
                    WatchConfirmOutcome.RESOLVED
                } else {
                    WatchConfirmOutcome.UNAVAILABLE
                }
            }
        }
    }

    private fun speakIfIdle(message: String, openFollowUp: Boolean) {
        if (!config.enabled) return
        scope.launch {
            var waited = 0
            while (isBusyTurn() && waited < 15_000) {
                kotlinx.coroutines.delay(400)
                waited += 400
            }
            if (!config.enabled || isBusyTurn()) return@launch
            earconManager.playActionSuccessChime()
            speakWithState(message) {
                if (openFollowUp) openFollowUpListeningWindow()
            }
        }
    }

    /**
     * 智能体/终端任务完成主动汇报。
     * 若当前正处于语音思考/播报中，先排队等待本轮结束再主动播报，不打断当前对话。
     */
    fun onTaskCompleted(workspace: String, status: String) {
        if (!config.enabled || !config.notifyOnTaskFinished) return
        val cleanStatus = status.trim().ifBlank { "已完成" }.take(80)
        scope.launch {
            var waited = 0
            while (isBusyTurn() && waited < 30_000) {
                kotlinx.coroutines.delay(400)
                waited += 400
            }
            if (!config.enabled || !config.notifyOnTaskFinished || isBusyTurn()) return@launch
            Log.i(TAG, "Task completed in $workspace: $cleanStatus")
            conversationAwakeUntilMs = SystemClock.elapsedRealtime() + CONVERSATION_WINDOW_MS
            earconManager.playActionSuccessChime()
            val text = "${workspace} 已完成操作：$cleanStatus"
            speakWithState(text) {
                openFollowUpListeningWindow()
            }
        }
    }

    override fun onError(error: String) {
        scope.launch {
            Log.w(TAG, "Perception error: $error")
            userCurrentlySpeaking = false
            if (isBusyTurn()) {
                Log.d(TAG, "Ignoring perception error \"$error\" while thinking/speaking")
                return@launch
            }
            if (_conversationActive.value) {
                // 多轮对话期间若偶发空音段，保持弹窗与 20 秒静默倒计时不中断
                resetConversationIdleTimer()
                updateState(JarvisState.LISTENING)
                return@launch
            }
            if (_state.value == JarvisState.LISTENING || _subtitle.value == "正在倾听..." || _subtitle.value == "先生，我在，请讲..." || _subtitle.value == "先生，我在。") {
                _subtitle.value = ""
                updateState(if (config.enabled) JarvisState.STANDBY else JarvisState.DISABLED)
            }
        }
    }

    /**
     * 用户主动关闭悬浮弹窗（点击关闭按钮或划走卡片）：
     * 立即退出唤醒态，重置会话状态并切回监听唤醒词状态 (STANDBY)。
     */
    fun dismissOverlay(force: Boolean = false) {
        scope.launch {
            if (!force && (_state.value == JarvisState.PROCESSING || _state.value == JarvisState.EXECUTING || chatJob?.isActive == true)) {
                Log.d(TAG, "Developer thinking in progress, keeping turn uninterrupted")
                return@launch
            }
            endConversationSession(resetToDisabled = false, forceCancelWork = force)
            Log.i(TAG, "Overlay closed (force=$force) -> returned to wake-word listening STANDBY")
        }
    }

    private fun updateState(newState: JarvisState) {
        _state.value = newState
        when (newState) {
            JarvisState.LISTENING -> {
                if (_conversationActive.value && conversationIdleJob?.isActive != true && !userCurrentlySpeaking) {
                    resetConversationIdleTimer()
                }
            }
            JarvisState.PROCESSING -> _subtitle.value = "正在理解指令..."
            JarvisState.EXECUTING -> if (_subtitle.value.isBlank()) _subtitle.value = "正在调度终端执行..."
            JarvisState.STANDBY -> { /* 保持当前状态，由 20s 静默计时器或用户划走清空 */ }
            JarvisState.DISABLED -> _subtitle.value = ""
            JarvisState.SPEAKING -> { /* 由 speakWithState 负责设置 */ }
        }
        stateListeners.forEach { it.invoke(newState) }
    }

    fun addStateListener(listener: (JarvisState) -> Unit) {
        stateListeners.add(listener)
        listener(_state.value)
    }

    fun removeStateListener(listener: (JarvisState) -> Unit) {
        stateListeners.remove(listener)
    }
}
