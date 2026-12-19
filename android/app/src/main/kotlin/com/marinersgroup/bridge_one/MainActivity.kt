package com.marinersgroup.bridge_one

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
    }
}
