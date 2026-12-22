package com.marinersgroup.bridge_one

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// A fragment activity: the fingerprint prompt (local_auth) needs one.
class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Secure mode for screens where a password is typed (see lib/core/secure_screen.dart).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bridge_one/secure_screen")
            .setMethodCallHandler { call, result ->
                if (call.method == "setSecure") {
                    val on = call.arguments as? Boolean ?: false
                    // No screenshots, no screen recording, blank card in recent apps.
                    if (on) {
                        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    }
                    // Drop touches that reach us through another app's overlay (tapjacking).
                    window.decorView.filterTouchesWhenObscured = on
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
        // Battery optimization (see lib/core/battery.dart): phones that stop background work
        // would end Day In tracking. "ignoring" asks whether this app is exempt; "request" asks the
        // person to exempt it, or opens the list of apps when the phone has no such prompt.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bridge_one/battery")
            .setMethodCallHandler { call, result ->
                val power = getSystemService(Context.POWER_SERVICE) as PowerManager
                when (call.method) {
                    "ignoring" -> result.success(Build.VERSION.SDK_INT < Build.VERSION_CODES.M || power.isIgnoringBatteryOptimizations(packageName))
                    "request" -> {
                        try {
                            startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName")))
                        } catch (e: Exception) {
                            try {
                                startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                            } catch (_: Exception) {
                            }
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
