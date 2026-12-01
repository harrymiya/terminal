package dev.remote.terminal.jarvis.watcher

import android.os.SystemClock
import android.util.Log
import dev.remote.terminal.jarvis.mcp.JarvisToolRegistry
import dev.remote.terminal.jarvis.mcp.SessionSelector
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.util.concurrent.ConcurrentHashMap

internal data class WatchStatusEntry(
    val sessionId: String,
    val workspace: String,
    val agent: String,
    val durationSeconds: Long,
    val checkCount: Int,
    val lastObservedSummary: String,
    val currentPollIntervalMs: Long,
    val isWatching: Boolean
)

internal object JarvisWatchOverseer {
    private const val TAG = "JarvisWatchOverseer"
    private const val MIN_POLL_INTERVAL_MS = 3_000L
    private const val MAX_POLL_INTERVAL_MS = 25_000L
    private const val AUTO_CONFIRM_GRACE_MS = 4_000L

    private val scope = CoroutineScope(Dispatchers.Main.immediate + SupervisorJob())
    private class Watch(
        val sessionId: String,
        val workspace: String,
        val agent: String,
        val startedAt: Long = SystemClock.elapsedRealtime()
    ) {
        val wake = Channel<Unit>(Channel.CONFLATED)
        var job: Job? = null
        var checks = 0
        var interval = MIN_POLL_INTERVAL_MS
        var summary = "正在观察"

        fun status(active: Boolean) = WatchStatusEntry(
            sessionId, workspace, agent, (SystemClock.elapsedRealtime() - startedAt) / 1_000,
            checks, summary, interval, active
        )
    }

    private val watches = ConcurrentHashMap<String, Watch>()
    private val finished = LinkedHashMap<String, WatchStatusEntry>()

    private fun key(sessionId: String) = sessionId.replace("-", "").lowercase()

    fun isWatching(sessionId: String) = watches.containsKey(key(sessionId))

    fun onSessionChanged(sessionId: String) {
        watches[key(sessionId)]?.wake?.trySend(Unit)
    }

    suspend fun startWatching(
        selector: SessionSelector,
        notifyOnCompletion: Boolean = true,
        notifyOnError: Boolean = true,
        afterRevision: Long? = null
    ): Pair<Boolean, String> = withContext(Dispatchers.Main.immediate) {
        val handler = JarvisToolRegistry.watchSnapshotHandler
            ?: return@withContext false to "终端监工尚未就绪。"
        val initial = handler(selector, true)
            ?: return@withContext false to "未找到要监工的终端，请指定会话 ID。"
        if (initial.terminalEnded && afterRevision == null) {
            return@withContext false to "终端已结束，请选择正在运行的会话。"
        }
        val id = key(initial.sessionId)
        if (selector.sessionId != null && !id.startsWith(key(selector.sessionId))) {
            return@withContext false to "会话 ID 与终端实例不匹配。"
        }
        if (watches.containsKey(id)) return@withContext true to "会话 ${id.takeLast(6)} 已在监工。"
        val watch = Watch(id, initial.workspace, initial.agent)
        watches[id] = watch
        finished.remove(id)
        val bound = SessionSelector(sessionId = id)
        val historicalCompletion = afterRevision ?: initial.taskStatus.revision
        watch.job = scope.launch {
            var lastStatus: WorkspaceTaskStatus? = null
            var lastAlert: WorkspaceTaskStatus? = null
            var missingSamples = 0
            var pendingSince = 0L
            try {
                while (watches[id] === watch) {
                    watch.checks++
                    val snapshot = try {
                        handler(bound, false)?.takeIf { key(it.sessionId) == id }
                    } catch (cancelled: CancellationException) {
                        throw cancelled
                    } catch (error: Exception) {
                        Log.w(TAG, "Could not read watched session", error)
                        null
                    }
                    missingSamples = if (snapshot == null) missingSamples + 1 else 0
                    val current = snapshot?.taskStatus ?: if (missingSamples >= 2) {
                        WorkspaceTaskStatus(WorkspaceTaskPhase.DISCONNECTED, -1)
                    } else {
                        WorkspaceTaskStatus()
                    }
                    val changed = current != lastStatus
                    if (changed) {
                        watch.interval = MIN_POLL_INTERVAL_MS
                        pendingSince = SystemClock.elapsedRealtime()
                        if (lastStatus?.phase != current.phase) lastAlert = null
                    } else {
                        watch.interval = (watch.interval * 1.5).toLong().coerceAtMost(MAX_POLL_INTERVAL_MS)
                    }
                    lastStatus = current
                    val phase = current.phase
                    val isConfirmation = phase == WorkspaceTaskPhase.CONFIRMATION && snapshot?.pendingHostKey != true
                    val autoConfirmPending = isConfirmation && snapshot?.autoEnterPending == true
                    val waitingForLocalConfirmation = autoConfirmPending || (isConfirmation &&
                        SystemClock.elapsedRealtime() - pendingSince < AUTO_CONFIRM_GRACE_MS)
                    watch.summary = when {
                        autoConfirmPending -> "自动确认倒计时"
                        phase == WorkspaceTaskPhase.COMPLETED && current.revision == historicalCompletion -> "等待新的任务输出"
                        else -> phase.summary
                    }
                    when (phase) {
                        WorkspaceTaskPhase.COMPLETED -> if (current.revision != historicalCompletion) {
                            if (notifyOnCompletion) WatchNotifications.report(id, watch.workspace, phase)
                            break
                        }
                        WorkspaceTaskPhase.ENDED -> {
                            WatchNotifications.report(id, watch.workspace, phase)
                            break
                        }
                        WorkspaceTaskPhase.ERROR, WorkspaceTaskPhase.BLOCKED, WorkspaceTaskPhase.DISCONNECTED,
                        WorkspaceTaskPhase.CONFIRMATION, WorkspaceTaskPhase.INPUT -> {
                            val sameAlert = lastAlert == current || lastAlert?.phase == phase &&
                                (phase == WorkspaceTaskPhase.BLOCKED || phase == WorkspaceTaskPhase.DISCONNECTED)
                            if (!waitingForLocalConfirmation && !sameAlert &&
                                (phase != WorkspaceTaskPhase.ERROR || notifyOnError)) {
                                WatchNotifications.report(id, watch.workspace, phase)
                                lastAlert = current
                            }
                            // An exited terminal cannot recover by itself; live errors remain under watch.
                            if (snapshot?.terminalEnded == true) break
                        }
                        WorkspaceTaskPhase.OBSERVING, WorkspaceTaskPhase.RUNNING -> Unit
                    }
                    if (waitingForLocalConfirmation || missingSamples == 1) watch.interval = MIN_POLL_INTERVAL_MS
                    withTimeoutOrNull(watch.interval) { watch.wake.receive() }
                }
            } finally {
                if (watches.remove(id, watch)) remember(watch)
            }
        }
        true to "已开始监工 ${watch.workspace}（会话 ${id.takeLast(6)}）。"
    }

    private fun remember(watch: Watch) {
        finished[watch.sessionId] = watch.status(false)
        if (finished.size > 32) finished.remove(finished.keys.first())
    }

    fun stopWatching(sessionId: String? = null): Pair<Boolean, String> {
        val targets = if (sessionId.isNullOrBlank()) watches.values.toList() else listOfNotNull(watches[key(sessionId)])
        targets.forEach {
            watches.remove(it.sessionId, it)
            it.summary = "监工已停止"
            remember(it)
            it.job?.cancel()
        }
        return true to if (targets.isEmpty()) "当前没有匹配的监工任务。" else "已停止 ${targets.size} 个会话的监工。"
    }

    fun onSessionClosed(sessionId: String) {
        val watch = watches.remove(key(sessionId)) ?: return
        watch.summary = "会话已关闭"
        remember(watch)
        watch.job?.cancel()
        WatchNotifications.report(watch.sessionId, watch.workspace, WorkspaceTaskPhase.ENDED)
    }

    fun resetForAccountSwitch() {
        stopWatching()
        finished.clear()
        WatchNotifications.reset()
    }

    fun getStatuses(): List<WatchStatusEntry> = watches.values.map { it.status(true) }.sortedBy { it.workspace }

    fun getStatus(sessionId: String?): WatchStatusEntry? {
        if (!sessionId.isNullOrBlank()) {
            val id = key(sessionId)
            return watches[id]?.status(true) ?: finished[id]
        }
        return getStatuses().firstOrNull() ?: finished.values.lastOrNull()
    }
}
