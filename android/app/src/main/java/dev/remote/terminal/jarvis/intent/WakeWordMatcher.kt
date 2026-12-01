package dev.remote.terminal.jarvis.intent

internal object WakeWordMatcher {
    private const val DEFAULT = "贾维斯"
    private val greetingPrefix = """(?:(?:喂|嘿|嗨|你好|哈喽|请问|呼叫|胡教|胡作|网络|叫一声|叫下|叫)[，,、\s]*)*"""

    fun pattern(word: String): String = when (val configured = word.trim().ifBlank { DEFAULT }) {
        DEFAULT -> """贾维斯|假维斯|家维斯|加维斯|查维斯|佳维斯|甲维斯|嘉维斯|价维斯|架维斯|夏维斯|甲微斯|贾微斯|贾维思|假维思|家维思|贾维|jarvis\b"""
        "老六" -> """老\s*[六陆6]"""
        else -> Regex.escape(configured)
    }

    fun prefix(word: String): Regex =
        Regex("""^$greetingPrefix(?:${pattern(word)})[，,、\s:：]*""", RegexOption.IGNORE_CASE)
}
