package com.yallacash.app.proximity

import android.annotation.SuppressLint
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import com.yallacash.app.MainActivity
import com.yallacash.app.R
import kotlin.math.min

/**
 * Shows nearby-store notifications in their own channel, so the customer can
 * silence them in Android without losing Yalla Cash's regular notifications.
 */
class ProximityNotifier(private val context: Context) {
    private val manager = NotificationManagerCompat.from(context)

    /** Whether Android would show one now. */
    fun allowed(): Boolean {
        if (!manager.areNotificationsEnabled()) return false
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return true
        val channel = manager.getNotificationChannel(CHANNEL) ?: return true
        return channel.importance != NotificationManager.IMPORTANCE_NONE
    }

    fun isShown(): Boolean = (context.getSystemService(Context.NOTIFICATION_SERVICE)
        as NotificationManager).activeNotifications.any { it.id == ID && it.tag == TAG }

    fun cancel() = manager.cancel(TAG, ID)

    @SuppressLint("MissingPermission") // the caller checked allowed()
    fun show(alert: Alert) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL,
                    "تنبيهات المتاجر القريبة",
                    NotificationManager.IMPORTANCE_DEFAULT,
                ).apply { description = "إشعار عند الاقتراب من متجر مشارك" },
            )
        }
        val now = System.currentTimeMillis()
        // It leaves the screen by itself before its text can become untrue.
        val lifetime = alert.stores.mapNotNull { it.validUntil }
            .fold(MAX_LIFETIME_MS) { shortest, end -> min(shortest, end - now) }
        manager.notify(
            TAG,
            ID,
            NotificationCompat.Builder(context, CHANNEL)
                .setSmallIcon(R.drawable.ic_stat_nearby_store)
                .setColor(BRAND_COLOR)
                .setContentTitle(alert.title)
                .setContentText(alert.body)
                .setStyle(NotificationCompat.BigTextStyle().bigText(alert.body))
                .setCategory(NotificationCompat.CATEGORY_PROMO)
                .setPriority(NotificationCompat.PRIORITY_DEFAULT)
                .setAutoCancel(true)
                .setOnlyAlertOnce(alert.silent)
                .setTimeoutAfter(lifetime)
                .setContentIntent(openIntent(alert))
                .build(),
        )
    }

    private fun openIntent(alert: Alert): PendingIntent = PendingIntent.getActivity(
        context,
        0,
        Intent(context, MainActivity::class.java)
            .setAction(ACTION_OPEN)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            .putExtra(EXTRA_STORE_IDS, alert.stores.joinToString(",") { it.id }),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    companion object {
        const val ACTION_OPEN = "com.yallacash.app.OPEN_NEARBY"

        /** The announced stores, separated by commas. */
        const val EXTRA_STORE_IDS = "proximity_store_ids"
        const val CHANNEL = "proximity_alerts"
        private const val TAG = "proximity"
        private const val ID = 7101
        private const val MAX_LIFETIME_MS = 4 * 60 * 60 * 1000L
        private const val BRAND_COLOR = 0xFF0B79AE.toInt()
    }
}
