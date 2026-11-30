package com.orailnoor.privateagent

import android.app.role.RoleManager
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.graphics.PixelFormat
import android.graphics.Color
import android.view.Gravity
import android.view.WindowManager
import android.view.View
import android.widget.Button
import android.net.Uri

class MainActivity : FlutterActivity() {
    private val CHANNEL = "com.privateagent/accessibility"
    private var overlayView: View? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Phase 4 DEBUG-ONLY test hook: an API key passed as a launch
        // intent extra is kept in memory so Dart can pick it up. See
        // getDebugLiveApiKey below — release builds always answer null.
        intent?.getStringExtra("google_live_api_key")?.let {
            debugLiveApiKey = it
        }
        // Phase 5 item 8: launched by the default-assistant service
        // (long-press home) — Dart consumes this once on startup and
        // auto-connects Live with voice on.
        if (intent?.getBooleanExtra("assistant_launch", false) == true) {
            assistantLaunchPending = true
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        intent.getStringExtra("google_live_api_key")?.let {
            debugLiveApiKey = it
        }
        if (intent.getBooleanExtra("assistant_launch", false)) {
            assistantLaunchPending = true
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        registerAccessibilityChannel(flutterEngine, this)
        registerTelegramChannel(flutterEngine, this)
    }

    companion object {
        /// Phase 4 DEBUG-ONLY: Google Live API key injected via the
        /// `google_live_api_key` launch intent extra. Only ever read
        /// when BuildConfig.DEBUG is true; always null in release.
        @Volatile
        var debugLiveApiKey: String? = null

        /// Phase 5 item 8: set when the app was opened by the assistant
        /// service; consumed once by Dart (`consumeAssistantLaunch`).
        @Volatile
        var assistantLaunchPending: Boolean = false

        fun registerTelegramChannel(flutterEngine: FlutterEngine, context: android.content.Context) {
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.privateagent/telegram")
                .setMethodCallHandler { call, result ->
                    when (call.method) {
                        "startTelegramForeground" -> {
                            TelegramPollService.start(context)
                            result.success(true)
                        }
                        "stopTelegramForeground" -> {
                            TelegramPollService.stop(context)
                            result.success(true)
                        }
                        else -> result.notImplemented()
                    }
                }
        }

        fun registerAccessibilityChannel(flutterEngine: FlutterEngine, context: android.content.Context) {
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.privateagent/accessibility")
                .setMethodCallHandler { call, result ->
                    android.util.Log.d("RakibAssistantKotlin", "Received method call: ${call.method}")
                    when (call.method) {
                        "ping" -> result.success(true)

                        // Phase 4 DEBUG-ONLY test hook (docs/PHASE4_NOTES.md):
                        // returns the Google Live API key passed via the
                        // `google_live_api_key` launch intent extra, and
                        // ONLY in debug builds. In release builds this
                        // always returns null, so a release APK can never
                        // accept an injected key — there is no key UI and
                        // no other key path outside Settings.
                        "getDebugLiveApiKey" -> {
                            if (BuildConfig.DEBUG) {
                                result.success(debugLiveApiKey)
                            } else {
                                result.success(null)
                            }
                        }

                        // Phase 5 item 8: is Rakib Assistant the system
                        // default assistant? (RoleManager, API 29+; false
                        // below that — never faked.)
                        "isDefaultAssistant" -> {
                            var held = false
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                                try {
                                    val rm = context.getSystemService(Context.ROLE_SERVICE) as RoleManager
                                    held = rm.isRoleHeld(RoleManager.ROLE_ASSISTANT)
                                } catch (_: Exception) {}
                            }
                            result.success(held)
                        }

                        // Phase 5 item 8: open the system voice-input
                        // settings where the user picks the default
                        // assistant (the app cannot set itself).
                        "openVoiceInputSettings" -> {
                            val intent = Intent(Settings.ACTION_VOICE_INPUT_SETTINGS)
                            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            context.startActivity(intent)
                            result.success(true)
                        }

                        // Phase 5 item 9: all-files access (File Manager).
                        "isAllFilesAccessGranted" -> {
                            val granted = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                                Environment.isExternalStorageManager()
                            } else {
                                true
                            }
                            result.success(granted)
                        }
                        "openAllFilesSettings" -> {
                            val intent = Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION)
                            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            try {
                                context.startActivity(intent)
                            } catch (_: Exception) {
                                val fallback = Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION, Uri.parse("package:${context.packageName}"))
                                fallback.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                context.startActivity(fallback)
                            }
                            result.success(true)
                        }

                        // Phase 5 item 6: Always-on Live foreground service.
                        "startLiveForeground" -> {
                            LiveForegroundService.start(context)
                            result.success(true)
                        }
                        "stopLiveForeground" -> {
                            LiveForegroundService.stop(context)
                            result.success(true)
                        }

                        // Phase 5 item 8: consume the assistant-launch flag.
                        "consumeAssistantLaunch" -> {
                            val pending = assistantLaunchPending
                            assistantLaunchPending = false
                            result.success(pending)
                        }

                        // Phase 2: minimise-to-bubble. The Dart side shows
                        // the overlay and then backgrounds this activity so
                        // the bubble is actually visible; without this the
                        // app stayed in front and the bubble never appeared.
                        "moveTaskToBack" -> {
                            val activity = context as? android.app.Activity
                            if (activity != null) {
                                activity.moveTaskToBack(true)
                                result.success(true)
                            } else {
                                result.error("NO_ACTIVITY", "No activity to background", null)
                            }
                        }

                        "logToNative" -> {
                            val msg = call.argument<String>("message") ?: ""
                            android.util.Log.d("RakibAssistantDart", msg)
                            result.success(true)
                        }

                        "isServiceRunning" -> {
                            result.success(AgentAccessibilityService.isRunning())
                        }

                        "checkOverlayPermission" -> {
                            result.success(Settings.canDrawOverlays(context))
                        }

                        "requestOverlayPermission" -> {
                            val intent = Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:${context.packageName}"))
                            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            context.startActivity(intent)
                            result.success(true)
                        }

                        "showMacroOverlay" -> {
                            // Macro overlay requires an Activity context, so we just ignore or return error if called from background
                            result.error("NOT_SUPPORTED", "Macro overlay not supported from background", null)
                        }

                        "hideMacroOverlay" -> {
                            result.success(true)
                        }

                        "openAccessibilitySettings" -> {
                            val intent = Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)
                            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            context.startActivity(intent)
                            result.success(true)
                        }

                        "dumpScreen" -> {
                            val service = AgentAccessibilityService.instance
                            if (service == null) {
                                result.error("SERVICE_NOT_RUNNING", "Accessibility service is not running", null)
                            } else {
                                val nodes = service.dumpScreen()
                                result.success(nodes)
                            }
                        }


                        "findNodeAt" -> {
                            val x = call.argument<Double>("x")?.toInt() ?: 0
                            val y = call.argument<Double>("y")?.toInt() ?: 0
                            val service = AgentAccessibilityService.instance
                            if (service == null) {
                                result.error("SERVICE_NOT_RUNNING", "Accessibility service is not running", null)
                            } else {
                                result.success(service.findNodeAt(x, y))
                            }
                        }

                        "clickByText" -> {
                            val text = call.argument<String>("text") ?: ""
                            val service = AgentAccessibilityService.instance
                            if (service == null) {
                                result.error("SERVICE_NOT_RUNNING", "Accessibility service is not running", null)
                            } else {
                                result.success(service.clickByText(text))
                            }
                        }

                        "clickAt" -> {
                            val x = call.argument<Double>("x")?.toFloat() ?: 0f
                            val y = call.argument<Double>("y")?.toFloat() ?: 0f
                            val service = AgentAccessibilityService.instance
                            if (service == null) {
                                result.error("SERVICE_NOT_RUNNING", "Accessibility service is not running", null)
                            } else {
                                result.success(service.clickAtCoordinates(x, y))
                            }
                        }

                        "typeText" -> {
                            val text = call.argument<String>("text") ?: ""
                            val hint = call.argument<String>("fieldHint")
                            val service = AgentAccessibilityService.instance
                            if (service == null) {
                                result.error("SERVICE_NOT_RUNNING", "Accessibility service is not running", null)
                            } else {
                                result.success(service.typeText(text, hint))
                            }
                        }

                        "pressEnter" -> {
                            val service = AgentAccessibilityService.instance
                            if (service == null) {
                                result.error("SERVICE_NOT_RUNNING", "Accessibility service is not running", null)
                            } else {
                                result.success(service.pressEnter())
                            }
                        }

                        "scroll" -> {
                            val direction = call.argument<String>("direction") ?: "down"
                            val target = call.argument<String>("target")
                            val service = AgentAccessibilityService.instance
                            if (service == null) {
                                result.error("SERVICE_NOT_RUNNING", "Accessibility service is not running", null)
                            } else {
                                result.success(service.scroll(direction, target))
                            }
                        }

                        "showToast" -> {
                            val message = call.argument<String>("message") ?: ""
                            android.widget.Toast.makeText(context, message, android.widget.Toast.LENGTH_SHORT).show()
                            result.success(true)
                        }

                        "swipe" -> {
                            val startX = call.argument<Double>("startX")?.toFloat() ?: 0f
                            val startY = call.argument<Double>("startY")?.toFloat() ?: 0f
                            val endX = call.argument<Double>("endX")?.toFloat() ?: 0f
                            val endY = call.argument<Double>("endY")?.toFloat() ?: 0f
                            val service = AgentAccessibilityService.instance
                            if (service == null) {
                                result.error("SERVICE_NOT_RUNNING", "Accessibility service is not running", null)
                            } else {
                                result.success(service.swipe(startX, startY, endX, endY))
                            }
                        }

                        "pressBack" -> {
                            val service = AgentAccessibilityService.instance
                            if (service == null) {
                                result.error("SERVICE_NOT_RUNNING", "Accessibility service is not running", null)
                            } else {
                                result.success(service.pressBack())
                            }
                        }

                        "pressHome" -> {
                            val service = AgentAccessibilityService.instance
                            if (service == null) {
                                result.error("SERVICE_NOT_RUNNING", "Accessibility service is not running", null)
                            } else {
                                result.success(service.pressHome())
                            }
                        }

                        "openNotifications" -> {
                            val service = AgentAccessibilityService.instance
                            if (service == null) {
                                result.error("SERVICE_NOT_RUNNING", "Accessibility service is not running", null)
                            } else {
                                result.success(service.openNotifications())
                            }
                        }

                        "getCurrentPackage" -> {
                            val service = AgentAccessibilityService.instance
                            if (service == null) {
                                result.error("SERVICE_NOT_RUNNING", "Accessibility service is not running", null)
                            } else {
                                result.success(service.getCurrentPackage())
                            }
                        }

                        else -> result.notImplemented()
                    }
                }
        }
    }
}

class BackgroundEngineReceiver : android.content.BroadcastReceiver() {
    override fun onReceive(context: android.content.Context, intent: android.content.Intent) {
        val engine = io.flutter.embedding.engine.FlutterEngineCache
            .getInstance()
            .get("myCachedEngine")
        if (engine == null) {
            android.util.Log.e("RakibAssistant", "Background engine myCachedEngine was not found (overlay plugin has not attached yet)")
            return
        }

        android.util.Log.d(
            "RakibAssistant",
            "Registering accessibility channel on myCachedEngine " +
                "(engine=${System.identityHashCode(engine)}, " +
                "dartExecuting=${engine.dartExecutor.isExecutingDart})"
        )
        MainActivity.registerAccessibilityChannel(engine, context.applicationContext)
    }
}
