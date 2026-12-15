package com.yallacash.app

import android.app.NotificationManager
import android.content.Context
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Removes Firebase-displayed pushes from the system tray once the in-app
 * inbox has nothing unread, so the launcher badge (which counts tray
 * notifications) disappears with it. Only notifications posted by Firebase
 * Messaging are touched (their tag starts with "FCM-Notification"); the
 * nearby-store notification and any other app notification stay.
 */
class PushTrayChannel(private val context: Context, messenger: BinaryMessenger) {
    init {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "clearDelivered" -> result.success(clearDelivered())
                else -> result.notImplemented()
            }
        }
    }

    private fun clearDelivered(): Int {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return 0
        val manager = context.getSystemService(NotificationManager::class.java) ?: return 0
        var cleared = 0
        for (active in manager.activeNotifications) {
            val tag = active.tag ?: continue
            if (tag.startsWith(FCM_TAG_PREFIX)) {
                manager.cancel(tag, active.id)
                cleared++
            }
        }
        return cleared
    }

    companion object {
        const val CHANNEL = "yallacash/push_tray"
        const val FCM_TAG_PREFIX = "FCM-Notification"
    }
}
