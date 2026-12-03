package dev.remote.terminal.jarvis.watcher

internal enum class WorkspaceTaskPhase(val summary: String) {
    OBSERVING("观察中"),
    RUNNING("正在执行"),
    COMPLETED("任务已完成"),
    CONFIRMATION("等待确认"),
    INPUT("等待手动输入"),
    BLOCKED("任务卡住"),
    ERROR("执行报错"),
    DISCONNECTED("终端连接不可用"),
    ENDED("远端终端已结束")
}

internal data class WorkspaceTaskStatus(
    val phase: WorkspaceTaskPhase = WorkspaceTaskPhase.OBSERVING,
    val revision: Long = 0
)

/** Tracks current-turn evidence across terminal redraws and scrolling. */
internal class WorkspaceTaskTracker {
    private var previousLines = emptyList<String>()
    private var evidence = ""
    private var pendingCompletion: String? = null
    var status = WorkspaceTaskStatus()
        private set

    fun beginTask(screen: String) {
        previousLines = contentLines(screenLines(screen))
        pendingCompletion = null
        update(WorkspaceTaskPhase.RUNNING, "")
        // A newly dispatched task is a separate turn even if a previous turn was running.
        status = status.copy(revision = status.revision + 1)
    }

    fun observe(
        screen: String,
        connected: Boolean = true,
        shellSession: Boolean = false,
        connectionStatus: String = "",
        pendingHostKey: Boolean = false,
        autoEnterPending: Boolean = false
    ): WorkspaceTaskStatus {
        if (pendingHostKey) return update(WorkspaceTaskPhase.CONFIRMATION, "host key")
        if (connectionStatus.startsWith("远端终端已结束")) {
            val code = EXIT_STATUS.find(connectionStatus)?.groupValues?.get(1)?.toIntOrNull()
            if (code == null) return update(WorkspaceTaskPhase.ENDED, connectionStatus)
            if (code != 0) return update(WorkspaceTaskPhase.ERROR, connectionStatus)
            if (status.phase == WorkspaceTaskPhase.COMPLETED || status.phase == WorkspaceTaskPhase.ERROR) return status
            return update(if (shellSession) WorkspaceTaskPhase.COMPLETED else WorkspaceTaskPhase.ENDED, connectionStatus)
        }
        if (!connected) {
            if (connectionStatus == "等待连接" || connectionStatus.startsWith("正在连接")) return status
            return update(WorkspaceTaskPhase.DISCONNECTED, "")
        }

        val lines = screenLines(screen)
        val tail = lines.takeLast(14)
        val last = tail.lastOrNull().orEmpty()
        val shellReady = SHELL_PROMPT.matches(last)
        val agentReady = tail.takeLast(5).any(AGENT_PROMPT::matches)
        val busy = tail.takeLast(5).any(BUSY::containsMatchIn)
        val content = contentLines(lines)
        val activeTail = tail.drop(tail.indexOfLast { SHELL_PROMPT.matches(it) || AGENT_PROMPT.matches(it) } + 1)
        val input = activeTail.takeLast(4).lastOrNull(INPUT_PROMPT::containsMatchIn)
        val menu = activeTail.any(MENU_CURSOR::containsMatchIn) &&
            activeTail.any { it.endsWith('?') || it.endsWith('？') || APPROVAL.containsMatchIn(it) }
        val approval = activeTail.takeLast(4).lastOrNull(APPROVAL::containsMatchIn)
        if (!busy && input != null) {
            pendingCompletion = null
            previousLines = content
            return update(WorkspaceTaskPhase.INPUT, input)
        }
        if (autoEnterPending || !busy && (menu || approval != null)) {
            pendingCompletion = null
            previousLines = content
            return update(WorkspaceTaskPhase.CONFIRMATION, approval ?: if (menu) "choice menu" else "auto enter")
        }

        val fresh = newLines(content)
        val blocked = fresh.lastOrNull()?.takeIf(BLOCKED::containsMatchIn)
        if (blocked != null && busy) return update(WorkspaceTaskPhase.BLOCKED, blocked)
        if (!busy) {
            previousLines = content
            val agentTurnEnded = fresh.any(TURN_END::matches)
            val terminalEvidence = fresh.lastOrNull { line ->
                ERROR.containsMatchIn(line) || BLOCKED.containsMatchIn(line) ||
                    STANDALONE_COMPLETION.matches(line) ||
                    ((shellReady || agentReady || agentTurnEnded) && COMPLETION.containsMatchIn(line))
            }
            if (terminalEvidence != null) {
                pendingCompletion = null
                val phase = when {
                    ERROR.containsMatchIn(terminalEvidence) -> WorkspaceTaskPhase.ERROR
                    BLOCKED.containsMatchIn(terminalEvidence) -> WorkspaceTaskPhase.BLOCKED
                    else -> WorkspaceTaskPhase.COMPLETED
                }
                return update(phase, terminalEvidence)
            }
            if (fresh.isNotEmpty()) {
                pendingCompletion = fresh.lastOrNull { COMPLETION.containsMatchIn(it) || SHELL_SUCCESS.containsMatchIn(it) }
            }
            val completion = pendingCompletion?.takeIf { it in tail }
            if (completion != null && (shellReady || agentReady && COMPLETION.containsMatchIn(completion))) {
                pendingCompletion = null
                return update(WorkspaceTaskPhase.COMPLETED, completion)
            }
        }

        if (busy) {
            pendingCompletion = null
            // Keep the last settled baseline so a failure still visible when the turn ends can be reported.
            return if (status.phase == WorkspaceTaskPhase.BLOCKED && blocked != null) status
                else update(WorkspaceTaskPhase.RUNNING, "")
        }
        if (fresh.isNotEmpty()) return update(WorkspaceTaskPhase.RUNNING, "")
        if (status.phase in setOf(WorkspaceTaskPhase.CONFIRMATION, WorkspaceTaskPhase.INPUT, WorkspaceTaskPhase.DISCONNECTED)) {
            return update(WorkspaceTaskPhase.OBSERVING, "")
        }
        return status
    }

    private fun newLines(lines: List<String>): List<String> {
        if (previousLines == lines) return emptyList()
        val old = previousLines
        // Use the newest overlapping content, then ignore older lines brought back by a redraw.
        val overlap = (minOf(old.size, lines.size) downTo 1).firstOrNull {
            old.takeLast(it) == lines.take(it)
        }
        return if (overlap != null) lines.drop(overlap) else lines.filterNot { it in old }
    }

    private fun update(phase: WorkspaceTaskPhase, signal: String): WorkspaceTaskStatus {
        if (status.phase != phase || evidence != signal) {
            evidence = signal
            status = WorkspaceTaskStatus(phase, status.revision + 1)
        }
        return status
    }

    private fun contentLines(lines: List<String>) = lines.filterNot {
        SHELL_PROMPT.matches(it) || AGENT_PROMPT.matches(it) || BUSY.containsMatchIn(it)
    }

    private fun screenLines(screen: String) = ANSI.replace(screen, "").lineSequence()
        .map { it.trim().trim('│', '┃', '║', '─', '━', '═', '╭', '╮', '╰', '╯', ' ') }
        .map { it.replace(SPINNER, "").removePrefix("• ").removePrefix("● ").trim() }
        .filter { it.isNotBlank() }
        .toList()

    companion object {
        private val ANSI = Regex("""\x1B\[[0-?]*[ -/]*[@-~]""")
        private val SPINNER = Regex("""[⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏]""")
        private val EXIT_STATUS = Regex("""退出码 (\d+)""")
        private val SHELL_PROMPT = Regex("""^(?:(?:\([^)]*\)\s+)?[\w.@:/~\[\]()-]+(?:\s+[\w./~\[\]()-]+)*\s*)?[\$#%]$""")
        private val AGENT_PROMPT = Regex("""^[›❯>](?:\s*(?:Ask|Type|Send|Message|Use|输入|提问|Implement|Explain|Find|Write|Run|Refactor|Fix)\b.*)?$""", RegexOption.IGNORE_CASE)
        private val BUSY = Regex("""(?i)\b(?:esc(?:ape)? to (?:interrupt|stop)|ctrl\+c to (?:interrupt|stop))\b|^(?:working|thinking|running|处理中|思考中)(?:\.{1,3}|…|\s*\()""")
        private val MENU_CURSOR = Regex("""^[›❯>]\s*(?:\d+[.)]|(?:yes|no|allow|deny)\b)""", RegexOption.IGNORE_CASE)
        private val APPROVAL = Regex("""(?i)\[(?:y/n|y/yes|yes/no)\]|\((?:y/n|yes/no)\)|^(?:are you sure|do you (?:want|approve)|would you like to|allow .+\?|press\s+(?:y|enter|return|any key)\s+to\s+(?:continue|confirm|proceed)|waiting for (?:your )?(?:confirmation|approval)|请选择|是否(?:继续|允许|确认|批准|覆盖|执行)|等待(?:用户)?(?:确认|审批))""")
        private val INPUT_PROMPT = Regex("""(?i)^(?:.*\b(?:password|passphrase)\s*(?:for\s+[^:]+)?\s*:\s*$|(?:enter|provide)\s+(?:your\s+)?(?:password|passphrase|api\s+key|token|secret|verification\s+code|input)\b|请输入|请填写|waiting for (?:user )?input)""")
        private val ERROR = Regex("""(?i)^(?:BUILD FAILED|fatal:|fatal error\b|error(?:\s*[:\[]|\s+[A-Z]+\d+:)|(?:syntax|assertion|type|reference)error\b|exception in thread\b|Traceback \(most recent call last\):|panic:|npm ERR!|npm error\b|segmentation fault|permission denied|任务失败|执行失败|发生错误|编译失败)|\b(?:exited with (?:code|status)|exit (?:code|status))\s*[:=]?\s*[1-9]\d*\b""")
        private val BLOCKED = Regex("""(?i)^(?:blocked\b|task blocked\b|waiting for (?:network|connection|credentials|authentication)|retrying in\b|reconnecting\b|(?:connection|request) timed out\b|任务卡住|任务受阻|等待(?:网络|连接|凭据|认证)|正在重试|连接超时|请求超时)""")
        private val TURN_END = Regex("""(?i)^(?:worked|ran|crunched|baked|cooked|simmered|churned|sautéed) for \d[\dhms .]+$""")
        private val COMPLETION = Regex("""(?i)^(?:(?:the )?(?:task|work|implementation|changes|fix) (?:is |are |has been )?(?:complete[d]?|finished|done)\b|(?:completed|implemented|fixed) (?:the )?(?:task|implementation|requested changes|issue|bug)\b|各项任务已完成|(?:任务|工作|需求)(?:已|全部)?完成|已(?:全部)?(?:完成(?:本次|任务|修改|修复|实现|更新|改动|提交)|修复|实现|解决|提交并推送))""")
        private val STANDALONE_COMPLETION = Regex("""(?i)^(?:(?:the )?task (?:is |has been )?completed(?: successfully)?|(?:本次)?任务(?:已|全部)?完成)[.!。！]?$""")
        private val SHELL_SUCCESS = Regex("""(?i)^(?:BUILD SUCCESSFUL\b|all \d+ tests passed\b|process completed with exit code 0\b)""")
    }
}
