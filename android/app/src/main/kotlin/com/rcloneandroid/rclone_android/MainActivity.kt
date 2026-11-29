package com.rcloneandroid.rclone_android

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private lateinit var bridge: NativeBridge

    override fun onStart() {
        super.onStart()
        RcloneDaemon.setActivityVisible(this, true)
    }

    override fun onStop() {
        RcloneDaemon.setActivityVisible(this, false)
        super.onStop()
    }


    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        bridge = NativeBridge(this)
        bridge.attach(flutterEngine)
    }
}
