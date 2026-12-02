package dev.remote.terminal.jarvis.intent

/** Local, conservative screening of finalized ASR text before routing or recording a turn. */
internal object TaskSpeechFilter {
    private const val DISCARD_CONFIDENCE = 90
    private val clausePattern = Regex("""[^。！？!?；;\n]+[。！？!?；;\n]*""")
    private val commaBeforeRequest = Regex("""(?<=[，,])\s*(?=(?:(?:不过|但是|然后|另外|对了)\s*)?(?:帮我|请|麻烦|先|接着|继续))""")
    private val filler = Regex("""(?i)^(?:(?:嗯+|呃+|额+|啊+|唔+|uh+|um+|erm+|hmm+)[\s，,、…。！!？?；;]*)+$""")
    private val noiseLabel = Regex("""(?i)^[\[【(（]?\s*(?:杂音|背景噪声|听不清|音乐|掌声|笑声|静音|inaudible|background noise|silence|music)\s*[\]】)）]?$""")
    private val socialChat = Regex(
        """(?i)^(?:(?:我觉得|话说|说起来|反正|哎|诶)\s*[，,]?\s*)?(?:(?:今天|外面|这几天|最近)?(?:的)?天气(?:真|可|还|也|挺|有点|很|特别|实在)?(?:不错|真好|太好|真热|太热|真冷|太冷|挺好|很好|好|热|冷)|(?:今天|最近)?(?:我)?(?:吃了|去吃了|喝了|去买了|去逛了).{1,60}|(?:我就是|我在|他们在)?(?:随便聊聊|闲聊一下|说些有的没的)|(?:the weather is (?:nice|great|lovely|hot|cold)|i had .{1,60} for (?:lunch|dinner)))(?:吧|啊|呀|呢|了|而已)*$"""
    )
    private val instruction = Regex(
        """(?i)^(?:(?:先|然后|另外|不过|但是|对了|只|再|稍后|现在|给我|就|那就)\s*)*(?:请|帮我|麻烦|继续|停止|重来|重试|再来|只要|只需要|改|修|跑|测|查|用|换|开|关|加|删|推|构建|打包|部署|提交|执行|更新|合并|回滚|盯|看|不要|别|不用|先不|以后|下次|记住|记一下|默认|优先|我希望|我想|我需要|我的偏好|不对|错了|不是|确认|同意|允许|取消|可以|好|对|不|run\b|retry\b|check\b|fix\b|use\b|prefer\b|always\b|never\b|confirm\b|cancel\b|yes\b|no\b)"""
    )
    private val embeddedIntent = Regex("""(?:请帮我|帮我|麻烦你|请你|不要|别再|记住|记一下|下次|以后|我的偏好|不对|错了|请确认)""")
    private val taskDetail = Regex("""(?i)(?:单测|测试|工作区|任务|终端|监工|开发者|部署|打包|发布|代码|日志|分支|提交|报错|纠正|偏好|接口|服务器|\b(?:ssh|api|gradle|git|codex|claude|tests?|build|deploy|commit|push)\b)""")
    private val sharedTopics = Regex("""(?i)天气|气温|午饭|午餐|晚饭|晚餐|饮食|背景噪声|杂音|音乐|掌声|笑声|weather|lunch|dinner|music|noise""")

    fun retainInstructions(text: String, taskContext: List<String> = emptyList(), wakeWord: String = ""): String? {
        val original = text.trim()
        if (original.isEmpty()) return null
        val wake = WakeWordMatcher.prefix(wakeWord)
        val parts = original.split(commaBeforeRequest).flatMap { span -> clausePattern.findAll(span).map { it.value }.toList() }
        val kept = parts.filter { part ->
            val clause = part.trim().trimEnd('。', '！', '？', '!', '?', '；', ';')
            val withoutWake = clause.replaceFirst(wake, "")
            val cue = withoutWake.trim().trim(' ', ',', '，', '“', '”', '"')
            // Structural ASR noise is high-confidence. Preserve every ambiguous spoken clause.
            val confidence = when {
                cue.isEmpty() && clause.isNotEmpty() -> 0 // Preserve a direct wake-up.
                cue.none(Char::isLetterOrDigit) || filler.matches(cue) || noiseLabel.matches(cue) -> 100
                socialChat.matches(cue) -> 95
                else -> 0
            }
            val related = instruction.containsMatchIn(cue) || embeddedIntent.containsMatchIn(cue) || taskDetail.containsMatchIn(cue) ||
                taskContext.any { target ->
                    target.isNotBlank() && (target.length >= 2 && cue.contains(target, ignoreCase = true) ||
                        sharedTopics.findAll(cue).any { target.contains(it.value, ignoreCase = true) })
                }
            confidence < DISCARD_CONFIDENCE || related
        }
        if (kept.size == parts.size && kept.isNotEmpty()) return original
        return kept.joinToString("") { it.trim() }.trim().takeIf { it.isNotBlank() }
    }
}
