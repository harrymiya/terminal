package dev.remote.terminal.jarvis.search

import dev.remote.terminal.jarvis.memory.JarvisVectorEmbedder
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URI
import java.net.URL
import java.net.URLEncoder
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap

data class WebSearchItem(
    val title: String,
    val url: String,
    val snippet: String
)

/**
 * 低 Token 消耗的互联网检索与网页精准摘要客户端 (Jarvis Web Search Client)。
 *
 * 控 Token 与高效率设计：
 * 1. 零第三方付费 Key 依赖：通用网页检索合并 Bing 与 DuckDuckGo，金融查询优先尝试 Yahoo Finance；
 * 2. 端侧本地降噪裁剪：HTML 标签、脚本、导航栏全在端侧毫秒级剥离，永不向大模型投喂原始网页；
 * 3. 严格 Token 上限控制：搜索仅返回 Top 5 高相关精简摘要（总计 <= 1,400 字符 / ~450 Token）；
 * 4. 网页正文向量重排提取：抓取指定 URL 时基于端侧向量余弦相似度只保留与问题最匹配的 Top 4 段落（<= 1,500 字符）；
 * 5. 10 分钟内存结果缓存：重复或追问检索 0 网络开销、0 额外等待。
 */
object JarvisWebSearchClient {

    private const val USER_AGENT =
        "Mozilla/5.0 (Linux; Android 14; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36"
    private const val CACHE_TTL_MS = 10 * 60 * 1_000L
    private const val MAX_CACHE_ENTRIES = 32
    private const val MAX_SEARCH_OUTPUT_CHARS = 1_400
    private const val MAX_PAGE_READ_BYTES = 220 * 1024
    private const val MAX_FETCH_OUTPUT_CHARS = 1_500
    private const val MIN_RELEVANCE_SCORE = 1

    private data class CachedEntry(val text: String, val savedAt: Long)

    private val searchCache = ConcurrentHashMap<String, CachedEntry>()

    suspend fun search(query: String, maxResults: Int = 5): Result<String> = withContext(Dispatchers.IO) {
        val cleanQuery = query.trim().take(240)
        if (cleanQuery.isBlank()) {
            return@withContext Result.failure(IllegalArgumentException("检索关键词不能为空"))
        }

        val cacheKey = cleanQuery.lowercase(Locale.ROOT) + ":" + maxResults.coerceIn(1, 5)
        val cacheTtl = if (isFinanceQuery(cleanQuery) && isFreshnessQuery(cleanQuery)) 30_000L else CACHE_TTL_MS
        val cached = searchCache[cacheKey]
        if (cached != null && System.currentTimeMillis() - cached.savedAt < cacheTtl) {
            return@withContext Result.success(cached.text)
        }

        val limit = maxResults.coerceIn(1, 5)
        val financeIntent = isFinanceQuery(cleanQuery)
        val queryVariants = buildSearchQueries(cleanQuery)
        val candidates = mutableListOf<WebSearchItem>()

        // Prefer structured quote data for stock/market questions. The Yahoo Finance
        // search endpoint is keyless; its timestamp is included to make freshness visible.
        if (financeIntent) {
            candidates += runCatching { searchYahooFinance(cleanQuery) }.getOrDefault(emptyList())
        }
        for ((index, variant) in queryVariants.withIndex()) {
            candidates += runCatching { searchBing(variant, limit + 2) }.getOrDefault(emptyList())
            // DDG is an independent source. Run it for the original query and as a
            // fallback when Bing's original-query results are sparse.
            if (index == 0 || candidates.size < limit || isDisclosureQuery(cleanQuery)) {
                candidates += runCatching { searchDuckDuckGo(variant, limit + 2) }.getOrDefault(emptyList())
            }
        }
        var items = rankAndFilter(cleanQuery, candidates, financeIntent).take(limit)
        if (items.isEmpty() && !isFreshnessQuery(cleanQuery)) {
            items = runCatching { searchWikipedia(cleanQuery) }.getOrDefault(emptyList())
                .filter { relevanceScore(cleanQuery, it) >= MIN_RELEVANCE_SCORE }
        }

        if (items.isEmpty()) {
            return@withContext Result.failure(IllegalStateException("未能从互联网获取到与“$cleanQuery”相关的有效结果。"))
        }

        val formatted = formatCompactSearchResults(cleanQuery, items)
        if (searchCache.size >= MAX_CACHE_ENTRIES) {
            val oldest = searchCache.entries.minByOrNull { it.value.savedAt }?.key
            if (oldest != null) searchCache.remove(oldest)
        }
        searchCache[cacheKey] = CachedEntry(formatted, System.currentTimeMillis())
        Result.success(formatted)
    }

    private fun isFinanceQuery(query: String): Boolean = Regex(
        "(?i)(股票|股价|现价|行情|证券|市值|涨跌|涨停|跌停|\\b(?:stock|ticker|shares?|quote|price|equity|market cap)\\b)"
    ).containsMatchIn(query)

    private fun isFreshnessQuery(query: String): Boolean = Regex(
        "(?i)(最新|今天|今日|实时|当前|刚刚|公告|财报|新闻|\\b(latest|today|current|live|real.?time|announcement|filing|news)\\b)"
    ).containsMatchIn(query)

    private fun isDisclosureQuery(query: String): Boolean = Regex(
        "(?i)(公告|财报|披露|定期报告|投资者关系|\\b(filing|announcement|earnings|investor relations)\\b)"
    ).containsMatchIn(query)

    private fun buildSearchQueries(query: String): List<String> {
        val variants = linkedSetOf(query)
        if (isDisclosureQuery(query)) {
            variants += "$query site:cninfo.com.cn"
            variants += "$query site:sse.com.cn OR site:szse.cn"
        } else if (isFinanceQuery(query)) {
            if (isFreshnessQuery(query)) {
                variants += "$query 最新公告 官方"
            }
        }
        return variants.take(3)
    }

    private fun searchYahooFinance(query: String): List<WebSearchItem> {
        val encoded = URLEncoder.encode(query, "UTF-8")
        val body = httpGetText("https://query1.finance.yahoo.com/v1/finance/search?q=$encoded&quotesCount=5&newsCount=0", 96 * 1024)
        val quotes = JSONObject(body).optJSONArray("quotes") ?: return emptyList()
        return (0 until quotes.length()).mapNotNull { index ->
            val quote = quotes.optJSONObject(index) ?: return@mapNotNull null
            val symbol = quote.optString("symbol").trim()
            val name = quote.optString("longname").ifBlank { quote.optString("shortname") }.trim()
            if (symbol.isBlank() || name.isBlank()) return@mapNotNull null
            val exchange = quote.optString("exchDisp").ifBlank { quote.optString("exchange") }
            val chartUrl = "https://query1.finance.yahoo.com/v8/finance/chart/${URLEncoder.encode(symbol, "UTF-8")}?interval=1m&range=1d"
            val quoteText = if (index == 0) runCatching { fetchYahooQuote(chartUrl) }.getOrNull() else null
            val summary = buildString {
                append("代码 $symbol")
                if (exchange.isNotBlank()) append(" · $exchange")
                if (quoteText != null) append(" · $quoteText")
            }
            WebSearchItem("$name ($symbol)", "https://finance.yahoo.com/quote/${URLEncoder.encode(symbol, "UTF-8")}/", summary)
        }
    }

    private fun fetchYahooQuote(chartUrl: String): String? {
        val root = JSONObject(httpGetText(chartUrl, 64 * 1024))
            .optJSONObject("chart")?.optJSONArray("result")?.optJSONObject(0) ?: return null
        val meta = root.optJSONObject("meta") ?: return null
        val price = meta.optDouble("regularMarketPrice", Double.NaN)
        if (!price.isFinite()) return null
        val currency = meta.optString("currency").takeIf { it.isNotBlank() }.orEmpty()
        val timestamp = meta.optLong("regularMarketTime", 0L)
        val time = if (timestamp > 0) java.text.SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.ROOT)
            .format(java.util.Date(timestamp * 1000L)) else ""
        val changePercent = meta.optDouble("regularMarketChangePercent", Double.NaN)
        return buildString {
            append("最新价 ").append(price).append(if (currency.isNotBlank()) " $currency" else "")
            if (changePercent.isFinite()) append("，涨跌 ").append(String.format(Locale.ROOT, "%.2f%%", changePercent))
            if (time.isNotBlank()) append("，行情时间 ").append(time)
            append("（Yahoo Finance）")
        }
    }

    private fun rankAndFilter(query: String, candidates: List<WebSearchItem>, financeIntent: Boolean): List<WebSearchItem> {
        val seen = mutableSetOf<String>()
        return candidates.mapNotNull { item ->
            val normalizedUrl = normalizeUrl(item.url)
            if (normalizedUrl.isBlank() || isBlockedResult(item)) return@mapNotNull null
            val key = normalizedUrl.ifBlank { item.title.lowercase(Locale.ROOT).replace(Regex("\\s+"), " ") }
            if (!seen.add(key)) return@mapNotNull null
            val relevance = relevanceScore(query, item)
            val termCount = searchTerms(query).size
            val minimumScore = when {
                termCount <= 1 -> MIN_RELEVANCE_SCORE
                termCount <= 3 -> 2
                else -> 3
            }
            if (relevance < minimumScore) return@mapNotNull null
            val score = relevance + sourceQuality(item.url) +
                if (financeIntent && item.url.contains("finance.yahoo.com")) 3 else 0
            item to score
        }.sortedWith(compareByDescending<Pair<WebSearchItem, Int>> { it.second }
            .thenByDescending { sourceQuality(it.first.url) })
            .map { it.first }
    }

    private fun relevanceScore(query: String, item: WebSearchItem): Int {
        val terms = searchTerms(query)
        if (terms.isEmpty()) return 0
        val title = item.title.lowercase(Locale.ROOT)
        val body = (item.snippet + " " + item.url).lowercase(Locale.ROOT)
        val matched = terms.count { term -> title.contains(term) || body.contains(term) }
        val titleMatches = terms.count { title.contains(it) }
        val phrase = query.lowercase(Locale.ROOT).trim().takeIf { it.length >= 3 }?.let { title.contains(it) || body.contains(it) } == true
        return matched + titleMatches * 2 + if (phrase) 3 else 0
    }

    private fun searchTerms(query: String): List<String> {
        val terms = linkedSetOf<String>()
        Regex("""[a-zA-Z0-9.\x24_-]{2,}|[\u4e00-\u9fff]{2,}""").findAll(query.lowercase(Locale.ROOT)).forEach { match ->
            val word = match.value
            if (word.length <= 6 || word.first().code < 0x4e00) terms += word
            else word.windowed(2).forEach { terms += it }
        }
        return terms.filterNot { it in setOf("最新", "今天", "今日", "实时", "当前", "查询", "帮我", "一下", "股票", "股价", "行情", "公告") }
    }

    private fun normalizeUrl(rawUrl: String): String = runCatching {
        val uri = URI(rawUrl.trim())
        val host = uri.host?.lowercase(Locale.ROOT)?.removePrefix("www.") ?: return@runCatching ""
        val path = uri.path.orEmpty().trimEnd('/').ifBlank { "/" }
        "https://$host$path"
    }.getOrDefault("")

    private fun isBlockedResult(item: WebSearchItem): Boolean {
        val host = runCatching { URI(item.url).host?.lowercase(Locale.ROOT).orEmpty() }.getOrDefault("")
        val text = "${item.title} ${item.snippet} $host".lowercase(Locale.ROOT)
        return host.isBlank() ||
            listOf("huangli", "almanac", "calendar", "dictionary", "zidian", "baike", "排行榜", "黄历", "词典", "字典")
                .any { text.contains(it) }
    }

    private fun sourceQuality(url: String): Int {
        val host = runCatching { URI(url).host?.lowercase(Locale.ROOT).orEmpty() }.getOrDefault("")
        return when {
            host.endsWith("cninfo.com.cn") || host.endsWith("sse.com.cn") || host.endsWith("szse.cn") || host.endsWith("sec.gov") -> 4
            host.endsWith("finance.yahoo.com") || host.endsWith("reuters.com") || host.endsWith("bloomberg.com") -> 3
            host.endsWith(".gov.cn") || host.endsWith("gov.cn") -> 2
            else -> 0
        }
    }

    private fun unwrapSearchUrl(rawUrl: String): String = runCatching {
        val uri = URI(if (rawUrl.startsWith("//")) "https:$rawUrl" else rawUrl)
        if (uri.host?.endsWith("duckduckgo.com") != true) return@runCatching uri.toASCIIString()
        val target = uri.rawQuery.orEmpty().split('&').firstNotNullOfOrNull { part ->
            val keyValue = part.split('=', limit = 2)
            if (keyValue.firstOrNull() == "uddg") keyValue.getOrNull(1) else null
        } ?: return@runCatching uri.toASCIIString()
        java.net.URLDecoder.decode(target, "UTF-8")
    }.getOrDefault(rawUrl)

    suspend fun fetchRelevantPassages(rawUrl: String, query: String = ""): Result<String> = withContext(Dispatchers.IO) {
        val uri = runCatching { URI(rawUrl.trim()) }.getOrNull()
        if (uri == null || (uri.scheme != "https" && uri.scheme != "http") || uri.host.isNullOrBlank()) {
            return@withContext Result.failure(IllegalArgumentException("无效的网页链接：$rawUrl"))
        }
        val html = runCatching { httpGetText(uri.toASCIIString(), MAX_PAGE_READ_BYTES) }
            .getOrElse { return@withContext Result.failure(it) }

        val cleanText = stripHtmlToCleanParagraphs(html)
        if (cleanText.isEmpty()) {
            return@withContext Result.failure(IllegalStateException("网页正文为空或受保护无法提取。"))
        }

        val selected = if (query.isBlank()) {
            cleanText.take(4)
        } else {
            val qVec = JarvisVectorEmbedder.embed(query)
            cleanText.map { para ->
                val pVec = JarvisVectorEmbedder.embed(para)
                val sim = JarvisVectorEmbedder.cosineSimilarity(qVec, pVec)
                para to sim
            }.sortedByDescending { it.second }.take(4).map { it.first }
        }

        val compact = buildString {
            appendLine("网页核心摘录（${uri.host}）：")
            for (para in selected) {
                val line = "- ${para.take(360)}\n"
                if (length + line.length > MAX_FETCH_OUTPUT_CHARS) break
                append(line)
            }
        }.trim()

        Result.success(compact)
    }

    private fun searchBing(query: String, limit: Int): List<WebSearchItem> {
        val encoded = URLEncoder.encode(query, "UTF-8")
        val html = httpGetText("https://cn.bing.com/search?q=$encoded&ensearch=0", MAX_PAGE_READ_BYTES)
        val algoRegex = Regex("""<li class="b_algo"[^>]*>(.*?)</li>""", setOf(RegexOption.DOT_MATCHES_ALL, RegexOption.IGNORE_CASE))
        val h2Regex = Regex("""<h2[^>]*>(.*?)</h2>""", setOf(RegexOption.DOT_MATCHES_ALL, RegexOption.IGNORE_CASE))
        val hrefRegex = Regex("""href="(https?://[^"]+)"""", RegexOption.IGNORE_CASE)
        val pRegex = Regex("""<p[^>]*>(.*?)</p>""", setOf(RegexOption.DOT_MATCHES_ALL, RegexOption.IGNORE_CASE))

        val results = mutableListOf<WebSearchItem>()
        for (match in algoRegex.findAll(html)) {
            val block = match.groupValues[1]
            val h2 = h2Regex.find(block)?.groupValues?.get(1).orEmpty()
            val title = cleanHtmlText(h2).take(80)
            val url = decodeHtmlEntities(hrefRegex.find(h2)?.groupValues?.get(1).orEmpty())
            val snippetRaw = pRegex.find(block)?.groupValues?.get(1).orEmpty()
            val snippet = cleanHtmlText(snippetRaw).take(180)
            if (title.isNotBlank() && snippet.isNotBlank() && url.startsWith("http")) {
                results.add(WebSearchItem(title, url, snippet))
                if (results.size >= limit) break
            }
        }
        return results
    }

    private fun searchDuckDuckGo(query: String, limit: Int): List<WebSearchItem> {
        val encoded = URLEncoder.encode(query, "UTF-8")
        val html = httpGetText("https://html.duckduckgo.com/html/?q=$encoded", MAX_PAGE_READ_BYTES)
        val linkRegex = Regex("""<a[^>]*class="result__a"[^>]*href="([^"]+)"[^>]*>(.*?)</a>""", setOf(RegexOption.DOT_MATCHES_ALL, RegexOption.IGNORE_CASE))
        val snippetRegex = Regex("""<a[^>]*class="result__snippet"[^>]*>(.*?)</a>""", setOf(RegexOption.DOT_MATCHES_ALL, RegexOption.IGNORE_CASE))

        val links = linkRegex.findAll(html).toList()
        val snippets = snippetRegex.findAll(html).toList()
        val results = mutableListOf<WebSearchItem>()
        for (i in links.indices) {
            val url = unwrapSearchUrl(decodeHtmlEntities(links[i].groupValues[1]))
            val title = cleanHtmlText(links[i].groupValues[2]).take(80)
            val snippet = cleanHtmlText(snippets.getOrNull(i)?.groupValues?.get(1).orEmpty()).take(180)
            if (title.isNotBlank() && snippet.isNotBlank() && url.startsWith("http")) {
                results.add(WebSearchItem(title, url, snippet))
                if (results.size >= limit) break
            }
        }
        return results
    }

    private fun searchWikipedia(query: String): List<WebSearchItem> {
        val encoded = URLEncoder.encode(query, "UTF-8")
        val jsonStr = httpGetText("https://zh.wikipedia.org/api/rest_v1/page/summary/$encoded", 64 * 1024)
        val json = JSONObject(jsonStr)
        val title = json.optString("title").trim()
        val extract = json.optString("extract").trim()
        val pageUrl = json.optJSONObject("content_urls")?.optJSONObject("desktop")?.optString("page").orEmpty()
        if (title.isBlank() || extract.isBlank()) return emptyList()
        return listOf(WebSearchItem(title.take(80), pageUrl, extract.take(260)))
    }

    private fun formatCompactSearchResults(query: String, items: List<WebSearchItem>): String = buildString {
        appendLine("联网检索“$query”精简摘要：")
        items.forEachIndexed { idx, item ->
            val host = runCatching { URI(item.url).host }.getOrNull().orEmpty().removePrefix("www.")
            val sourceTag = if (host.isNotBlank()) " ($host)" else ""
            val entry = "${idx + 1}. ${item.title}$sourceTag：${item.snippet}\n"
            if (length + entry.length > MAX_SEARCH_OUTPUT_CHARS) return@forEachIndexed
            append(entry)
        }
    }.trim()

    private fun httpGetText(urlStr: String, maxBytes: Int): String {
        val conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            instanceFollowRedirects = true
            connectTimeout = 4_500
            readTimeout = 6_000
            useCaches = false
            setRequestProperty("User-Agent", USER_AGENT)
            setRequestProperty("Accept", "text/html,application/json;q=0.9,*/*;q=0.8")
            setRequestProperty("Accept-Language", "zh-CN,zh;q=0.9,en;q=0.8")
        }
        return try {
            val code = conn.responseCode
            if (code !in 200..299) error("HTTP $code")
            val stream = conn.inputStream
            val buf = ByteArray(4096)
            val out = java.io.ByteArrayOutputStream()
            var total = 0
            while (total < maxBytes) {
                val n = stream.read(buf, 0, minOf(buf.size, maxBytes - total))
                if (n <= 0) break
                out.write(buf, 0, n)
                total += n
            }
            out.toString("UTF-8")
        } finally {
            conn.disconnect()
        }
    }

    private fun stripHtmlToCleanParagraphs(html: String): List<String> {
        val noScripts = html
            .replace(Regex("""<script[\s\S]*?</script>""", RegexOption.IGNORE_CASE), " ")
            .replace(Regex("""<style[\s\S]*?</style>""", RegexOption.IGNORE_CASE), " ")
            .replace(Regex("""<(nav|footer|header|aside|svg)[\s\S]*?</\1>""", RegexOption.IGNORE_CASE), " ")
        val withNewlines = noScripts
            .replace(Regex("""</?(p|div|li|h[1-6]|br|tr|article|section)[^>]*>""", RegexOption.IGNORE_CASE), "\n")
        val plain = cleanHtmlTextPreservingNewlines(withNewlines)
        val boilerplate = listOf("登录", "注册", "联系我们", "联系客服", "网站地图", "隐私政策", "版权声明", "备案号", "返回顶部", "下载客户端")
        return plain.lines()
            .map { it.trim() }
            .filter { line -> line.length >= 24 && boilerplate.none { line.contains(it) } }
            .distinctBy { it.lowercase(Locale.ROOT).replace(Regex("[\\s，。！？、；：,.!?;:]"), "") }
            .take(40)
    }

    private fun cleanHtmlText(raw: String): String {
        val noTags = raw.replace(Regex("""<[^>]+>"""), " ")
        return decodeHtmlEntities(noTags).replace(Regex("""\s+"""), " ").trim()
    }

    private fun cleanHtmlTextPreservingNewlines(raw: String): String {
        val noTags = raw.replace(Regex("""<[^>]+>"""), " ")
        return decodeHtmlEntities(noTags)
            .replace(Regex("""[ \t\r]+"""), " ")
            .replace(Regex("""\n\s*\n+"""), "\n")
            .trim()
    }

    private fun decodeHtmlEntities(text: String): String = text
        .replace("&amp;", "&")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&quot;", "\"")
        .replace("&#39;", "'")
        .replace("&nbsp;", " ")
        .replace("&#x27;", "'")
        .replace("&#x2F;", "/")
}
