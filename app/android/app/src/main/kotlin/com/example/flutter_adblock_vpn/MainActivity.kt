package com.example.flutter_adblock_vpn

import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "adblock/vpn"
    private val reqVpn = 100
    private var pendingResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        val prepare = VpnService.prepare(this)
                        if (prepare != null) {
                            pendingResult = result
                            @Suppress("DEPRECATION")
                            startActivityForResult(prepare, reqVpn)
                        } else {
                            startVpnService()
                            result.success(true)
                        }
                    }
                    "stop" -> {
                        stopService(Intent(this, AdBlockVpnService::class.java))
                        result.success(true)
                    }
                    "stats" -> result.success(
                        mapOf(
                            "running" to AdBlockVpnService.running,
                            "blocked" to AdBlockVpnService.blockedCount.get(),
                            "total" to AdBlockVpnService.totalCount.get(),
                            "accessibility" to AutoSkipService.connected,
                            "skipped" to AutoSkipService.skipped.get()
                        )
                    )
                    "openAccessibility" -> {
                        startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun startVpnService() {
        val i = Intent(this, AdBlockVpnService::class.java)
        if (Build.VERSION.SDK_INT >= 26) startForegroundService(i) else startService(i)
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == reqVpn) {
            val ok = resultCode == RESULT_OK
            if (ok) startVpnService()
            pendingResult?.success(ok)
            pendingResult = null
        } else {
            super.onActivityResult(requestCode, resultCode, data)
        }
    }
}
