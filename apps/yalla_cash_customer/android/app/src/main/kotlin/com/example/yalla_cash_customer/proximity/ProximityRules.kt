package com.yallacash.app.proximity

import java.util.Calendar
import java.util.TimeZone
import kotlin.math.asin
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin
import kotlin.math.sqrt

/** Distances and limits approved by the owner. */
const val ENTER_RADIUS_M = 150.0
const val REARM_RADIUS_M = 300.0
const val MAX_ALERTS_PER_DAY = 3
const val STORE_COOLDOWN_MS = 6 * 60 * 60 * 1000L

/**
 * A store entered this soon after the last notification, while that one is
 * still shown, is added to it instead of making a new sound.
 */
const val MERGE_WINDOW_MS = 15 * 60 * 1000L

/** Without a connection for this long, the stored texts are not used. */
const val CONFIG_MAX_AGE_MS = 48 * 60 * 60 * 1000L

/** Android allows an app 100 geofences; one is kept for [REGION_FENCE]. */
const val MAX_STORE_FENCES = 99
const val MIN_REGION_RADIUS_M = 300.0

const val REGION_FENCE = "region"
private const val ENTER_PREFIX = "in:"
private const val REARM_PREFIX = "out:"

/** One store the administrator allowed to notify. */
data class StoreAlert(
    val id: String,
    val name: String,
    val latitude: Double,
    val longitude: Double,
    val title: String,
    val body: String,
    /** The linked offer ends then, and the text with it. */
    val validUntil: Long? = null,
)

/**
 * The administrator's text for a notification naming several stores, with the
 * placeholders [STORES] and [COUNT]. The same rules as the server
 * (combined-template.ts) and the Admin preview (proximity.dart).
 */
data class CombinedText(val title: String, val body: String) {
    /** The title and text for [stores]; placeholders are filled in once. */
    fun render(stores: List<StoreAlert>): Pair<String, String> {
        val names = stores.take(MAX_NAMES).joinToString("، ") { it.name }
        val values = mapOf(
            STORES to names + if (stores.size > MAX_NAMES) " وغيرها" else "",
            COUNT to countLabel(stores.size),
        )
        return fill(title, values) to fill(body, values)
    }

    companion object {
        const val STORES = "{stores}"
        const val COUNT = "{count}"
        private const val MAX_NAMES = 4
        val DEFAULT = CombinedText("$COUNT بالقرب منك", "$STORES. اضغط لتشوف المتاجر والعروض القريبة.")

        /**
         * Null when the text breaks the server's rules: another placeholder, a
         * stray brace, or no store names at all.
         */
        fun of(title: String, body: String): CombinedText? {
            val clean = listOf(title, body).all { text ->
                val rest = text.replace(STORES, "").replace(COUNT, "")
                '{' !in rest && '}' !in rest
            }
            val named = STORES in title || STORES in body
            return if (clean && named && title.isNotBlank() && body.isNotBlank()) {
                CombinedText(title.trim(), body.trim())
            } else {
                null
            }
        }

        /** "متجران", "3 متاجر", "11 متجراً". */
        fun countLabel(n: Int): String = when (n) {
            2 -> "متجران"
            in 3..10 -> "$n متاجر"
            else -> "$n متجراً"
        }

        /**
         * One pass from left to right: a store name containing "{count}" stays
         * as it is, and nothing in a name is read as a pattern.
         */
        private fun fill(template: String, values: Map<String, String>): String {
            val out = StringBuilder()
            var i = 0
            while (i < template.length) {
                val key = values.keys.firstOrNull { template.startsWith(it, i) }
                if (key == null) {
                    out.append(template[i])
                    i++
                } else {
                    out.append(values.getValue(key))
                    i += key.length
                }
            }
            return out.toString().trim()
        }
    }
}

data class ProximityConfig(
    val enabled: Boolean,
    val stores: List<StoreAlert>,
    val fetchedAt: Long,
    /** For a notification naming several stores. */
    val combined: CombinedText = CombinedText.DEFAULT,
) {
    /** Stores whose text may be used at [now]. */
    fun usable(now: Long): List<StoreAlert> =
        if (!enabled || now - fetchedAt > CONFIG_MAX_AGE_MS) {
            emptyList()
        } else {
            stores.filter { it.validUntil == null || it.validUntil > now }
        }
}

data class Position(val latitude: Double, val longitude: Double)

/** The notification on the screen now, as far as this app posted it. */
data class ShownAlert(val storeIds: List<String>, val at: Long)

/** What the phone remembers between events. Never leaves the phone. */
data class ProximityState(
    /** Visited stores, with the time; they wait for an exit beyond 300 m. */
    val disarmed: Map<String, Long> = emptyMap(),
    val lastAlert: Map<String, Long> = emptyMap(),
    /** Times of the counted notifications. */
    val alerts: List<Long> = emptyList(),
    val shown: ShownAlert? = null,
)

/** A geofence to register. */
data class Fence(
    val id: String,
    val latitude: Double,
    val longitude: Double,
    val radius: Double,
    val onEnter: Boolean,
)

/** The text to show for one or more stores. */
data class Alert(
    val stores: List<StoreAlert>,
    /** Extends the notification that is already shown, without a sound. */
    val silent: Boolean,
    /** The administrator's text when there are several stores. */
    val combined: CombinedText = CombinedText.DEFAULT,
) {
    private val several by lazy { combined.render(stores) }

    /** One store: exactly its own text. Several: the combined text. */
    val title: String
        get() = stores.singleOrNull()?.title ?: several.first

    val body: String
        get() = stores.singleOrNull()?.body ?: several.second
}

data class Outcome(val state: ProximityState, val alert: Alert?)

/**
 * When to notify. Pure code: no Android, no clock and no storage, so every
 * rule is covered by unit tests.
 */
object ProximityRules {
    /**
     * The customer came within 150 m of [enteredIds]. Every store there is
     * one visit, used up whether or not it was allowed to notify: a limit
     * never turns into a late notification.
     */
    fun onEnter(
        previous: ProximityState,
        config: ProximityConfig,
        enteredIds: Collection<String>,
        position: Position?,
        notificationStillShown: Boolean,
        now: Long,
        zone: TimeZone = TimeZone.getDefault(),
    ): Outcome {
        val state = clean(previous, now, zone)
        val usable = config.usable(now)
        val visited = usable.filter { store ->
            store.id !in state.disarmed &&
                (store.id in enteredIds ||
                    position != null && distance(position, store) <= ENTER_RADIUS_M)
        }
        if (visited.isEmpty()) return Outcome(state, null)
        val consumed = state.copy(disarmed = state.disarmed + visited.associate { it.id to now })
        val fresh = visited.filter { store ->
            val last = state.lastAlert[store.id]
            last == null || now - last >= STORE_COOLDOWN_MS
        }
        if (fresh.isEmpty()) return Outcome(consumed, null)

        val shown = state.shown?.takeIf {
            notificationStillShown && now - it.at <= MERGE_WINDOW_MS
        }
        if (shown == null && state.alerts.count { sameDay(it, now, zone) } >= MAX_ALERTS_PER_DAY) {
            return Outcome(consumed, null)
        }
        val stores = usable.filter { it.id in shown?.storeIds.orEmpty() && it !in fresh } + fresh
        return Outcome(
            consumed.copy(
                lastAlert = consumed.lastAlert + fresh.associate { it.id to now },
                alerts = if (shown == null) consumed.alerts + now else consumed.alerts,
                // The window is counted from the sound, so it cannot grow
                // for as long as the customer keeps walking.
                shown = ShownAlert(stores.map { it.id }, shown?.at ?: now),
            ),
            Alert(stores, silent = shown != null, combined = config.combined),
        )
    }

    /** The customer went beyond 300 m of [exitedIds]. */
    fun onExit(previous: ProximityState, exitedIds: Collection<String>): ProximityState =
        previous.copy(disarmed = previous.disarmed - exitedIds.toSet())

    /**
     * Housekeeping before every decision:
     * - a store visited on an earlier day is ready again, even when Android
     *   never reported the exit;
     * - old entries are dropped;
     * - a clock that was set back cannot leave a time in the future, which
     *   would block notifications for longer than the rules say.
     */
    fun clean(state: ProximityState, now: Long, zone: TimeZone = TimeZone.getDefault()) =
        state.copy(
            disarmed = state.disarmed.mapValues { min(it.value, now) }
                .filterValues { sameDay(it, now, zone) },
            lastAlert = state.lastAlert.mapValues { min(it.value, now) }
                .filterValues { now - it < STORE_COOLDOWN_MS },
            alerts = state.alerts.map { min(it, now) }.filter { sameDay(it, now, zone) },
            shown = state.shown?.let { it.copy(at = min(it.at, now)) }
                ?.takeIf { now - it.at <= MERGE_WINDOW_MS },
        )

    /**
     * The geofences for the current state: 150 m "enter" for a store that may
     * notify, 300 m "exit" for one that was just visited. With more stores
     * than Android allows, the nearest ones and a wide area around the
     * customer; leaving that area chooses again.
     */
    fun fences(
        state: ProximityState,
        config: ProximityConfig,
        position: Position?,
        now: Long,
    ): List<Fence> {
        val stores = config.usable(now)
        val chosen = when {
            stores.size <= MAX_STORE_FENCES -> stores
            position == null -> stores.take(MAX_STORE_FENCES)
            else -> stores.sortedBy { distance(position, it) }.take(MAX_STORE_FENCES)
        }
        val fences = chosen.map { store ->
            val armed = store.id !in state.disarmed
            Fence(
                id = (if (armed) ENTER_PREFIX else REARM_PREFIX) + store.id,
                latitude = store.latitude,
                longitude = store.longitude,
                radius = if (armed) ENTER_RADIUS_M else REARM_RADIUS_M,
                onEnter = armed,
            )
        }
        if (position == null || chosen.size == stores.size) return fences
        val reach = distance(position, chosen.last()) / 2
        return fences + Fence(
            id = REGION_FENCE,
            latitude = position.latitude,
            longitude = position.longitude,
            radius = max(MIN_REGION_RADIUS_M, reach),
            onEnter = false,
        )
    }

    fun enteredStoreId(fenceId: String): String? =
        fenceId.takeIf { it.startsWith(ENTER_PREFIX) }?.removePrefix(ENTER_PREFIX)

    fun exitedStoreId(fenceId: String): String? =
        fenceId.takeIf { it.startsWith(REARM_PREFIX) }?.removePrefix(REARM_PREFIX)

    fun distance(from: Position, store: StoreAlert): Double {
        val lat1 = Math.toRadians(from.latitude)
        val lat2 = Math.toRadians(store.latitude)
        val a = sin((lat2 - lat1) / 2).pow(2) + cos(lat1) * cos(lat2) *
            sin(Math.toRadians(store.longitude - from.longitude) / 2).pow(2)
        return 2 * 6_371_000.0 * asin(sqrt(min(1.0, a)))
    }

    /** Same calendar day on the phone's own clock. */
    private fun sameDay(a: Long, b: Long, zone: TimeZone): Boolean {
        val first = Calendar.getInstance(zone).apply { timeInMillis = a }
        val second = Calendar.getInstance(zone).apply { timeInMillis = b }
        return first.get(Calendar.YEAR) == second.get(Calendar.YEAR) &&
            first.get(Calendar.DAY_OF_YEAR) == second.get(Calendar.DAY_OF_YEAR)
    }
}
