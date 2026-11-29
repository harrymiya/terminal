package dev.remote.terminal.jarvis.call

import android.content.Context
import android.provider.ContactsContract

data class ContactPhone(val contactId: Long, val displayName: String, val number: String)

/** Reads only names and phone numbers needed to resolve a spoken contact name. */
object ContactPhoneLookup {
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
            "${ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME} LIKE ?",
            arrayOf("%$query%"),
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
        val exact = candidates.filter { it.displayName.equals(query, ignoreCase = true) }
        val selected = exact.ifEmpty { candidates }
        return selected.distinctBy { it.contactId to it.number }
    }
}
