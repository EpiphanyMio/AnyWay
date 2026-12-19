package com.anyway.windows.mock

import android.app.AppOpsManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.location.Criteria
import android.location.Location
import android.location.LocationManager
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Process
import android.os.SystemClock
import android.util.Log

@Suppress("DEPRECATION")
class MockLocationService : Service() {
    private val handler = Handler(Looper.getMainLooper())
    private val stopIfUnused = Runnable { endSession() }
    private val refresh = Runnable { refreshPoint() }
    private var active = false
    private var latitude = 0.0
    private var longitude = 0.0

    override fun onCreate() {
        super.onCreate()
        getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(CHANNEL, getString(R.string.mock_location), NotificationManager.IMPORTANCE_LOW))
        val openApp = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE)
        startForeground(1, Notification.Builder(this, CHANNEL)
            .setSmallIcon(android.R.drawable.ic_menu_mylocation)
            .setContentTitle(getString(R.string.notification_title))
            .setContentText(getString(R.string.notification_detail))
            .setContentIntent(openApp)
            .setOngoing(true)
            .build())
        current = this
        handler.postDelayed(stopIfUnused, 10_000)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int = START_NOT_STICKY

    override fun onBind(intent: Intent?): IBinder? = null

    fun setPoint(latitude: Double, longitude: Double) {
        try {
            publish(latitude, longitude)
        } catch (error: RuntimeException) {
            stopAndRestore()
            throw error
        }
        this.latitude = latitude
        this.longitude = longitude
        if (!active && googleLocation == null) googleLocation = GoogleMockLocation.create(this)
        googleLocation?.publish(latitude, longitude, 1f)
        active = true
        handler.removeCallbacks(stopIfUnused)
        handler.removeCallbacks(refresh)
        handler.postDelayed(refresh, 1_000)
    }

    private fun publish(latitude: Double, longitude: Double) {
        if (!isSelected(this)) throw SecurityException(getString(R.string.select_mock))
        val manager = locationManager(this)
        for (provider in PROVIDERS) {
            val location = Location(provider).apply {
                this.latitude = latitude
                this.longitude = longitude
                accuracy = 1f
                time = System.currentTimeMillis()
                elapsedRealtimeNanos = SystemClock.elapsedRealtimeNanos()
            }
            try {
                manager.setTestProviderLocation(provider, location)
            } catch (_: IllegalArgumentException) {
                manager.addTestProvider(provider, false, false, false, false,
                    true, true, true, Criteria.POWER_LOW, Criteria.ACCURACY_FINE)
                manager.setTestProviderEnabled(provider, true)
                manager.setTestProviderLocation(provider, location)
            }
        }
    }

    private fun refreshPoint() {
        try {
            setPoint(latitude, longitude)
        } catch (error: RuntimeException) {
            Log.w("AnyWay", "Mock location refresh failed", error)
        }
    }

    private fun endSession() {
        current = null
        active = false
        handler.removeCallbacksAndMessages(null)
        stopSelf()
    }

    private fun stopAndRestore() {
        endSession()
        try {
            restoreProviders(this)
        } catch (error: RuntimeException) {
            Log.w("AnyWay", "Mock location clear failed", error)
        }
    }

    override fun onDestroy() {
        if (active) stopAndRestore()
        if (current == this) current = null
        handler.removeCallbacksAndMessages(null)
        super.onDestroy()
    }

    companion object {
        private const val CHANNEL = "mock-location"
        private var googleLocation: GoogleMockLocation? = null
        private val PROVIDERS = listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER,
            LocationManager.FUSED_PROVIDER)

        var current: MockLocationService? = null
            private set

        fun isSelected(context: Context): Boolean {
            val appOps = context.getSystemService(AppOpsManager::class.java)
            return appOps?.checkOpNoThrow(AppOpsManager.OPSTR_MOCK_LOCATION,
                Process.myUid(), context.packageName) == AppOpsManager.MODE_ALLOWED
        }

        fun clear(context: Context) {
            current?.endSession()
            restoreProviders(context)
        }

        private fun restoreProviders(context: Context) {
            if (googleLocation == null && isSelected(context)) {
                googleLocation = GoogleMockLocation.create(context)
            }
            googleLocation?.clear()
            val manager = locationManager(context)
            for (provider in PROVIDERS) {
                try {
                    manager.removeTestProvider(provider)
                } catch (_: IllegalArgumentException) {
                    // This system does not have a test provider with this name.
                }
            }
        }

        private fun locationManager(context: Context): LocationManager =
            checkNotNull(context.getSystemService(LocationManager::class.java)) { context.getString(R.string.no_location) }
    }
}
