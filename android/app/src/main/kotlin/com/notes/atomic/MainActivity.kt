package com.notes.atomic

import android.content.ComponentName
import android.content.pm.PackageManager
import android.os.Build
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
                val aliases = mapOf(
                    "light" to ComponentName(pkg, "$pkg.LauncherIconLight"),
                    "dark" to ComponentName(pkg, "$pkg.LauncherIconDark"),
                    "ember" to ComponentName(pkg, "$pkg.LauncherIconEmber"),
                    "obsidian" to ComponentName(pkg, "$pkg.LauncherIconObsidian"),
                )
                when (call.method) {
                    "getIcon" -> {
                        val active = aliases.entries.filter { (name, component) ->
                            iconEnabled(name, pm.getComponentEnabledSetting(component))
                        }
                        // Null lets Dart keep its saved preference if PackageManager
                        // cannot identify a single active choice.
                        result.success(active.singleOrNull()?.key)
                    }
                    "setIcon" -> {
                        val icon = call.argument<String>("icon")
                        if (icon == null || icon !in aliases) {
                            result.error("INVALID_ICON", "Unsupported app icon", null)
                            return@setMethodCallHandler
                        }
                        try {
                            applyLauncherIcon(pm, aliases, icon)
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("ICON_SWITCH_FAILED", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun iconEnabled(name: String, state: Int): Boolean =
        state == PackageManager.COMPONENT_ENABLED_STATE_ENABLED ||
            (name == "light" && state == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT)

    private fun applyLauncherIcon(
        pm: PackageManager,
        aliases: Map<String, ComponentName>,
        selected: String,
    ) {
        val states = aliases.mapValues { (_, component) -> pm.getComponentEnabledSetting(component) }
        val changes = aliases.entries
            .filter { (name, _) -> iconEnabled(name, states.getValue(name)) != (name == selected) }
            .sortedBy { (name, _) -> name != selected }
        if (changes.isEmpty()) return

        fun targetState(name: String) = if (name == selected) {
            PackageManager.COMPONENT_ENABLED_STATE_ENABLED
        } else {
            PackageManager.COMPONENT_ENABLED_STATE_DISABLED
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            pm.setComponentEnabledSettings(changes.map { (name, component) ->
                PackageManager.ComponentEnabledSetting(
                    component, targetState(name), PackageManager.DONT_KILL_APP
                )
            })
            return
        }

        // Older Android needs one change at a time. Enable the new alias first
        // to keep a launcher entry available through the entire transition.
        val applied = mutableListOf<Map.Entry<String, ComponentName>>()
        try {
            for (change in changes) {
                val (name, component) = change
                pm.setComponentEnabledSetting(component, targetState(name), PackageManager.DONT_KILL_APP)
                applied.add(change)
            }
        } catch (error: Exception) {
            for ((name, component) in applied.asReversed()) {
                runCatching {
                    pm.setComponentEnabledSetting(component, states.getValue(name), PackageManager.DONT_KILL_APP)
                }
            }
            throw error
        }
    }
}
