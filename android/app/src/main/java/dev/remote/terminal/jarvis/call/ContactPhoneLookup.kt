package dev.remote.terminal.jarvis.call

import android.content.Context
import android.icu.text.Transliterator
import android.provider.ContactsContract
import java.util.Locale

data class ContactPhone(val contactId: Long, val displayName: String, val number: String)

/** Reads only names and phone numbers needed to resolve a spoken contact name. */
object ContactPhoneLookup {
    private val hanToPinyin by lazy { Transliterator.getInstance("Han-Latin; Latin-ASCII") }

    fun find(context: Context, spokenName: String): List<ContactPhone> {
        val query = spokenName.trim()
        if (query.isBlank()) return emptyList()
        val projection = arrayOf(
            ContactsContract.CommonDataKinds.Phone.CONTACT_ID,
            ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME,
            ContactsContract.CommonDataKinds.Phone.NUMBER,
        )
        val candidates = mutableListOf<ContactPhone>()
        context.contentResolver.query(
            ContactsContract.CommonDataKinds.Phone.CONTENT_URI,
            projection,
            null,
            null,
            "${ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME} COLLATE NOCASE ASC",
        )?.use { cursor ->
            val idIndex = cursor.getColumnIndex(ContactsContract.CommonDataKinds.Phone.CONTACT_ID)
            val nameIndex = cursor.getColumnIndex(ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME)
            val numberIndex = cursor.getColumnIndex(ContactsContract.CommonDataKinds.Phone.NUMBER)
            while (cursor.moveToNext()) {
                val name = cursor.getString(nameIndex).orEmpty().trim()
                val number = cursor.getString(numberIndex).orEmpty().trim()
                if (name.isNotBlank() && number.isNotBlank()) {
                    candidates += ContactPhone(cursor.getLong(idIndex), name, number)
                }
            }
        }
        val queryName = compact(query)
        val queryPinyin = pinyin(query)
        val querySoundalike = flattenRetroflex(queryPinyin)
        val queryInitials = if (query.any { it.isHanCharacter() }) initials(query) else queryName
        val ranked = candidates.distinctBy { it.contactId }.mapNotNull { contact ->
            val name = compact(contact.displayName)
            val namePinyin = pinyin(contact.displayName)
            val initials = initials(contact.displayName)
            val score = when {
                name == queryName -> 120
                queryName.length >= 2 && name.contains(queryName) -> 110
                queryPinyin.isNotBlank() && namePinyin == queryPinyin -> 105
                querySoundalike.isNotBlank() && flattenRetroflex(namePinyin) == querySoundalike -> 100
                queryPinyin.length >= 3 && namePinyin.startsWith(queryPinyin) -> 90
                querySoundalike.length >= 3 && flattenRetroflex(namePinyin).startsWith(querySoundalike) -> 85
                queryInitials.length >= 2 && initials == queryInitials -> 80
                queryInitials.length >= 2 && initials.startsWith(queryInitials) -> 70
                queryPinyin.length >= 5 && editDistanceAtMostOne(namePinyin, queryPinyin) -> 60
                querySoundalike.length >= 5 && editDistanceAtMostOne(flattenRetroflex(namePinyin), querySoundalike) -> 55
                else -> 0
            }
            contact.takeIf { score > 0 }?.let { score to it }
        }
        return ranked.sortedWith(compareByDescending<Pair<Int, ContactPhone>> { it.first }
            .thenBy { it.second.displayName.lowercase(Locale.ROOT) }
            .thenBy { it.second.number })
            .take(MAX_MATCHES)
            .map { it.second }
    }

    private fun pinyin(value: String): String = runCatching {
        compact(hanToPinyin.transliterate(value))
    }.getOrDefault("")

    private fun initials(value: String): String = runCatching {
        hanToPinyin.transliterate(value)
            .lowercase(Locale.ROOT)
            .split(Regex("[^a-z0-9]+"))
            .filter { it.isNotBlank() }
            .joinToString("") { it.first().toString() }
    }.getOrDefault("")

    private fun compact(value: String): String = value.lowercase(Locale.ROOT)
        .filter { it.isLetterOrDigit() }

    private fun Char.isHanCharacter(): Boolean = Character.UnicodeScript.of(code) == Character.UnicodeScript.HAN

    /** Treat Mandarin retroflex initials zh/ch/sh as their flat counterparts z/c/s. */
    private fun flattenRetroflex(value: String): String = value
        .replace("zh", "z")
        .replace("ch", "c")
        .replace("sh", "s")

    private fun editDistanceAtMostOne(first: String, second: String): Boolean {
        if (first == second) return true
        if (kotlin.math.abs(first.length - second.length) > 1) return false
        var i = 0
        var j = 0
        var edits = 0
        while (i < first.length && j < second.length) {
            if (first[i] == second[j]) {
                i++
                j++
            } else {
                edits++
                if (edits > 1) return false
                when {
                    first.length > second.length -> i++
                    second.length > first.length -> j++
                    else -> { i++; j++ }
                }
            }
        }
        if (i < first.length || j < second.length) edits++
        return edits <= 1
    }

    private const val MAX_MATCHES = 9
}
