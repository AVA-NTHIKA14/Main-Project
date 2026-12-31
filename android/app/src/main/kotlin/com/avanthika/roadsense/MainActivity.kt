package com.avanthika.roadsense

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.app.ActivityCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "com.avanthika.roadsense/tracking"
    private var pendingBgLocationResult: MethodChannel.Result? = null
    private var pendingNotificationResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startService" -> {
                        val userId = call.argument<String>("userId")
                        if (!RoadSenseTrackingService.hasLocationPermission(this)) {
                            result.success(false)
                        } else {
                            RoadSenseTrackingService.start(this, userId)
                            result.success(true)
                        }
                    }

                    "stopService" -> {
                        RoadSenseTrackingService.stop(this)
                        result.success(true)
                    }

                    "getStatus" -> {
                        result.success(RoadSenseTrackingService.statusMap(this))
                    }

                    "readQueuedSamples" -> {
                        val limit = call.argument<Int>("limit") ?: 200
                        result.success(RoadSenseTrackingService.readQueuedSamples(this, limit))
                    }

                    "clearQueue" -> {
                        RoadSenseTrackingService.clearQueue(this)
                        result.success(true)
                    }

                    "requestNotificationPermission" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            if (RoadSenseTrackingService.hasNotificationPermission(this)) {
                                result.success(true)
                            } else {
                                pendingNotificationResult = result
                                ActivityCompat.requestPermissions(
                                    this,
                                    arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                                    REQ_NOTIFICATIONS,
                                )
                            }
                        } else {
                            result.success(true)
                        }
                    }

                    "requestBackgroundLocationPermission" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                            if (!RoadSenseTrackingService.hasLocationPermission(this)) {
                                result.success(false)
                            } else if (RoadSenseTrackingService.hasBackgroundLocationPermission(this)) {
                                result.success(true)
                            } else {
                                pendingBgLocationResult = result
                                ActivityCompat.requestPermissions(
                                    this,
                                    arrayOf(Manifest.permission.ACCESS_BACKGROUND_LOCATION),
                                    REQ_BACKGROUND_LOCATION,
                                )
                            }
                        } else {
                            result.success(RoadSenseTrackingService.hasLocationPermission(this))
                        }
                    }

                    "openAppSettings" -> {
                        val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                            data = Uri.fromParts("package", packageName, null)
                        }
                        startActivity(intent)
                        result.success(true)
                    }

                    else -> result.notImplemented()
                }
            }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
        when (requestCode) {
            REQ_BACKGROUND_LOCATION -> {
                pendingBgLocationResult?.success(granted)
                pendingBgLocationResult = null
            }
            REQ_NOTIFICATIONS -> {
                pendingNotificationResult?.success(granted)
                pendingNotificationResult = null
            }
        }
    }

    companion object {
        private const val REQ_BACKGROUND_LOCATION = 4001
        private const val REQ_NOTIFICATIONS = 4002
    }
}
