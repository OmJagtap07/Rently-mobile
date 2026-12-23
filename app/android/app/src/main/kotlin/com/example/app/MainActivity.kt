package com.omjagtap.rently

import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "com.rently/payment_apps"
    private val knownUpiPackages = listOf(
        "com.google.android.apps.nbu.paisa.user",
        "com.phonepe.app",
        "net.one97.paytm",
        "in.org.npci.upiapp",
        "in.amazon.mShop.android.shopping",
        "com.dreamplug.androidapp",
        "com.mobikwik_new",
        "com.freecharge.android",
    )

    private data class PaymentApp(
        val name: String,
        val packageName: String,
    )

    private fun getInstalledPaymentApps(): List<PaymentApp> {
        val upiHandlerQuery = Intent(
            Intent.ACTION_VIEW,
            Uri.parse("upi://pay"),
        ).addCategory(Intent.CATEGORY_DEFAULT)
        val intentHandlers = packageManager
            .queryIntentActivities(upiHandlerQuery, PackageManager.MATCH_DEFAULT_ONLY)
            .mapNotNull { handler ->
                val packageName = handler.activityInfo.packageName
                if (packageManager.getLaunchIntentForPackage(packageName) == null) {
                    null
                } else {
                    PaymentApp(
                        name = handler.loadLabel(packageManager).toString(),
                        packageName = packageName,
                    )
                }
            }
        val knownInstalledApps = knownUpiPackages.mapNotNull { packageName ->
            try {
                val appInfo = packageManager.getApplicationInfo(packageName, 0)
                if (packageManager.getLaunchIntentForPackage(packageName) == null) {
                    null
                } else {
                    PaymentApp(
                        name = packageManager.getApplicationLabel(appInfo).toString(),
                        packageName = packageName,
                    )
                }
            } catch (_: PackageManager.NameNotFoundException) {
                null
            }
        }
        return (intentHandlers + knownInstalledApps)
            .distinctBy { it.packageName }
            .sortedBy { it.name.lowercase() }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            channelName,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getInstalledPaymentApps" -> {
                    result.success(
                        getInstalledPaymentApps().map { app ->
                            mapOf(
                                "name" to app.name,
                                "packageName" to app.packageName,
                            )
                        },
                    )
                }

                "openPaymentApp" -> {
                    val packageName = call.argument<String>("packageName")
                    val isSupported = getInstalledPaymentApps().any {
                        it.packageName == packageName
                    }
                    val launchIntent = if (isSupported && packageName != null) {
                        packageManager.getLaunchIntentForPackage(packageName)
                    } else {
                        null
                    }
                    if (launchIntent == null) {
                        result.success(false)
                    } else {
                        try {
                            launchIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(launchIntent)
                            result.success(true)
                        } catch (_: ActivityNotFoundException) {
                            result.success(false)
                        }
                    }
                }

                else -> result.notImplemented()
            }
        }
    }
}
