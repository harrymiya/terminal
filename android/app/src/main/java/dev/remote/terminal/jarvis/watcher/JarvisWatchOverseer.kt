package dev.remote.terminal.jarvis.watcher

import android.os.SystemClock
import android.util.Log
import dev.remote.terminal.jarvis.coordinator.JarvisCoordinator
import dev.remote.terminal.jarvis.mcp.JarvisToolRegistry
import dev.remote.terminal.jarvis.mcp.SessionSelector
import dev.remote.terminal.jarvis.mcp.WatchSessionSnapshot
import dev.remote.terminal.ssh.AutoConfirmEngine
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap

data class WatchTarget(
    val selector: SessionSelector,
    val workspaceName: String,
    val agentName: String = "",
    val notifyOnCompletion: Boolean = true,
    val notifyOnError: Boolean = true,
    val startedAt: Long = System.currentTimeMillis()
)

data class WatchStatusSnapshot(
    val isWatching: Boolean,
    val workspace: String = "",
    val agent: String = "",
    val sessionId: String = "",
    val durationSeconds: Long = 0,
    val checkCount: Int = 0,
    val tokenUsed: Int = 0, // 平时 0 Token 本地感知；仅卡在自动确认解不开的提示时才请求大模型
    val lastObservedSummary: String = "",
    val currentPollIntervalMs: Long = 0,
    val sessions: List<WatchStatusEntry> = emptyList(),
)

data class WatchStatusEntry(
    val sessionId: String,
    val workspace: String,
    val agent: String,
    val durationSeconds: Long,
    val checkCount: Int,
    val tokenUsed: Int,
    val lastObservedSummary: String,
    val currentPollIntervalMs: Long,
)

/**
 * 钢铁侠贾维斯任务监工中枢 (Jarvis Watch Overseer)。
 * 业界最科学的低功耗、低Token终端与工作区任务看护方案：
 * 1. 0 Token 本地感知：本地正则过滤 ANSI 乱码与光标/进度条抖动，仅通过内容哈希与本地规则检测完成/异常；
 * 2. 动态自适应心跳：终端无输出变化时指数级退避（3s -> 6s -> 12s -> 25s），终端持续输出时保持 3s 灵敏探测；
 * 3. 大模型兜底确认：当开发者 Agent 卡在等待确认/选择菜单且内置自动回车解决不了时，自动请求大模型理解屏幕并完成按键/文本确认；
 * 4. 极低电池功耗与里程碑主动汇报：支持 20 分钟超时自动解除保护。
 */
object JarvisWatchOverseer {
    private const val TAG = "JarvisWatchOverseer"
    private const val MIN_POLL_INTERVAL_MS = 3_000L
    private const val MAX_POLL_INTERVAL_MS = 25_000L
    private const val MAX_WATCH_DURATION_MS = 20 * 60 * 1_000L // 20分钟超时保护
    private const val MAX_AUTO_LLM_CONFIRMS_PER_WATCH = 6

    @Volatile var autoConfirmEnabled: Boolean = true

    private val scope = CoroutineScope(Dispatchers.Default + SupervisorJob())
    private class WatchState(val target: WatchTarget, val key: String) {
        @Volatile var job: Job? = null
        @Volatile var lastCleanHash = ""
        @Volatile var checkCounter = 0
        @Volatile var llmAssistCounter = 0
        @Volatile var currentIntervalMs = MIN_POLL_INTERVAL_MS
        @Volatile var lastStatusDescription = "正在启动"
    }
    private val watches = ConcurrentHashMap<String, WatchState>()
    @Volatile private var lastStoppedDescription = "待命"

    private val _isWatchingFlow = MutableStateFlow(false)
    val isWatchingFlow: StateFlow<Boolean> = _isWatchingFlow.asStateFlow()

    // 终端 ANSI 控制符正则过滤
    private val ANSI_REGEX = Regex("""\x1B(?:[@-Z\\-_]|\[[0-?]*[ -/]*[@-~])""")
    // 进度条/动态 Spinner/时间戳抖动本地过滤 (0 Token 净化)
    private val PROGRESS_SPINNER_REGEX = Regex("""(?m)[⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏|/\\-]|[\[#=>\- ]+\d{1,3}%|\b\d{1,2}:\d{2}\b""")

    // 本地里程碑判定规则 (0 Token Local Decision)
    private val COMPLETION_REGEX = Regex(
        """(?i)(?:BUILD SUCCESSFUL|build completed|finished in \d+|done in \d+|process completed with exit code 0|successfully compiled|tests passed|test passed|all \d+ tests passed|commit created|pushed to|git push successful)"""
    )
    private val ERROR_REGEX = Regex(
        """(?i)(?:BUILD FAILED|compilation error|syntaxerror|fatal error|panic:|Traceback \(most recent call last\):|AssertionError|npm ERR!|FAILED \(failures=\d+\)|segmentation fault|exit code [1-9]\d*)"""
    )
    private val CONFIRMATION_BLOCKED_REGEX = Regex(
        """(?i)(?:\[y/N\]|\[Y/n\]|\(y/n\)|\(yes/no\)|\[yes/no\]|Are you sure|Press\s+(?:y|enter|return|any key)\s+to|Type\s+['"]?yes['"]?|Enter\s+(?:your\s+)?(?:choice|selection)|Choose\s+an\s+option|Select\s+(?:an\s+option|one)|Do you want to|Would you like|Allow\s+(?:once|always)|Approve|Waiting for confirmation|password for|请选择|请输入|是否(?:继续|允许|确认|批准|覆盖|执行))"""
    )
    private val MANUAL_INPUT_REGEX = Regex(
        """(?i)(?:\b(?:password|passphrase)\s*(?:for\s+[^:\n]+)?\s*:|\benter\s+(?:your\s+)?(?:password|passphrase|api\s+key|token|secret|verification\s+code)\b|\b(?:api\s+key|access\s+token|verification\s+code)\s*:|请输入.{0,16}(?:密码|密钥|key|token|验证码|代码|内容|路径|名称|手机号|电话号码)|请填写.{0,16}(?:密码|密钥|key|token|验证码|代码|内容))"""
    )
    private val NUMBERED_MENU_REGEX = Regex("""(?m)^\s*(?:[›❯>➜●◉]\s*)?(?:1[.)]|\[1\])\s+.+""")

    fun isWatching(): Boolean = _isWatchingFlow.value

    suspend fun startWatching(
        selector: SessionSelector,
        notifyOnCompletion: Boolean = true,
        notifyOnError: Boolean = true
    ): Pair<Boolean, String> {
        val initial = fetchSnapshot(selector, 60)
        val suppliedId = selector.sessionId?.replace("-", "")?.takeIf { it.isNotBlank() }
        val resolvedId = initial?.sessionId?.replace("-", "")?.takeIf { it.isNotBlank() }
            ?: suppliedId?.takeIf { it.length >= 16 }
            ?: return false to "无法唯一确定监工实例，请指定 session_id 或 session_index。"
        if (suppliedId != null && !resolvedId.startsWith(suppliedId, true)) {
            return false to "session_id 与选中的终端实例不匹配。"
        }
        val boundSelector = selector.copy(sessionId = resolvedId)
        val key = resolvedId.lowercase()
        if (watches.containsKey(key)) return true to "会话 ${resolvedId.takeLast(6)} 已在监工中。"
        val wsName = initial?.workspace?.takeIf { it.isNotBlank() }
            ?: selector.workspaceName ?: selector.query ?: "当前工作区"
        val target = WatchTarget(
            selector = boundSelector,
            workspaceName = wsName,
            agentName = selector.agentName.orEmpty(),
            notifyOnCompletion = notifyOnCompletion,
            notifyOnError = notifyOnError
        )
        val watch = WatchState(target, key)
        watch.lastStatusDescription = "正在观察 ${resolvedId.takeLast(6)}"
        if (watches.putIfAbsent(key, watch) != null) return true to "会话 ${resolvedId.takeLast(6)} 已在监工中。"
        _isWatchingFlow.value = true
        watch.job = scope.launch {
            val startTime = SystemClock.elapsedRealtime()
            val attemptedConfirmHashes = mutableSetOf<String>()
            var pendingConfirmHash = ""
            var pendingConfirmSinceMs = 0L

            Log.i(TAG, "Started watching task in $wsName session=${resolvedId.takeLast(6)} (dynamic adaptive backoff: 3s~25s)")

            while (isActive && watches[key] === watch) {
                if (SystemClock.elapsedRealtime() - startTime > MAX_WATCH_DURATION_MS) {
                    Log.i(TAG, "Watch duration exceeded 20 minutes, auto-disarming to protect battery")
                    JarvisCoordinator.speakWithState("先生，工作区 $wsName（会话 ${resolvedId.takeLast(6)}）已监工超过 20 分钟，自动解除监工状态以节约电量。")
                    break
                }

                watch.checkCounter++
                val snap = fetchSnapshot(target.selector, 60)
                val effectiveWs = snap?.workspace?.takeIf { it.isNotBlank() } ?: wsName
                val effectiveAgent = snap?.agent?.takeIf { it.isNotBlank() } ?: target.agentName
                val rawScreen = snap?.screenTail.orEmpty()
                val spokenTarget = "$effectiveWs（会话 ${resolvedId.takeLast(6)}）"

                if (snap != null && rawScreen.isNotBlank()) {
                    val cleanScreen = sanitizeScreen(rawScreen)
                    val newHash = hashString(cleanScreen)
                    val hashChanged = newHash != watch.lastCleanHash

                    if (hashChanged) {
                        watch.lastCleanHash = newHash
                        watch.currentIntervalMs = MIN_POLL_INTERVAL_MS
                        pendingConfirmHash = ""
                        pendingConfirmSinceMs = 0L

                        val lastLine = cleanScreen.lines().lastOrNull { it.isNotBlank() } ?: ""
                        watch.lastStatusDescription = lastLine.take(60)

                        // 0 Token 本地匹配完成或严重错误里程碑
                        if (target.notifyOnCompletion && COMPLETION_REGEX.containsMatchIn(cleanScreen)) {
                            Log.i(TAG, "Milestone detected: Task completed in $effectiveWs")
                            JarvisCoordinator.speakWithState("先生，$spokenTarget 的任务已顺利完成。")
                            break
                        } else if (target.notifyOnError && ERROR_REGEX.containsMatchIn(cleanScreen)) {
                            Log.i(TAG, "Milestone detected: Task error in $effectiveWs")
                            JarvisCoordinator.speakWithState("先生，$spokenTarget 出现执行错误，请查看。")
                            break
                        }
                    } else {
                        watch.currentIntervalMs = (watch.currentIntervalMs * 1.5).toLong().coerceAtMost(MAX_POLL_INTERVAL_MS)
                    }

                    // 检测是否卡在「等待用户确认 / 选择」且内置 AutoConfirmEngine 未能处理
                    val tailSnippet = cleanScreen.lines().filter { it.isNotBlank() }.takeLast(14).joinToString("\n")
                    val looksLikeConfirmation = snap.pendingHostKey ||
                        snap.needsAction ||
                        CONFIRMATION_BLOCKED_REGEX.containsMatchIn(tailSnippet) ||
                        (NUMBERED_MENU_REGEX.containsMatchIn(tailSnippet) && tailSnippet.contains('?'))

                    if (looksLikeConfirmation && !snap.autoEnterPending && newHash !in attemptedConfirmHashes) {
                        val now = SystemClock.elapsedRealtime()
                        if (pendingConfirmHash != newHash) {
                            // 先留出约 4 秒窗口给 0-Token AutoConfirmEngine 优先处理
                            pendingConfirmHash = newHash
                            pendingConfirmSinceMs = now
                            watch.currentIntervalMs = MIN_POLL_INTERVAL_MS
                        } else if (now - pendingConfirmSinceMs >= 4_000L && !snap.isStreaming) {
                            attemptedConfirmHashes.add(newHash)
                            if (MANUAL_INPUT_REGEX.containsMatchIn(tailSnippet)) {
                                watch.lastStatusDescription = "需要用户输入"
                                AutoConfirmEngine.playStallRingtone()
                                JarvisCoordinator.speakWithState("先生，$spokenTarget 需要您手动输入内容，请您处理一下。")
                            } else if (!autoConfirmEnabled) {
                                watch.lastStatusDescription = "等待用户确认"
                                AutoConfirmEngine.playStallRingtone()
                                JarvisCoordinator.speakWithState("先生，$spokenTarget 卡在确认步骤，请您处理一下。")
                            } else if (watch.llmAssistCounter < MAX_AUTO_LLM_CONFIRMS_PER_WATCH) {
                                watch.llmAssistCounter++
                                watch.lastStatusDescription = "正在请求大模型理解并处理确认…"
                                val outcome = JarvisCoordinator.resolveWatchConfirmationWithModel(
                                    sessionId = snap.sessionId,
                                    workspaceName = effectiveWs,
                                    agentName = effectiveAgent,
                                    screenTail = cleanScreen,
                                    pendingHostKey = snap.pendingHostKey
                                )
                                when (outcome) {
                                    JarvisCoordinator.WatchConfirmOutcome.RESOLVED -> {
                                        watch.lastStatusDescription = "已通过大模型完成确认并继续执行"
                                        watch.currentIntervalMs = MIN_POLL_INTERVAL_MS
                                        pendingConfirmHash = ""
                                    }
                                    JarvisCoordinator.WatchConfirmOutcome.ASKED_USER -> {
                                        watch.lastStatusDescription = "已语音请示用户确认"
                                        AutoConfirmEngine.playStallRingtone()
                                    }
                                    JarvisCoordinator.WatchConfirmOutcome.WAIT -> {
                                        watch.lastStatusDescription = "开发者仍在输出中"
                                    }
                                    JarvisCoordinator.WatchConfirmOutcome.UNAVAILABLE -> {
                                        Log.i(TAG, "Milestone fallback: Confirmation required in $effectiveWs")
                                        AutoConfirmEngine.playStallRingtone()
                                        JarvisCoordinator.speakWithState("先生，$spokenTarget 正在等待确认操作。")
                                    }
                                }
                            } else {
                                AutoConfirmEngine.playStallRingtone()
                                JarvisCoordinator.speakWithState("先生，$spokenTarget 多次需要确认，请亲自查看一下。")
                            }
                        }
                    } else if (snap.autoEnterPending) {
                        // AutoConfirmEngine 正在倒计时处理，保持灵敏心跳等待结果
                        watch.currentIntervalMs = MIN_POLL_INTERVAL_MS
                    }
                } else {
                    watch.currentIntervalMs = (watch.currentIntervalMs * 1.5).toLong().coerceAtMost(MAX_POLL_INTERVAL_MS)
                }

                delay(watch.currentIntervalMs)
            }
            watches.remove(key, watch)
            _isWatchingFlow.value = watches.isNotEmpty()
        }
        watch.job?.invokeOnCompletion {
            watches.remove(key, watch)
            _isWatchingFlow.value = watches.isNotEmpty()
        }

        return true to "已开启对工作区 $wsName（会话 ${resolvedId.takeLast(6)}）的后台低功耗监工。"
    }

    private suspend fun fetchSnapshot(selector: SessionSelector, lines: Int): WatchSessionSnapshot? {
        val handler = JarvisToolRegistry.watchSnapshotHandler
        if (handler != null) {
            val snapshot = handler.invoke(selector, lines) ?: return null
            val expected = selector.sessionId?.replace("-", "")
            if (expected.isNullOrBlank() || snapshot.sessionId.replace("-", "").equals(expected, true)) return snapshot
            Log.w(TAG, "Ignoring monitor snapshot for a different session ID")
            return null
        }
        val legacy = JarvisToolRegistry.readScreenHandler?.invoke(selector, lines) ?: return null
        if (!legacy.first) return null
        return WatchSessionSnapshot(
            sessionId = selector.sessionId.orEmpty(),
            workspace = selector.workspaceName ?: selector.query ?: "",
            agent = selector.agentName.orEmpty(),
            connected = true,
            isStreaming = false,
            needsAction = CONFIRMATION_BLOCKED_REGEX.containsMatchIn(legacy.second),
            autoEnterPending = false,
            pendingHostKey = false,
            screenTail = legacy.second
        )
    }

    fun stopWatching(sessionId: String? = null): Pair<Boolean, String> {
        val targets = if (sessionId.isNullOrBlank()) watches.values.toList()
            else listOfNotNull(watches[sessionId.replace("-", "").lowercase()])
        if (targets.isEmpty()) return true to "当前没有匹配的监工任务。"
        targets.forEach { watch ->
            watches.remove(watch.key, watch)
            watch.job?.cancel()
        }
        _isWatchingFlow.value = watches.isNotEmpty()
        lastStoppedDescription = "监工已停止"
        Log.i(TAG, "Stopped watching ${targets.size} task(s)")
        val msg = targets.joinToString("；") { "已停止 ${it.target.workspaceName}（会话 ${it.key.takeLast(6)}）的监工" }
        return true to if (watches.isEmpty()) "$msg。" else "$msg；还有 ${watches.size} 个实例正在监工。"
    }

    fun resetForAccountSwitch() {
        stopWatching()
        lastStoppedDescription = "待命"
    }

    fun getStatuses(): List<WatchStatusEntry> = watches.values.map { watch ->
        WatchStatusEntry(
            sessionId = watch.key,
            workspace = watch.target.workspaceName,
            agent = watch.target.agentName,
            durationSeconds = (System.currentTimeMillis() - watch.target.startedAt) / 1000L,
            checkCount = watch.checkCounter,
            tokenUsed = watch.llmAssistCounter,
            lastObservedSummary = watch.lastStatusDescription,
            currentPollIntervalMs = watch.currentIntervalMs,
        )
    }.sortedBy { it.workspace.lowercase() }

    fun getStatus(sessionId: String? = null): WatchStatusSnapshot {
        val statuses = getStatuses()
        val selected = if (sessionId.isNullOrBlank()) statuses.firstOrNull()
            else statuses.firstOrNull { it.sessionId.equals(sessionId.replace("-", ""), true) }
        return if (selected != null) WatchStatusSnapshot(
            isWatching = true,
            workspace = selected.workspace,
            agent = selected.agent,
            sessionId = selected.sessionId,
            durationSeconds = selected.durationSeconds,
            checkCount = selected.checkCount,
            tokenUsed = selected.tokenUsed,
            lastObservedSummary = selected.lastObservedSummary,
            currentPollIntervalMs = selected.currentPollIntervalMs,
            sessions = statuses,
        ) else WatchStatusSnapshot(
            isWatching = false,
            lastObservedSummary = lastStoppedDescription,
            sessions = statuses,
        )
    }

    private fun sanitizeScreen(raw: String): String {
        val stripped = ANSI_REGEX.replace(raw, "")
        return PROGRESS_SPINNER_REGEX.replace(stripped, " ").trim()
    }

    private fun hashString(input: String): String = MessageDigest.getInstance("SHA-256")
        .digest(input.toByteArray(Charsets.UTF_8))
        .joinToString("") { "%02x".format(it) }
}
