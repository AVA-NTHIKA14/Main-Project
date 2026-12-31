package com.avanthika.roadsense

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import org.json.JSONObject
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import kotlin.math.sqrt

class RoadSenseTrackingService : Service(), SensorEventListener, LocationListener {

    private var sensorManager: SensorManager? = null
    private var locationManager: LocationManager? = null
    private var wakeLock: PowerManager.WakeLock? = null

    private var latestAccel = FloatArray(3)
    private var latestGyro = FloatArray(3)
    private var latestAccelTimestampNs: Long = 0L
    private var latestGyroTimestampNs: Long = 0L
    private var latestAccelWallMs: Long = 0L
    private var latestGyroWallMs: Long = 0L
    private var hasAccel = false
    private var hasGyro = false
    private var latestLocation: Location? = null
    private var previousLocation: Location? = null
    private var latestSpeedMps: Double = 0.0

    private var isTraveling = false
    private var currentTripId: String = ""
    private var lastMovingAtMs: Long = 0L
    private var lastSampleWriteMs: Long = 0L
    private var lastNotificationUpdateMs: Long = 0L
    private var userId: String = ""

    private val isoFormat = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US).apply {
        timeZone = TimeZone.getTimeZone("UTC")
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        sensorManager = getSystemService(Context.SENSOR_SERVICE) as SensorManager
        locationManager = getSystemService(Context.LOCATION_SERVICE) as LocationManager
        createNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val action = intent?.action
        if (action == ACTION_STOP) {
            setTrackingEnabled(this, false)
            stopSelf()
            return START_NOT_STICKY
        }

        if (!hasLocationPermission(this)) {
            setRunningState(this, false)
            stopSelf()
            return START_NOT_STICKY
        }

        val prefs = prefs(this)
        val incomingUserId = intent?.getStringExtra(EXTRA_USER_ID)
        if (!incomingUserId.isNullOrBlank()) {
            userId = incomingUserId
            prefs.edit().putString(KEY_USER_ID, userId).apply()
        } else {
            userId = prefs.getString(KEY_USER_ID, "") ?: ""
        }

        setTrackingEnabled(this, true)
        setRunningState(this, true)

        startAsForeground(buildNotification("Monitoring road conditions"))
        acquireWakeLock()
        registerSensors()
        registerLocationUpdates()

        return START_STICKY
    }

    override fun onDestroy() {
        unregisterSensors()
        unregisterLocationUpdates()
        releaseWakeLock()
        setRunningState(this, false)
        setTravelingState(this, false)
        super.onDestroy()
    }

    private fun startAsForeground(notification: Notification) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val channel = NotificationChannel(
                CHANNEL_ID,
                "RoadSense Background Sensing",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "Collects motion and location data while you travel to detect road hazards."
                setShowBadge(false)
            }
            manager.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(text: String): Notification {
        val launchIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val contentIntent = PendingIntent.getActivity(
            this,
            0,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val stopIntent = Intent(this, RoadSenseTrackingService::class.java).apply {
            action = ACTION_STOP
        }
        val stopPendingIntent = PendingIntent.getService(
            this,
            1,
            stopIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("RoadSense Active")
            .setContentText(text)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setContentIntent(contentIntent)
            .addAction(0, "Pause", stopPendingIntent)
            .build()
    }

    private fun updateNotification(text: String) {
        val now = System.currentTimeMillis()
        if (now - lastNotificationUpdateMs < 5000L) return
        lastNotificationUpdateMs = now
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.notify(NOTIFICATION_ID, buildNotification(text))
    }

    private fun acquireWakeLock() {
        if (wakeLock?.isHeld == true) return
        val powerManager = getSystemService(Context.POWER_SERVICE) as PowerManager
        wakeLock = powerManager.newWakeLock(
            PowerManager.PARTIAL_WAKE_LOCK,
            "RoadSense::BackgroundTrackingWakeLock",
        ).apply {
            setReferenceCounted(false)
            acquire()
        }
    }

    private fun releaseWakeLock() {
        try {
            if (wakeLock?.isHeld == true) {
                wakeLock?.release()
            }
        } catch (_: Exception) {
        }
        wakeLock = null
    }

    private fun registerSensors() {
        val sm = sensorManager ?: return
        sm.unregisterListener(this)
        sm.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)?.let { accel ->
            sm.registerListener(this, accel, SensorManager.SENSOR_DELAY_GAME)
        }
        sm.getDefaultSensor(Sensor.TYPE_GYROSCOPE)?.let { gyro ->
            sm.registerListener(this, gyro, SensorManager.SENSOR_DELAY_GAME)
        }
    }

    private fun unregisterSensors() {
        sensorManager?.unregisterListener(this)
    }

    private fun registerLocationUpdates() {
        val lm = locationManager ?: return
        if (!hasLocationPermission(this)) return
        try {
            lm.removeUpdates(this)
            if (lm.isProviderEnabled(LocationManager.GPS_PROVIDER)) {
                lm.requestLocationUpdates(
                    LocationManager.GPS_PROVIDER,
                    2000L,
                    2f,
                    this,
                    Looper.getMainLooper(),
                )
            }
            if (lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER)) {
                lm.requestLocationUpdates(
                    LocationManager.NETWORK_PROVIDER,
                    5000L,
                    5f,
                    this,
                    Looper.getMainLooper(),
                )
            }
            val lastGps = lm.getLastKnownLocation(LocationManager.GPS_PROVIDER)
            val lastNet = lm.getLastKnownLocation(LocationManager.NETWORK_PROVIDER)
            val best = when {
                lastGps != null && lastNet != null -> if (lastGps.time >= lastNet.time) lastGps else lastNet
                lastGps != null -> lastGps
                else -> lastNet
            }
            if (best != null) {
                onLocationChanged(best)
            }
        } catch (_: SecurityException) {
            stopSelf()
        } catch (_: Exception) {
        }
    }

    private fun unregisterLocationUpdates() {
        try {
            locationManager?.removeUpdates(this)
        } catch (_: Exception) {
        }
    }

    override fun onLocationChanged(location: Location) {
        val now = System.currentTimeMillis()
        val computedSpeedMps = computeSpeedMps(location)
        previousLocation = latestLocation
        latestLocation = location
        latestSpeedMps = computedSpeedMps

        val moving = computedSpeedMps >= TRAVEL_SPEED_THRESHOLD_MPS
        if (moving) {
            lastMovingAtMs = now
            if (!isTraveling) {
                isTraveling = true
                currentTripId = "trip-$now"
                prefs(this).edit()
                    .putBoolean(KEY_TRAVELING, true)
                    .putString(KEY_TRIP_ID, currentTripId)
                    .apply()
            }
        } else if (isTraveling && now - lastMovingAtMs > STATIONARY_COOLDOWN_MS) {
            isTraveling = false
            prefs(this).edit().putBoolean(KEY_TRAVELING, false).apply()
        }

        prefs(this).edit()
            .putString(KEY_LAST_LAT, location.latitude.toString())
            .putString(KEY_LAST_LNG, location.longitude.toString())
            .putString(KEY_LAST_SPEED, computedSpeedMps.toString())
            .putString(KEY_LAST_ACCURACY, location.accuracy.toString())
            .putLong(KEY_LAST_TIMESTAMP, location.time.takeIf { it > 0L } ?: now)
            .apply()

        maybePersistSample(now, computedSpeedMps, force = moving || lastSampleWriteMs == 0L)
    }

    private fun computeSpeedMps(location: Location): Double {
        if (location.hasSpeed() && location.speed >= 0f) {
            return location.speed.toDouble()
        }
        val prev = previousLocation ?: return 0.0
        val dtSec = (location.time - prev.time) / 1000.0
        if (dtSec <= 0.0 || dtSec > 120.0) return 0.0
        return location.distanceTo(prev) / dtSec
    }

    override fun onSensorChanged(event: SensorEvent) {
        val nowWallMs = System.currentTimeMillis()
        val nowElapsedNs = SystemClock.elapsedRealtimeNanos()
        val eventWallMs = nowWallMs - ((nowElapsedNs - event.timestamp) / 1_000_000L)

        when (event.sensor.type) {
            Sensor.TYPE_ACCELEROMETER -> {
                latestAccel[0] = event.values[0]
                latestAccel[1] = event.values[1]
                latestAccel[2] = event.values[2]
                latestAccelTimestampNs = event.timestamp
                latestAccelWallMs = eventWallMs
                hasAccel = true
            }
            Sensor.TYPE_GYROSCOPE -> {
                latestGyro[0] = event.values[0]
                latestGyro[1] = event.values[1]
                latestGyro[2] = event.values[2]
                latestGyroTimestampNs = event.timestamp
                latestGyroWallMs = eventWallMs
                hasGyro = true
            }
            else -> return
        }

        val loc = latestLocation ?: return
        val accelMag = sqrt(
            latestAccel[0] * latestAccel[0] +
                latestAccel[1] * latestAccel[1] +
                latestAccel[2] * latestAccel[2],
        )
        val isAnomalySpike = accelMag > 13.0f || accelMag < 6.5f
        maybePersistSample(nowWallMs, latestSpeedMps, force = isAnomalySpike)
    }

    private fun maybePersistSample(nowMs: Long, speedMps: Double, force: Boolean) {
        val loc = latestLocation ?: return
        if (!hasAccel && !hasGyro) return

        val minIntervalMs = when {
            force && isTraveling -> 200L
            force -> 500L
            isTraveling -> 1000L
            else -> 15000L
        }
        if (nowMs - lastSampleWriteMs < minIntervalMs) return
        lastSampleWriteMs = nowMs

        val tripId = currentTripId.ifBlank { "bg-${nowMs / 3600000L}" }
        val sample = JSONObject().apply {
            put("id", "$tripId-$nowMs")
            put("tripId", tripId)
            put("userId", userId)
            put("timestamp", isoFormat.format(Date(nowMs)))
            put("traveling", isTraveling)
            put("ax", latestAccel[0].toDouble())
            put("ay", latestAccel[1].toDouble())
            put("az", latestAccel[2].toDouble())
            put("accelTimestampNs", latestAccelTimestampNs)
            if (latestAccelWallMs > 0L) {
                put("accelTimestamp", isoFormat.format(Date(latestAccelWallMs)))
            }
            put("gx", latestGyro[0].toDouble())
            put("gy", latestGyro[1].toDouble())
            put("gz", latestGyro[2].toDouble())
            put("gyroTimestampNs", latestGyroTimestampNs)
            if (latestGyroWallMs > 0L) {
                put("gyroTimestamp", isoFormat.format(Date(latestGyroWallMs)))
            }
            put("latitude", loc.latitude)
            put("longitude", loc.longitude)
            put("altitude", if (loc.hasAltitude()) loc.altitude else JSONObject.NULL)
            put("accuracy", loc.accuracy.toDouble())
            put("speedMps", speedMps)
        }

        appendSampleLine(this, sample.toString())

        val prefs = prefs(this)
        val totalCount = prefs.getLong(KEY_SAMPLE_COUNT, 0L) + 1L
        prefs.edit().putLong(KEY_SAMPLE_COUNT, totalCount).apply()

        val speedKmh = String.format(Locale.US, "%.1f", speedMps * 3.6)
        val statusText = if (isTraveling) {
            "Traveling · $speedKmh km/h · $totalCount samples"
        } else {
            "Waiting for travel · $totalCount samples recorded"
        }
        updateNotification(statusText)
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}

    @Deprecated("Deprecated in Java")
    override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}

    companion object {
        const val ACTION_START = "com.avanthika.roadsense.action.START_TRACKING"
        const val ACTION_STOP = "com.avanthika.roadsense.action.STOP_TRACKING"
        const val EXTRA_USER_ID = "user_id"

        private const val CHANNEL_ID = "roadsense_tracking"
        private const val NOTIFICATION_ID = 1001
        private const val PREFS_NAME = "roadsense_tracking_prefs"
        private const val QUEUE_FILE_NAME = "roadsense_bg_queue.jsonl"
        private const val MAX_QUEUE_LINES = 5000

        private const val TRAVEL_SPEED_THRESHOLD_MPS = 1.5
        private const val STATIONARY_COOLDOWN_MS = 120_000L

        const val KEY_ENABLED = "enabled"
        const val KEY_RUNNING = "running"
        const val KEY_TRAVELING = "traveling"
        const val KEY_USER_ID = "user_id"
        const val KEY_TRIP_ID = "trip_id"
        const val KEY_SAMPLE_COUNT = "sample_count"
        const val KEY_LAST_LAT = "last_lat"
        const val KEY_LAST_LNG = "last_lng"
        const val KEY_LAST_SPEED = "last_speed"
        const val KEY_LAST_ACCURACY = "last_accuracy"
        const val KEY_LAST_TIMESTAMP = "last_timestamp"

        private val fileLock = Any()

        fun prefs(context: Context) =
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

        fun queueFile(context: Context): File = File(context.filesDir, QUEUE_FILE_NAME)

        fun isEnabled(context: Context): Boolean =
            prefs(context).getBoolean(KEY_ENABLED, true)

        fun setTrackingEnabled(context: Context, enabled: Boolean) {
            prefs(context).edit().putBoolean(KEY_ENABLED, enabled).apply()
        }

        private fun setRunningState(context: Context, running: Boolean) {
            prefs(context).edit().putBoolean(KEY_RUNNING, running).apply()
        }

        private fun setTravelingState(context: Context, traveling: Boolean) {
            prefs(context).edit().putBoolean(KEY_TRAVELING, traveling).apply()
        }

        fun hasLocationPermission(context: Context): Boolean {
            val fine = ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.ACCESS_FINE_LOCATION,
            ) == PackageManager.PERMISSION_GRANTED
            val coarse = ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.ACCESS_COARSE_LOCATION,
            ) == PackageManager.PERMISSION_GRANTED
            return fine || coarse
        }

        fun hasBackgroundLocationPermission(context: Context): Boolean {
            return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                ContextCompat.checkSelfPermission(
                    context,
                    Manifest.permission.ACCESS_BACKGROUND_LOCATION,
                ) == PackageManager.PERMISSION_GRANTED
            } else {
                hasLocationPermission(context)
            }
        }

        fun hasNotificationPermission(context: Context): Boolean {
            return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                ContextCompat.checkSelfPermission(
                    context,
                    Manifest.permission.POST_NOTIFICATIONS,
                ) == PackageManager.PERMISSION_GRANTED
            } else {
                true
            }
        }

        fun start(context: Context, userId: String? = null) {
            val intent = Intent(context, RoadSenseTrackingService::class.java).apply {
                action = ACTION_START
                if (!userId.isNullOrBlank()) putExtra(EXTRA_USER_ID, userId)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun stop(context: Context) {
            setTrackingEnabled(context, false)
            val intent = Intent(context, RoadSenseTrackingService::class.java).apply {
                action = ACTION_STOP
            }
            context.stopService(intent)
            setRunningState(context, false)
            setTravelingState(context, false)
        }

        fun appendSampleLine(context: Context, line: String) {
            synchronized(fileLock) {
                try {
                    val file = queueFile(context)
                    file.appendText("$line\n")
                    // Bound rolling disk usage if samples accumulate offline.
                    val lines = file.readLines()
                    if (lines.size > MAX_QUEUE_LINES) {
                        file.writeText(lines.takeLast(MAX_QUEUE_LINES).joinToString("\n") + "\n")
                    }
                } catch (_: Exception) {
                }
            }
        }

        fun readQueuedSamples(context: Context, limit: Int = 200): List<Map<String, Any?>> {
            synchronized(fileLock) {
                val file = queueFile(context)
                if (!file.exists()) return emptyList()
                return try {
                    file.readLines()
                        .asSequence()
                        .filter { it.isNotBlank() }
                        .toList()
                        .takeLast(limit)
                        .mapNotNull { line ->
                            try {
                                val obj = JSONObject(line)
                                val map = HashMap<String, Any?>()
                                val keys = obj.keys()
                                while (keys.hasNext()) {
                                    val key = keys.next()
                                    val value = obj.get(key)
                                    map[key] = if (value == JSONObject.NULL) null else value
                                }
                                map
                            } catch (_: Exception) {
                                null
                            }
                        }
                } catch (_: Exception) {
                    emptyList()
                }
            }
        }

        fun queuedCount(context: Context): Int {
            synchronized(fileLock) {
                val file = queueFile(context)
                if (!file.exists()) return 0
                return try {
                    file.useLines { lines -> lines.count { it.isNotBlank() } }
                } catch (_: Exception) {
                    0
                }
            }
        }

        fun clearQueue(context: Context) {
            synchronized(fileLock) {
                try {
                    val file = queueFile(context)
                    if (file.exists()) file.writeText("")
                } catch (_: Exception) {
                }
            }
        }

        fun statusMap(context: Context): Map<String, Any?> {
            val p = prefs(context)
            return mapOf(
                "running" to p.getBoolean(KEY_RUNNING, false),
                "enabled" to p.getBoolean(KEY_ENABLED, true),
                "traveling" to p.getBoolean(KEY_TRAVELING, false),
                "tripId" to (p.getString(KEY_TRIP_ID, "") ?: ""),
                "sampleCount" to p.getLong(KEY_SAMPLE_COUNT, 0L),
                "queuedCount" to queuedCount(context),
                "lastLat" to p.getString(KEY_LAST_LAT, null)?.toDoubleOrNull(),
                "lastLng" to p.getString(KEY_LAST_LNG, null)?.toDoubleOrNull(),
                "lastSpeedMps" to p.getString(KEY_LAST_SPEED, null)?.toDoubleOrNull(),
                "lastAccuracy" to p.getString(KEY_LAST_ACCURACY, null)?.toDoubleOrNull(),
                "lastTimestampMs" to p.getLong(KEY_LAST_TIMESTAMP, 0L).takeIf { it > 0L },
                "hasLocationPermission" to hasLocationPermission(context),
                "hasBackgroundLocationPermission" to hasBackgroundLocationPermission(context),
                "hasNotificationPermission" to hasNotificationPermission(context),
            )
        }
    }
}
