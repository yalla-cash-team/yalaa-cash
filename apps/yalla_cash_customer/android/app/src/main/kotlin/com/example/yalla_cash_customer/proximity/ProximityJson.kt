package com.yallacash.app.proximity

import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.text.ParseException
import java.text.SimpleDateFormat
import java.util.Locale
import java.util.TimeZone

/** The server's answer and the stored state, as JSON. */
object ProximityJson {
    /**
     * Reads `GET /proximity-alerts`. A store with anything missing or
     * impossible is left out rather than guessed.
     */
    @Throws(JSONException::class)
    fun config(text: String, fetchedAt: Long): ProximityConfig {
        val json = JSONObject(text)
        val stores = json.optJSONArray("stores") ?: JSONArray()
        return ProximityConfig(
            enabled = json.getBoolean("enabled"),
            stores = (0 until stores.length()).mapNotNull { index ->
                stores.optJSONObject(index)?.let(::store)
            },
            fetchedAt = fetchedAt,
            // Missing (an older server) or not usable: the built-in text.
            combined = json.optJSONObject("combined")?.let {
                CombinedText.of(it.text("title").orEmpty(), it.text("body").orEmpty())
            } ?: CombinedText.DEFAULT,
        )
    }

    private fun store(json: JSONObject): StoreAlert? {
        val latitude = json.optDouble("latitude")
        val longitude = json.optDouble("longitude")
        val id = json.text("storeId")
        val title = json.text("title")
        val body = json.text("body")
        if (id == null || title == null || body == null ||
            latitude.isNaN() || longitude.isNaN() ||
            latitude !in -90.0..90.0 || longitude !in -180.0..180.0
        ) {
            return null
        }
        val end = json.text("validUntil")
        // An end that cannot be read counts as ended.
        val validUntil = end?.let { instant(it) ?: 0L }
        return StoreAlert(
            id = id,
            name = json.text("storeName") ?: title,
            latitude = latitude,
            longitude = longitude,
            title = title,
            body = body,
            validUntil = validUntil,
        )
    }

    private fun JSONObject.text(key: String): String? =
        if (isNull(key)) null else optString(key).trim().ifEmpty { null }

    /** ISO 8601 in UTC, as the server writes it. */
    private fun instant(text: String): Long? = try {
        SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.ROOT)
            .apply { timeZone = TimeZone.getTimeZone("UTC") }
            .parse(text)?.time
    } catch (_: ParseException) {
        null
    }

    fun encode(state: ProximityState): String = JSONObject()
        .put("disarmed", JSONObject(state.disarmed))
        .put("lastAlert", JSONObject(state.lastAlert))
        .put("alerts", JSONArray(state.alerts))
        .apply {
            state.shown?.let {
                put("shownIds", JSONArray(it.storeIds))
                put("shownAt", it.at)
            }
        }
        .toString()

    /** Unreadable state starts over; it only holds limits, nothing to lose. */
    fun state(text: String?): ProximityState = try {
        val json = JSONObject(text.orEmpty())
        val ids = json.optJSONArray("shownIds")
        ProximityState(
            disarmed = times(json.optJSONObject("disarmed")),
            lastAlert = times(json.optJSONObject("lastAlert")),
            alerts = json.optJSONArray("alerts").let { list ->
                (0 until (list?.length() ?: 0)).map { list!!.getLong(it) }
            },
            shown = ids?.let { list ->
                ShownAlert((0 until list.length()).map(list::getString), json.getLong("shownAt"))
            },
        )
    } catch (_: JSONException) {
        ProximityState()
    }

    private fun times(json: JSONObject?): Map<String, Long> =
        json?.keys()?.asSequence()?.associateWith(json::getLong).orEmpty()
}
