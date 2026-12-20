package com.baidupcs.baidupcs_app

import android.os.Bundle
import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private lateinit var storageBridge: AndroidStorageBridge

    override fun onCreate(savedInstanceState: Bundle?) {
        // Register ActivityResult launchers before the activity reaches STARTED.
        storageBridge = AndroidStorageBridge(this)
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            AndroidStorageBridge.CHANNEL,
        ).setMethodCallHandler(storageBridge)
    }

    override fun onDestroy() {
        if (::storageBridge.isInitialized) {
            storageBridge.dispose()
        }
        super.onDestroy()
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (::storageBridge.isInitialized &&
            storageBridge.onActivityResult(requestCode, resultCode, data)
        ) {
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (::storageBridge.isInitialized &&
            storageBridge.onRequestPermissionsResult(requestCode, permissions, grantResults)
        ) {
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }
}
