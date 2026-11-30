package com.mifinanza.finanzas_hogar_app

import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "com.mifinanza.finanzas_hogar_app/quick_actions"
    private var quickActionChannel: MethodChannel? = null
    private var pendingQuickAction: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        quickActionChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .also { channel ->
                channel.setMethodCallHandler { call, result ->
                    if (call.method == "getInitialQuickAction") {
                        result.success(pendingQuickAction ?: intent?.getStringExtra("quick_action"))
                        pendingQuickAction = null
                    } else {
                        result.notImplemented()
                    }
                }
            }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        pendingQuickAction = intent?.getStringExtra("quick_action")
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val action = intent.getStringExtra("quick_action") ?: return
        pendingQuickAction = action
        quickActionChannel?.invokeMethod("quickAction", action)
    }
}
