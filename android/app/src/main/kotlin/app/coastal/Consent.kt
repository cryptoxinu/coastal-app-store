package app.coastal.android

import android.content.Context
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.security.MessageDigest

@Serializable
data class Document(val id: String, val title: String, val version: String, val effectiveDate: String,
                    val sha256: String, val requiresAgreement: Boolean, val changes: String? = null)

@Serializable
data class Agreement(val documents: List<Document>, val version: String, val build: Int, val acceptedAt: Long,
                     val dateWithZone: String, val adultAndTerms: Boolean, val acceptsRisk: Boolean)

enum class Entry { Scan, Pair, Connect, Restore, Start, Service, Finish }

class Policies private constructor(val documents: List<Document>, val text: Map<String, String>) {
    @Serializable private data class Manifest(val documents: List<Document>)

    val versions = documents.associate { it.id to it.version }
    fun changes(garage: Garage): List<Document> {
        val previous = garage.seenVersions.ifEmpty {
            garage.agreement?.documents.orEmpty().associate { it.id to it.version }
        }
        if (previous.isEmpty()) return emptyList()
        return documents.filter { it.version != previous[it.id] }
    }

    fun allowed(entry: Entry, agreement: Agreement?): Boolean {
        if (entry == Entry.Finish) return true
        if (agreement == null || !agreement.adultAndTerms || !agreement.acceptsRisk || documents.isEmpty()) return false
        return documents.filter { it.id == "terms" || it.id == "safety" }.all { current ->
            agreement.documents.any { saved -> saved.id == current.id && saved.version == current.version &&
                saved.sha256 == current.sha256 && saved.requiresAgreement }
        }
    }

    fun record(now: Long, adultAndTerms: Boolean, acceptsRisk: Boolean): Agreement {
        require(adultAndTerms && acceptsRisk)
        val date = java.time.Instant.ofEpochMilli(now).atZone(java.time.ZoneId.systemDefault()).toString()
        return Agreement(documents, BuildConfig.VERSION_NAME, BuildConfig.VERSION_CODE, now, date, adultAndTerms, acceptsRisk)
    }

    companion object {
        fun load(context: Context): Policies {
            fun bytes(name: String) = context.assets.open(name).use { it.readBytes() }
            val docs = Json.decodeFromString<Manifest>(bytes("manifest.json").decodeToString()).documents
            require(docs.map { it.id }.distinct().size == docs.size)
            require(docs.filter { it.requiresAgreement }.map { it.id }.containsAll(listOf("terms", "safety")))
            require(docs.any { it.id == "privacy" })
            val text = docs.associate { document ->
                require(document.id.matches(Regex("[a-z-]+")))
                val content = bytes(document.id + ".md")
                val actual = MessageDigest.getInstance("SHA-256").digest(content).joinToString("") { "%02x".format(it) }
                require(document.sha256 == actual)
                document.id to content.decodeToString().substringAfter('\n').trim()
            }
            return Policies(docs, text)
        }
    }
}
