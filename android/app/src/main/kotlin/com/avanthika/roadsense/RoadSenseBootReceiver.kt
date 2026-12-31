package com.avanthika.roadsense

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class RoadSenseBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action
        if (action != Intent.ACTION_BOOT_COMPLETED &&
            action != Intent.ACTION_MY_PACKAGE_REPLACED
        ) {
            return
        }
        if (RoadSenseTrackingService.isEnabled(context) &&
            RoadSenseTrackingService.hasLocationPermission(context)
        ) {
            try {
                RoadSenseTrackingService.start(context)
            } catch (_: Exception) {
                // On Android 12+ background start restrictions may defer start until next app open.
            }
        }
    }
}
