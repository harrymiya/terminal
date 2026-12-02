package dev.remote.terminal.jarvis.meeting

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.util.UUID

data class MeetingTodo(val task: String, val owner: String = "")

data class MeetingSummary(
    val topics: List<String> = emptyList(),
    val conclusions: List<String> = emptyList(),
    val todos: List<MeetingTodo> = emptyList(),
)

data class MeetingRecord(
    val id: String,
    val title: String,
    val startedAt: Long,
    val endedAt: Long,
    val durationMillis: Long,
    val transcript: String,
    val summary: MeetingSummary? = null,
    val status: String = "complete",
    val titleManuallyEdited: Boolean = false,
)

/** Local meeting persistence. Final transcript segments are appended and synced immediately. */
class MeetingStore(context: Context) {
    private val appContext = context.applicationContext
    private val preferences = context.getSharedPreferences("meeting_records", Context.MODE_PRIVATE)
    private val accountName: String get() = dev.remote.terminal.data.LocalStore(appContext).loadSyncUsername().trim().lowercase(java.util.Locale.ROOT).ifBlank { "local" }
    private val accountKey: String get() = java.security.MessageDigest.getInstance("SHA-256")
        .digest(accountName.toByteArray(Charsets.UTF_8)).joinToString("") { "%02x".format(it) }.take(24)
    private val root: File get() = File(appContext.filesDir, "meeting-records/$accountKey").apply { mkdirs() }
    private fun scoped(key: String) = "account_${accountKey}_$key"

    init {
        if (!preferences.getBoolean("meeting_account_migration_v1", false)) {
            val legacyRoot = File(appContext.filesDir, "meeting-records")
            legacyRoot.listFiles()?.filter { it.isDirectory && File(it, META_FILE).isFile }?.forEach { legacy ->
                val target = File(root, legacy.name)
                if (!target.exists()) legacy.renameTo(target)
            }
            preferences.getString("summary_provider", null)?.let { preferences.edit().putString(scoped("summary_provider"), it).apply() }
            preferences.edit().remove("summary_provider").putBoolean("meeting_account_migration_v1", true).apply()
        }
    }

    fun loadSummaryProvider(): String = preferences.getString(scoped("summary_provider"), "cli")
        ?.takeIf { it == "cli" || it == "deepseek" } ?: "cli"

    fun saveSummaryProvider(provider: String) {
        require(provider == "cli" || provider == "deepseek")
        preferences.edit().putString(scoped("summary_provider"), provider).apply()
    }

    @Synchronized
    fun createMeeting(now: Long = System.currentTimeMillis()): MeetingRecord {
        val id = UUID.randomUUID().toString()
        val directory = directory(id).apply { mkdirs() }
        val record = MeetingRecord(id, "会议 ${titleDate(now)}", now, 0L, 0L, "", status = "recording")
        writeMetadata(directory, record)
        return record
    }

    @Synchronized
    fun appendFinalSegment(id: String, text: String, now: Long = System.currentTimeMillis()): MeetingRecord? {
        val clean = normalize(text)
        if (clean.isBlank()) return loadRecord(id)
        val directory = directory(id)
        if (!directory.exists()) return null
        val transcriptFile = File(directory, TRANSCRIPT_FILE)
        val existing = transcriptFile.takeIf { it.exists() }?.readText(Charsets.UTF_8).orEmpty()
        if (existing.trimEnd().endsWith(clean)) {
            File(directory, PARTIAL_FILE).delete()
            return loadRecord(id)
        }
        FileOutputStream(transcriptFile, true).use { stream ->
            stream.write((clean + "\n").toByteArray(Charsets.UTF_8))
            stream.fd.sync()
        }
        File(directory, PARTIAL_FILE).delete()
        val metadata = readMetadata(directory) ?: return null
        val title = if (metadata.titleManuallyEdited) metadata.title else summarizeTitle(existing + " " + clean, metadata.startedAt)
        val updated = metadata.copy(title = title, transcript = "", endedAt = 0L, status = metadata.status, durationMillis = now - metadata.startedAt)
        writeMetadata(directory, updated)
        return loadRecord(id)
    }

    @Synchronized
    fun savePartialSegment(id: String, text: String): MeetingRecord? {
        val clean = normalize(text)
        val directory = directory(id)
        if (!directory.exists()) return null
        val partial = File(directory, PARTIAL_FILE)
        if (clean.isBlank()) {
            partial.delete()
        } else {
            atomicWrite(partial, clean)
        }
        return loadRecord(id)
    }

    @Synchronized
    fun finishMeeting(id: String, summary: MeetingSummary, suggestedTitle: String, now: Long = System.currentTimeMillis()): MeetingRecord? {
        val directory = directory(id)
        val metadata = readMetadata(directory) ?: return null
        val partial = File(directory, PARTIAL_FILE)
        if (partial.exists()) {
            val text = normalize(partial.readText(Charsets.UTF_8))
            if (text.isNotBlank()) appendFinalSegment(id, text, now)
            partial.delete()
        }
        val latest = readMetadata(directory) ?: metadata
        val updated = latest.copy(
            title = if (latest.titleManuallyEdited) latest.title else normalizeTitle(suggestedTitle).ifBlank { latest.title },
            endedAt = now,
            durationMillis = (now - latest.startedAt).coerceAtLeast(0L),
            summary = summary,
            status = "complete",
        )
        writeMetadata(directory, updated)
        val persisted = loadRecord(id) ?: return null
        check(
            persisted.title == updated.title &&
                persisted.endedAt == updated.endedAt &&
                persisted.summary == updated.summary &&
                persisted.status == updated.status
        ) { "会议纪要写入后校验失败。" }
        return persisted
    }

    @Synchronized
    fun markSummarizing(id: String, endedAt: Long = System.currentTimeMillis()): MeetingRecord? {
        val directory = directory(id)
        val metadata = readMetadata(directory) ?: return null
        writeMetadata(directory, metadata.copy(
            status = "summarizing",
            endedAt = endedAt,
            durationMillis = (endedAt - metadata.startedAt).coerceAtLeast(0L),
        ))
        return loadRecord(id)
    }

    @Synchronized
    fun loadRecords(): List<MeetingRecord> = root.listFiles()
        ?.filter { it.isDirectory && File(it, META_FILE).isFile }
        ?.mapNotNull { loadRecord(it.name) }
        ?.sortedByDescending { it.startedAt }
        .orEmpty()

    @Synchronized
    fun loadRecord(id: String): MeetingRecord? {
        val directory = directory(id)
        val metadata = readMetadata(directory) ?: return null
        val finalText = File(directory, TRANSCRIPT_FILE).takeIf { it.isFile }?.readText(Charsets.UTF_8).orEmpty().trim()
        val partialText = File(directory, PARTIAL_FILE).takeIf { it.isFile }?.readText(Charsets.UTF_8).orEmpty().trim()
        val transcript = listOf(finalText, partialText).filter { it.isNotBlank() }.joinToString("\n")
        return metadata.copy(transcript = transcript)
    }

    @Synchronized
    fun loadActiveMeeting(): MeetingRecord? = loadRecords().firstOrNull { it.status == "recording" || it.status == "summarizing" }

    @Synchronized
    fun rename(id: String, title: String): MeetingRecord? {
        val cleanTitle = normalizeTitle(title)
        require(cleanTitle.isNotBlank()) { "标题不能为空。" }
        val directory = directory(id)
        val metadata = readMetadata(directory) ?: return null
        writeMetadata(directory, metadata.copy(title = cleanTitle, titleManuallyEdited = true))
        return loadRecord(id)
    }

    @Synchronized
    fun delete(id: String): Boolean = directory(id).deleteRecursively()

    fun exportMarkdown(record: MeetingRecord): String = buildString {
        appendLine("# ${record.title}")
        appendLine()
        appendLine("- 开始时间：${formatDateTime(record.startedAt)}")
        appendLine("- 结束时间：${record.endedAt.takeIf { it > 0 }?.let(::formatDateTime) ?: "进行中"}")
        appendLine("- 时长：${formatDuration(record.durationMillis)}")
        appendLine()
        val summary = record.summary
        if (summary != null) {
            appendLine("## 议题")
            summary.topics.forEach { appendLine("- $it") }
            appendLine()
            appendLine("## 结论")
            summary.conclusions.forEach { appendLine("- $it") }
            appendLine()
            appendLine("## 待办事项")
            summary.todos.forEach { todo -> appendLine("- ${todo.task}${todo.owner.takeIf { it.isNotBlank() }?.let { "（负责人：$it）" }.orEmpty()}") }
            appendLine()
        } else {
            appendLine("## 纪要生成状态")
            appendLine(if (record.status == "summarizing") "正在整理会议要点。" else "会议尚未结束。")
            appendLine()
        }
        appendLine("## 完整转写")
        appendLine(record.transcript.ifBlank { "（暂无转写内容）" })
    }

    private fun directory(id: String): File = File(root, id)

    private fun readMetadata(directory: File): MeetingRecord? = runCatching {
        val json = JSONObject(File(directory, META_FILE).readText(Charsets.UTF_8))
        val summaryJson = json.optJSONObject("summary")
        MeetingRecord(
            id = json.getString("id"),
            title = json.optString("title").ifBlank { "会议 ${titleDate(json.optLong("started_at"))}" },
            startedAt = json.optLong("started_at"),
            endedAt = json.optLong("ended_at"),
            durationMillis = json.optLong("duration_ms"),
            transcript = "",
            summary = summaryJson?.let(::parseSummary),
            status = json.optString("status", "complete"),
            titleManuallyEdited = json.optBoolean("title_manually_edited"),
        )
    }.getOrNull()

    private fun writeMetadata(directory: File, record: MeetingRecord) {
        val json = JSONObject()
            .put("id", record.id)
            .put("title", record.title)
            .put("started_at", record.startedAt)
            .put("ended_at", record.endedAt)
            .put("duration_ms", record.durationMillis)
            .put("status", record.status)
            .put("title_manually_edited", record.titleManuallyEdited)
        record.summary?.let { json.put("summary", summaryJson(it)) } ?: json.put("summary", JSONObject.NULL)
        atomicWrite(File(directory, META_FILE), json.toString())
    }

    private fun atomicWrite(file: File, text: String) {
        val temp = File(file.parentFile, "${file.name}.tmp")
        FileOutputStream(temp).use { stream ->
            stream.write(text.toByteArray(Charsets.UTF_8))
            stream.fd.sync()
        }
        if (!temp.renameTo(file)) {
            file.writeText(text, Charsets.UTF_8)
            temp.delete()
        }
    }

    private fun summaryJson(summary: MeetingSummary): JSONObject = JSONObject()
        .put("topics", JSONArray(summary.topics))
        .put("conclusions", JSONArray(summary.conclusions))
        .put("todos", JSONArray().apply {
            summary.todos.forEach { put(JSONObject().put("task", it.task).put("owner", it.owner)) }
        })

    private fun parseSummary(json: JSONObject): MeetingSummary = MeetingSummary(
        topics = json.optJSONArray("topics").toStringList(),
        conclusions = json.optJSONArray("conclusions").toStringList(),
        todos = json.optJSONArray("todos").toObjectList().mapNotNull { todoJson ->
            val task = todoJson.optString("task").trim()
            task.takeIf { it.isNotBlank() }?.let { value -> MeetingTodo(value, todoJson.optString("owner").trim()) }
        },
    )

    private fun JSONArray?.toStringList(): List<String> = this?.let { array ->
        (0 until array.length()).map { array.optString(it).trim() }.filter { it.isNotBlank() }
    }.orEmpty()

    private fun JSONArray?.toObjectList(): List<JSONObject> = this?.let { array ->
        (0 until array.length()).mapNotNull { array.optJSONObject(it) }
    }.orEmpty()

    private fun normalize(value: String): String = value.replace(Regex("\\s+"), " ").trim()
    private fun normalizeTitle(value: String): String = normalize(value).trimEnd('。', '！', '？', '，', '.', '!', '?').take(40)
    private fun summarizeTitle(text: String, startedAt: Long): String {
        val sentence = normalize(text).split(Regex("[。！？!?；;]"))
            .firstOrNull { it.trim().length >= 5 }
            .orEmpty()
        return normalizeTitle(sentence).takeIf { it.isNotBlank() } ?: "会议 ${titleDate(startedAt)}"
    }

    companion object {
        private const val META_FILE = "meeting.json"
        private const val TRANSCRIPT_FILE = "transcript.txt"
        private const val PARTIAL_FILE = "partial.txt"
        private fun titleDate(time: Long) = java.text.SimpleDateFormat("MM月dd日 HH:mm", java.util.Locale.CHINA).format(java.util.Date(time))
        fun formatDateTime(time: Long): String = java.text.SimpleDateFormat("yyyy-MM-dd HH:mm:ss", java.util.Locale.getDefault()).format(java.util.Date(time))
        fun formatDuration(durationMillis: Long): String {
            val seconds = (durationMillis / 1000).coerceAtLeast(0)
            val hours = seconds / 3600
            val minutes = seconds % 3600 / 60
            val rest = seconds % 60
            return if (hours > 0) "%d小时%02d分%02d秒".format(hours, minutes, rest)
            else if (minutes > 0) "%d分%02d秒".format(minutes, rest) else "%d秒".format(rest)
        }
    }
}
