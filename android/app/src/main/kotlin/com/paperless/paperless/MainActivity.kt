package com.paperless.paperless

import android.content.pm.PackageManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.paperless.paperless/apk")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getApkPath" -> result.success(applicationInfo.sourceDir)
                    "getVersionName" -> {
                        val info = packageManager.getPackageInfo(
                            packageName,
                            PackageManager.PackageInfoFlags.of(0)
                        )
                        result.success(info.versionName ?: "0")
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
