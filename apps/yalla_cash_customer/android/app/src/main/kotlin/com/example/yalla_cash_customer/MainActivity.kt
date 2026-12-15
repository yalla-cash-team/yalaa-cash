package com.yallacash.app

import android.content.Intent
import com.yallacash.app.proximity.ProximityChannel
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var proximity: ProximityChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        proximity = ProximityChannel(this, flutterEngine.dartExecutor.binaryMessenger).also {
            it.onIntent(intent, notify = false)
        }
        PushTrayChannel(this, flutterEngine.dartExecutor.binaryMessenger)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        proximity?.onIntent(intent, notify = true)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        proximity?.onRequestPermissionsResult(requestCode)
    }
}
