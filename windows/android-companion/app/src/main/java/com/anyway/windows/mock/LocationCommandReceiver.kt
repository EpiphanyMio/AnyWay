package com.anyway.windows.mock

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.PowerManager

class LocationCommandReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        try {
            require(intent.action == ACTION) { context.getString(R.string.invalid_command) }
            val code = execute(context, intent.getStringExtra("command"), intent.extras)
            setResultCode(code)
            if (code == 200) setResultData("OK")
        } catch (error: RuntimeException) {
            setResultCode(400)
            setResultData(error.message ?: error.javaClass.simpleName)
        }
    }

    companion object {
        private const val ACTION = "com.anyway.windows.mock.LOCATION_COMMAND"
        private var routeWakeLock: PowerManager.WakeLock? = null

        fun execute(context: Context, command: String?, args: Bundle?): Int {
            when (command) {
                "set" -> {
                    val latitude = args?.getString("latitude")?.toDoubleOrNull()
                    val longitude = args?.getString("longitude")?.toDoubleOrNull()
                    require(latitude != null && latitude.isFinite() && latitude in -90.0..90.0 &&
                        longitude != null && longitude.isFinite() && longitude in -180.0..180.0) {
                        context.getString(R.string.bad_coordinates)
                    }
                    if (!MockLocationService.isSelected(context)) {
                        throw SecurityException(context.getString(R.string.select_mock))
                    }
                    val service = MockLocationService.current ?: return 409
                    service.setPoint(latitude, longitude)
                }
                "clear" -> MockLocationService.clear(context)
                "keep-awake" -> {
                    val power = requireNotNull(context.getSystemService(PowerManager::class.java)) {
                        context.getString(R.string.no_power)
                    }
                    val lock = routeWakeLock ?: power.newWakeLock(
                        PowerManager.PARTIAL_WAKE_LOCK, "AnyWay:RouteSimulation"
                    ).apply {
                        setReferenceCounted(false)
                        routeWakeLock = this
                    }
                    lock.acquire(30_000)
                }
                "allow-sleep" -> routeWakeLock?.takeIf { it.isHeld }?.release()
                else -> error(context.getString(R.string.unknown_command))
            }
            return 200
        }
    }
}
