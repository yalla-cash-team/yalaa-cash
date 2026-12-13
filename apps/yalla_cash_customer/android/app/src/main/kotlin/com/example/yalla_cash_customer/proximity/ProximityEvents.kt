package com.yallacash.app.proximity

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import com.google.android.gms.location.Geofence
import com.google.android.gms.location.GeofencingEvent
import java.util.concurrent.TimeUnit

/** Runs [action] off the main thread while Android keeps the app awake. */
private fun BroadcastReceiver.inBackground(action: () -> Unit) {
    val pending = goAsync()
    ProximityEngine.background.execute {
        try {
            action()
        } finally {
            pending.finish()
        }
    }
}

/** Woken by Google Play services when a geofence was crossed. */
class ProximityReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val event = GeofencingEvent.fromIntent(intent) ?: return
        if (event.hasError()) {
            // Usually location was switched off: Android dropped everything.
            Log.i(ProximityEngine.TAG, "geofences lost: ${event.errorCode}")
            ProximityRefreshWorker.recover(context)
            return
        }
        val ids = event.triggeringGeofences?.map { it.requestId }.orEmpty()
        val position = event.triggeringLocation?.let { Position(it.latitude, it.longitude) }
        val transition = event.geofenceTransition
        inBackground {
            val engine = ProximityEngine(context)
            when (transition) {
                Geofence.GEOFENCE_TRANSITION_ENTER -> engine.onEntered(ids, position)
                Geofence.GEOFENCE_TRANSITION_EXIT -> engine.onExited(ids)
            }
        }
    }
}

/** Geofences do not survive a restart of the phone or an update of the app. */
class ProximityRestartReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED &&
            intent.action != Intent.ACTION_MY_PACKAGE_REPLACED
        ) {
            return
        }
        inBackground {
            if (!ProximityEngine(context).sync(all = true)) ProximityRefreshWorker.recover(context)
        }
    }
}

/**
 * Brings the administrator's changes to the phone a few times a day, and
 * restores geofences Android dropped. It runs on a schedule, never because of
 * where the customer is.
 */
class ProximityRefreshWorker(context: Context, parameters: WorkerParameters) :
    Worker(context, parameters) {
    override fun doWork(): Result {
        val engine = ProximityEngine(applicationContext)
        if (engine.decision != Decision.ENABLED) return Result.success()
        // Location is switched off: try again later, less and less often.
        val recovery = tags.contains(RECOVERY)
        if (recovery && !engine.locationOn()) return Result.retry()
        return if (engine.refresh(all = recovery) || runAttemptCount >= MAX_RETRIES) {
            Result.success()
        } else {
            Result.retry()
        }
    }

    companion object {
        private const val REFRESH = "proximity-refresh"
        private const val RECOVERY = "proximity-recovery"
        private const val MAX_RETRIES = 3
        private val online = Constraints.Builder()
            .setRequiredNetworkType(NetworkType.CONNECTED)
            .build()

        fun schedule(context: Context) {
            WorkManager.getInstance(context).enqueueUniquePeriodicWork(
                REFRESH,
                ExistingPeriodicWorkPolicy.KEEP,
                PeriodicWorkRequestBuilder<ProximityRefreshWorker>(6, TimeUnit.HOURS)
                    .setConstraints(online)
                    .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 15, TimeUnit.MINUTES)
                    .build(),
            )
        }

        fun recover(context: Context) {
            WorkManager.getInstance(context).enqueueUniqueWork(
                RECOVERY,
                ExistingWorkPolicy.KEEP,
                OneTimeWorkRequestBuilder<ProximityRefreshWorker>()
                    .addTag(RECOVERY)
                    .setInitialDelay(15, TimeUnit.MINUTES)
                    .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 15, TimeUnit.MINUTES)
                    .build(),
            )
        }

        fun cancel(context: Context) {
            WorkManager.getInstance(context).run {
                cancelUniqueWork(REFRESH)
                cancelUniqueWork(RECOVERY)
            }
        }
    }
}
