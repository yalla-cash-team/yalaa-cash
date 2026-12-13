package com.yallacash.app.proximity

import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.Log
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Connects the settings screen in Flutter with [ProximityEngine]. */
class ProximityChannel(private val activity: Activity, messenger: BinaryMessenger) {
    private val engine = ProximityEngine(activity)
    private val channel = MethodChannel(messenger, "yallacash/proximity")
    private val main = Handler(Looper.getMainLooper())
    private val asked = activity.getSharedPreferences("proximity_permissions", 0)

    private var request: Request? = null
    private var target: String? = null

    private class Request(
        val permission: String,
        val couldExplain: Boolean,
        val result: MethodChannel.Result,
    )

    init {
        channel.setMethodCallHandler(::onCall)
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "status" -> work(result) { engine.status() }
            "enable" -> work(result) {
                engine.enable(call.argument<String>("baseUrl")!!)
                engine.status()
            }
            "disable" -> work(result) {
                engine.disable(declined = call.argument<Boolean>("declined") == true)
                engine.status()
            }
            "refresh" -> work(result) {
                engine.refresh(call.argument<String>("baseUrl"))
                engine.status()
            }
            "setAccount" -> work(result) {
                engine.setAccount(call.argument<String>("id"))
                engine.status()
            }
            "requestPermission" -> requestPermission(call.argument<String>("kind"), result)
            "openSettings" -> {
                openSettings(call.argument<String>("kind"))
                result.success(null)
            }
            "takeTarget" -> result.success(target.also { target = null })
            else -> result.notImplemented()
        }
    }

    private fun work(result: MethodChannel.Result, action: () -> Any?) {
        ProximityEngine.background.execute {
            val outcome = runCatching(action)
            main.post {
                outcome.fold(result::success) { error ->
                    Log.w(ProximityEngine.TAG, "failed", error)
                    result.error("proximity", error.javaClass.simpleName, null)
                }
            }
        }
    }

    // ------------------------------------------------------------ permissions

    /**
     * Asks Android for one permission: "granted", "denied", or "blocked" when
     * Android no longer shows its question and only the settings can help.
     */
    private fun requestPermission(kind: String?, result: MethodChannel.Result) {
        val permissions = when (kind) {
            // Android requires both to offer the precise choice.
            "location" -> arrayOf(
                Manifest.permission.ACCESS_FINE_LOCATION,
                Manifest.permission.ACCESS_COARSE_LOCATION,
            )
            "background" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                arrayOf(Manifest.permission.ACCESS_BACKGROUND_LOCATION)
            } else {
                emptyArray()
            }
            "notifications" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                arrayOf(Manifest.permission.POST_NOTIFICATIONS)
            } else {
                emptyArray()
            }
            else -> return result.notImplemented()
        }
        val wanted = permissions.firstOrNull()
        if (wanted == null || granted(wanted)) {
            // Permitted, but possibly switched off in Android's settings.
            val off = kind == "notifications" && !ProximityNotifier(activity).allowed()
            return result.success(if (off) "blocked" else "granted")
        }
        if (request != null) return result.success("denied")
        request = Request(wanted, couldExplain(wanted), result)
        ActivityCompat.requestPermissions(activity, permissions, REQUEST_CODE)
    }

    fun onRequestPermissionsResult(requestCode: Int) {
        if (requestCode != REQUEST_CODE) return
        val done = request ?: return
        request = null
        // The app already asks about notifications after signing in.
        val before = done.permission == Manifest.permission.POST_NOTIFICATIONS ||
            asked.getBoolean(done.permission, false)
        asked.edit().putBoolean(done.permission, true).apply()
        done.result.success(
            when {
                granted(done.permission) -> "granted"
                before && !done.couldExplain && !couldExplain(done.permission) -> "blocked"
                else -> "denied"
            },
        )
    }

    private fun couldExplain(permission: String) =
        ActivityCompat.shouldShowRequestPermissionRationale(activity, permission)

    private fun granted(permission: String) = ContextCompat.checkSelfPermission(
        activity, permission,
    ) == PackageManager.PERMISSION_GRANTED

    private fun openSettings(kind: String?) {
        val intent = when {
            kind == "location" -> Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS)
            kind == "notifications" && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O ->
                Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName)
            else -> Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.fromParts("package", activity.packageName, null),
            )
        }
        try {
            activity.startActivity(intent)
        } catch (_: ActivityNotFoundException) {
            activity.startActivity(Intent(Settings.ACTION_SETTINGS))
        }
    }

    // ---------------------------------------------------- tapped notification

    /** [intent] started or reopened the app; true when it was one of ours. */
    fun onIntent(intent: Intent?, notify: Boolean) {
        if (intent?.action != ProximityNotifier.ACTION_OPEN) return
        // Reopened from the recent apps: that tap was already handled.
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        target = intent.getStringExtra(ProximityNotifier.EXTRA_STORE_IDS).orEmpty()
        intent.action = Intent.ACTION_MAIN
        if (notify) channel.invokeMethod("opened", null)
    }

    private companion object {
        const val REQUEST_CODE = 7102
    }
}
