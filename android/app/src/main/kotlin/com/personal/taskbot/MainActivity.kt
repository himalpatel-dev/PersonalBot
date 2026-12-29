package com.personal.taskbot

import android.content.ComponentName
import android.content.Intent
import android.net.Uri
import android.os.PowerManager
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/// Small bridge so the Flutter screen can check and open Android settings
/// that keep TaskBot running in the background (battery, vivo power manager).
class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "taskbot/system")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isIgnoringBatteryOptimizations" -> {
                        val pm = getSystemService(POWER_SERVICE) as PowerManager
                        result.success(pm.isIgnoringBatteryOptimizations(packageName))
                    }
                    "requestIgnoreBatteryOptimizations" -> {
                        // Shows Android's "Let TaskBot always run in background?" popup.
                        result.success(
                            tryStart(
                                Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS)
                                    .setData(Uri.parse("package:$packageName"))
                            ) || openAppInfo()
                        )
                    }
                    "openVivoBackgroundSettings" -> {
                        // vivo's "High background power consumption" screen.
                        // Not every vivo version has it, so fall back to App info.
                        val vivo = Intent().setComponent(
                            ComponentName(
                                "com.vivo.abe",
                                "com.vivo.applicationbehaviorengine.ui.ExcessivePowerManagerActivity"
                            )
                        )
                        result.success(tryStart(vivo) || openAppInfo())
                    }
                    "openAppInfo" -> result.success(openAppInfo())
                    "openUrl" -> result.success(
                        tryStart(Intent(Intent.ACTION_VIEW, Uri.parse(call.argument<String>("url") ?: "")))
                    )
                    else -> result.notImplemented()
                }
            }
    }

    private fun openAppInfo(): Boolean = tryStart(
        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
            .setData(Uri.parse("package:$packageName"))
    )

    private fun tryStart(intent: Intent): Boolean = try {
        startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        true
    } catch (e: Exception) {
        false
    }
}
