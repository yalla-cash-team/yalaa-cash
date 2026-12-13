package com.yallacash.app.proximity

import android.Manifest
import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.LocationManager
import android.os.Build
import android.util.Log
import androidx.core.content.ContextCompat
import androidx.core.location.LocationManagerCompat
import com.google.android.gms.common.ConnectionResult
import com.google.android.gms.common.GoogleApiAvailability
import com.google.android.gms.location.Geofence
import com.google.android.gms.location.GeofencingRequest
import com.google.android.gms.location.LocationServices
import com.google.android.gms.tasks.Tasks
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.ExecutionException
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException

/** The customer's own choice. Everything is off until [ENABLED]. */
enum class Decision { UNDECIDED, ENABLED, DISABLED, DECLINED }

/**
 * Nearby-store notifications on this phone, working without the app's
 * interface: Android's geofences wake [ProximityReceiver], which decides here.
 *
 * The customer's position stays on the phone. The only request made is
 * `GET /proximity-alerts`, which is the same for everybody, carries no account
 * and no position, and is never made because of a place the customer is at.
 *
 * Every function here blocks; call them from [background].
 */
class ProximityEngine(context: Context) {
    private val context = context.applicationContext
    private val prefs = this.context.getSharedPreferences("proximity", Context.MODE_PRIVATE)
    private val geofencing by lazy { LocationServices.getGeofencingClient(this.context) }
    private val notifier = ProximityNotifier(this.context)

    val decision: Decision
        get() = Decision.entries.find { it.name == prefs.getString(DECISION, null) }
            ?: Decision.UNDECIDED

    private val suspended get() = prefs.getBoolean(SUSPENDED, false)
    private val active get() = decision == Decision.ENABLED && !suspended

    // ------------------------------------------------------ customer's choice

    /**
     * Switches on. [baseUrl] is the API the app itself uses. Offline this
     * still succeeds: the first scheduled refresh completes it.
     */
    fun enable(baseUrl: String) {
        synchronized(LOCK) {
            prefs.edit()
                .putString(DECISION, Decision.ENABLED.name)
                .putString(BASE_URL, baseUrl)
                .putBoolean(SUSPENDED, false)
                .apply()
        }
        fetch()
        // A store the customer is standing at while switching on counts as
        // entered. At any other time it does not: a refresh at night must not
        // notify somebody who lives next to one.
        sync(all = true, triggerInside = true)
        ProximityRefreshWorker.schedule(context)
    }

    /** [declined]: the customer refused during activation. */
    fun disable(declined: Boolean): Unit = synchronized(LOCK) {
        val next = if (declined) Decision.DECLINED else Decision.DISABLED
        prefs.edit().putString(DECISION, next.name).remove(CONFIG).apply()
        stop()
    }

    /**
     * Follows the signed-in account. Signing out pauses; the same customer
     * continues where they were; another one starts undecided, because a
     * permission given by one person is not a choice made by the next.
     */
    fun setAccount(accountId: String?) {
        val resumed = synchronized(LOCK) {
            val owner = prefs.getString(ACCOUNT, null)
            if (accountId == null) {
                prefs.edit().putBoolean(SUSPENDED, true).apply()
                stop()
                false
            } else if (owner != null && owner != accountId) {
                stop()
                prefs.edit().clear().putString(ACCOUNT, accountId).apply()
                false
            } else {
                val wasSuspended = suspended
                prefs.edit().putString(ACCOUNT, accountId).putBoolean(SUSPENDED, false).apply()
                wasSuspended && decision == Decision.ENABLED
            }
        }
        if (resumed) {
            refresh(all = true)
            ProximityRefreshWorker.schedule(context)
        }
    }

    private fun stop() {
        prefs.edit().remove(REGISTERED).apply()
        ProximityRefreshWorker.cancel(context)
        notifier.cancel()
        if (playServicesAvailable()) {
            attempt("remove") { await(geofencing.removeGeofences(geofenceIntent())) }
        }
    }

    // -------------------------------------------------------------- updating

    /** Reads the server's settings again and follows them. */
    fun refresh(baseUrl: String? = null, all: Boolean = false): Boolean {
        if (baseUrl != null) prefs.edit().putString(BASE_URL, baseUrl).apply()
        if (!active) return true
        val fetched = fetch()
        return sync(all) && fetched
    }

    /** False when it could not be read; the stored answer then stays. */
    private fun fetch(): Boolean {
        val base = prefs.getString(BASE_URL, null) ?: return false
        try {
            val connection = URL(base.trimEnd('/') + "/proximity-alerts")
                .openConnection() as HttpURLConnection
            try {
                connection.connectTimeout = NETWORK_TIMEOUT_MS
                connection.readTimeout = NETWORK_TIMEOUT_MS
                connection.setRequestProperty("Accept", "application/json")
                val now = System.currentTimeMillis()
                val text = when (connection.responseCode) {
                    200 -> connection.inputStream.use { stream ->
                        stream.readBytes().toString(Charsets.UTF_8)
                    }
                    // A server without this feature is the same as "off".
                    404 -> """{"enabled":false}"""
                    else -> return false
                }
                ProximityJson.config(text, now) // must be readable
                synchronized(LOCK) {
                    if (active) {
                        prefs.edit().putString(CONFIG, text).putLong(FETCHED_AT, now).apply()
                    }
                }
                return true
            } finally {
                connection.disconnect()
            }
        } catch (error: IOException) {
            Log.i(TAG, "settings not refreshed: ${error.javaClass.simpleName}")
        } catch (error: org.json.JSONException) {
            Log.w(TAG, "settings not understood")
        }
        return false
    }

    private fun config(): ProximityConfig? = try {
        prefs.getString(CONFIG, null)?.let {
            ProximityJson.config(it, prefs.getLong(FETCHED_AT, 0))
        }
    } catch (_: org.json.JSONException) {
        null
    }

    private var state: ProximityState
        get() = ProximityJson.state(prefs.getString(STATE, null))
        set(value) = prefs.edit().putString(STATE, ProximityJson.encode(value)).apply()

    /**
     * Registers the geofences that changed. The others stay untouched: Android
     * first has to find out where the phone is for a new one, and an arrival
     * during that time is not reported.
     *
     * [all]: registers every one again, after Android dropped them (a restart,
     * an update, location switched off) and once a day in case it did so
     * silently. Returns false when Android refused for now.
     */
    @SuppressLint("MissingPermission") // checked in canWatch()
    fun sync(all: Boolean = false, triggerInside: Boolean = false): Boolean =
        synchronized(LOCK) {
            if (!active) return true
            if (!canWatch()) {
                // Android may drop the geofences with the permission. Once it is
                // given back they all have to be registered again.
                prefs.edit().remove(REGISTERED).apply()
                return true
            }
            val now = System.currentTimeMillis()
            val config = config() ?: return true
            val full = all || now - prefs.getLong(FULL_AT, 0) !in 0..FULL_EVERY_MS
            state = ProximityRules.clean(state, now)
            val position = if (config.usable(now).size > MAX_STORE_FENCES) lastPosition() else null
            val wanted = ProximityRules.fences(state, config, position, now)
            val known = if (full) emptySet() else prefs.getStringSet(REGISTERED, null).orEmpty()
            val wantedIds = wanted.map { it.id }.toSet()
            val gone = known.map { it.substringBefore('|') }.filter { it !in wantedIds }
            if (full) {
                attempt("remove") { await(geofencing.removeGeofences(geofenceIntent())) }
            } else if (gone.isNotEmpty()) {
                attempt("remove") { await(geofencing.removeGeofences(gone)) }
            }
            val (enter, exit) = wanted.filter { it.key !in known }.partition { it.onEnter }
            val failed = listOf(
                enter to (if (triggerInside) GeofencingRequest.INITIAL_TRIGGER_ENTER else 0),
                // Already outside means the exit happened while nobody listened.
                exit to GeofencingRequest.INITIAL_TRIGGER_EXIT,
            ).filter { (fences, trigger) ->
                fences.isNotEmpty() && null == attempt("add") {
                    await(geofencing.addGeofences(request(fences, trigger), geofenceIntent()))
                    true
                }
            }.flatMap { it.first }.map { it.key }.toSet()
            prefs.edit()
                .putStringSet(REGISTERED, wanted.map { it.key }.filter { it !in failed }.toSet())
                .apply { if (full) putLong(FULL_AT, now) }
                .apply()
            Log.i(
                TAG,
                "geofences=${wanted.size} new=${enter.size + exit.size} failed=${failed.size} all=$full",
            )
            failed.isEmpty()
        }

    private val Fence.key get() = "$id|$latitude|$longitude|$radius"

    @SuppressLint("MissingPermission") // checked in canWatch()
    private fun lastPosition(): Position? = attempt("position") {
        await(LocationServices.getFusedLocationProviderClient(context).lastLocation)
    }?.let { Position(it.latitude, it.longitude) }

    private fun request(fences: List<Fence>, initialTrigger: Int): GeofencingRequest =
        GeofencingRequest.Builder()
            .setInitialTrigger(initialTrigger)
            .addGeofences(fences.map { fence ->
                Geofence.Builder()
                    .setRequestId(fence.id)
                    .setCircularRegion(fence.latitude, fence.longitude, fence.radius.toFloat())
                    .setExpirationDuration(Geofence.NEVER_EXPIRE)
                    .setTransitionTypes(
                        if (fence.onEnter) {
                            Geofence.GEOFENCE_TRANSITION_ENTER
                        } else {
                            Geofence.GEOFENCE_TRANSITION_EXIT
                        },
                    )
                    .setNotificationResponsiveness(RESPONSIVENESS_MS)
                    .build()
            })
            .build()

    // ---------------------------------------------------------------- events

    fun onEntered(fenceIds: List<String>, position: Position?): Unit = synchronized(LOCK) {
        val storeIds = fenceIds.mapNotNull(ProximityRules::enteredStoreId)
        if (!active || storeIds.isEmpty()) return
        // Without permission to notify, the visit is not used up.
        if (!notifier.allowed()) return
        val config = config() ?: return
        val outcome = ProximityRules.onEnter(
            previous = state,
            config = config,
            enteredIds = storeIds,
            position = position,
            notificationStillShown = notifier.isShown(),
            now = System.currentTimeMillis(),
        )
        state = outcome.state
        outcome.alert?.let(notifier::show)
        Log.i(TAG, "entered=${storeIds.size} notified=${outcome.alert != null}")
        sync()
    }

    fun onExited(fenceIds: List<String>): Unit = synchronized(LOCK) {
        if (!active) return
        state = ProximityRules.onExit(state, fenceIds.mapNotNull(ProximityRules::exitedStoreId))
        Log.i(TAG, "left=${fenceIds.size}")
        sync()
    }

    // ---------------------------------------------------------------- status

    fun status(): Map<String, Any?> = mapOf(
        "playServices" to playServicesAvailable(),
        "decision" to decision.name.lowercase(),
        "notifications" to notifier.allowed(),
        "preciseLocation" to granted(Manifest.permission.ACCESS_FINE_LOCATION),
        "backgroundLocation" to backgroundGranted(),
        "locationServices" to locationOn(),
        "hasSettings" to (config()?.usable(System.currentTimeMillis()) != null),
    )

    fun playServicesAvailable(): Boolean = GoogleApiAvailability.getInstance()
        .isGooglePlayServicesAvailable(context) == ConnectionResult.SUCCESS

    fun locationOn(): Boolean = LocationManagerCompat.isLocationEnabled(
        context.getSystemService(Context.LOCATION_SERVICE) as LocationManager,
    )

    private fun canWatch() = playServicesAvailable() && backgroundGranted() &&
        granted(Manifest.permission.ACCESS_FINE_LOCATION)

    private fun backgroundGranted() = Build.VERSION.SDK_INT < Build.VERSION_CODES.Q ||
        granted(Manifest.permission.ACCESS_BACKGROUND_LOCATION)

    private fun granted(permission: String) = ContextCompat.checkSelfPermission(
        context, permission,
    ) == PackageManager.PERMISSION_GRANTED

    private fun geofenceIntent(): PendingIntent {
        // Play services fills the event in, so this one has to be mutable. It
        // is explicit, and its receiver is not reachable from other apps.
        val mutable = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            PendingIntent.FLAG_MUTABLE
        } else {
            0
        }
        return PendingIntent.getBroadcast(
            context,
            0,
            Intent(context, ProximityReceiver::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or mutable,
        )
    }

    private fun <T> await(task: com.google.android.gms.tasks.Task<T>): T =
        Tasks.await(task, 8, TimeUnit.SECONDS)

    /** Null when Play services refuses, e.g. while location is switched off. */
    private fun <T> attempt(what: String, action: () -> T): T? = try {
        action()
    } catch (error: ExecutionException) {
        Log.i(TAG, "$what refused: ${error.cause?.message}")
        null
    } catch (_: TimeoutException) {
        Log.i(TAG, "$what timed out")
        null
    } catch (error: SecurityException) {
        Log.i(TAG, "$what not permitted")
        null
    }

    companion object {
        const val TAG = "YcProximity"

        /** One at a time: events, refreshes and the app never overlap. */
        val background: ExecutorService = Executors.newSingleThreadExecutor()
        private val LOCK = Any()

        private const val DECISION = "decision"
        private const val SUSPENDED = "suspended"
        private const val ACCOUNT = "account"
        private const val BASE_URL = "baseUrl"
        private const val CONFIG = "config"
        private const val FETCHED_AT = "fetchedAt"
        private const val STATE = "state"
        private const val REGISTERED = "registered"
        private const val FULL_AT = "registeredAt"
        private const val FULL_EVERY_MS = 24 * 60 * 60 * 1000L
        private const val NETWORK_TIMEOUT_MS = 15_000

        /** Android may report an entry this much later; saves battery. */
        private const val RESPONSIVENESS_MS = 2 * 60 * 1000
    }
}
