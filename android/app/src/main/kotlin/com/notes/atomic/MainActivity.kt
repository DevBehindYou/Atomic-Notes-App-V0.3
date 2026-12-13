package com.notes.atomic

import android.content.ComponentName
import android.content.pm.PackageManager
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // "No screenshots": FLAG_SECURE blocks screenshots and screen recording of this
        // window and blanks its preview in the recent-apps switcher.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.notes.atomic/screen")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setSecure" -> {
                        val secure = call.argument<Boolean>("secure") ?: false
                        runOnUiThread {
                            if (secure) {
                                window.setFlags(
                                    WindowManager.LayoutParams.FLAG_SECURE,
                                    WindowManager.LayoutParams.FLAG_SECURE
                                )
                            } else {
                                window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                            }
                            result.success(null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.notes.atomic/app_icon")
            .setMethodCallHandler { call, result ->
                val pm = applicationContext.packageManager
                val pkg = applicationContext.packageName
                val light = ComponentName(pkg, "$pkg.LauncherIconLight")
                val dark = ComponentName(pkg, "$pkg.LauncherIconDark")
                when (call.method) {
                    "getIcon" -> {
                        val darkEnabled =
                            pm.getComponentEnabledSetting(dark) == PackageManager.COMPONENT_ENABLED_STATE_ENABLED
                        result.success(if (darkEnabled) "dark" else "light")
                    }
                    "setIcon" -> {
                        val icon = call.argument<String>("icon")
                        if (icon != "light" && icon != "dark") {
                            result.error("INVALID_ICON", "Unsupported app icon: $icon", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val enable = if (icon == "dark") dark else light
                            val disable = if (icon == "dark") light else dark
                            val enableState = pm.getComponentEnabledSetting(enable)
                            val disableState = pm.getComponentEnabledSetting(disable)
                            val alreadyEnabled =
                                enableState == PackageManager.COMPONENT_ENABLED_STATE_ENABLED ||
                                    (icon == "light" && enableState == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT)
                            val alreadyDisabled =
                                disableState == PackageManager.COMPONENT_ENABLED_STATE_DISABLED ||
                                    (icon == "light" && disableState == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT)
                            if (!alreadyEnabled || !alreadyDisabled) {
                                // Enable the destination alias before disabling the active one
                                // so the launcher never sees zero entrypoints during the toggle.
                                pm.setComponentEnabledSetting(
                                    enable,
                                    PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
                                    PackageManager.DONT_KILL_APP
                                )
                                pm.setComponentEnabledSetting(
                                    disable,
                                    PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                                    PackageManager.DONT_KILL_APP
                                )
                            }
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("ICON_SWITCH_FAILED", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
