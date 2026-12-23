package app.coastal.board

import android.Manifest.permission.ACCESS_FINE_LOCATION
import android.app.*
import android.content.Intent
import android.content.pm.ServiceInfo
import android.location.*
import android.os.*
import android.util.Log

interface RideHost {
    val wantsRoute: Boolean
    fun begin(): Boolean
    fun sample(): String?
    fun position(fix: Location)
    fun finish(interrupted: Boolean)
    fun problem(message: String)
}

class RideService : Service(), LocationListener {
    private val host get() = application as RideHost
    private val handler = Handler(Looper.getMainLooper())
    private val notifications get() = getSystemService(NotificationManager::class.java)
    private val locations get() = getSystemService(LocationManager::class.java)
    private var active = false
    private val wake by lazy {
        getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "Coastal:Ride")
            .apply { setReferenceCounted(false) }
    }
    private val renew = object : Runnable {
        override fun run() {
            if (!active) return
            wake.acquire(10 * 60_000L)
            handler.postDelayed(this, 5 * 60_000L)
        }
    }

    private fun releaseCpu() {
        handler.removeCallbacks(renew)
        if (wake.isHeld) wake.release()
    }

    override fun onBind(intent: Intent?) = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == STOP) {
            stop(false)
            return START_NOT_STICKY
        }
        if (active) return START_NOT_STICKY
        notifications.createNotificationChannel(NotificationChannel(CHANNEL, "Ride recording", NotificationManager.IMPORTANCE_LOW))
        val route = host.wantsRoute && allowed(ACCESS_FINE_LOCATION)
        try {
            val note = notification("Starting ride")
            if (Build.VERSION.SDK_INT >= 29) {
                val types = ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE or
                    (if (route) ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION else 0)
                startForeground(ID, note, types)
            } else startForeground(ID, note)
            active = host.begin()
        } catch (error: RuntimeException) {
            Log.w("Coastal", "Recording unavailable (${error.javaClass.simpleName})")
            host.problem("Open Coastal and check Bluetooth access before starting a ride.")
        }
        if (!active) {
            stopSelf()
            return START_NOT_STICKY
        }
        renew.run()
        if (route) startLocation()
        else if (host.wantsRoute) host.problem("Location access is off. Recording without a route.")
        handler.post(update)
        return START_NOT_STICKY
    }

    private fun startLocation() {
        try {
            if (!allowed(ACCESS_FINE_LOCATION) || !locations.isProviderEnabled(LocationManager.GPS_PROVIDER)) {
                host.problem("Location is off. Recording without a route.")
                return
            }
            locations.requestLocationUpdates(LocationManager.GPS_PROVIDER, 2000L, 3f, this)
        } catch (error: SecurityException) {
            host.problem("Location access ended. Recording without a route.")
        }
    }

    override fun onLocationChanged(location: Location) {
        if (active && location.hasAccuracy() && location.accuracy in 0f..35f &&
            SystemClock.elapsedRealtimeNanos() - location.elapsedRealtimeNanos in 0L..10000000000L &&
            location.latitude in -90.0..90.0 && location.longitude in -180.0..180.0) host.position(location)
    }
    override fun onProviderEnabled(provider: String) = Unit
    override fun onProviderDisabled(provider: String) = host.problem("Location is off. Route paused.")
    @Deprecated("Legacy Android")
    override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) = Unit

    private val update = object : Runnable {
        override fun run() {
            val text = host.sample() ?: return stop(true)
            if (Build.VERSION.SDK_INT < 33 || allowed(android.Manifest.permission.POST_NOTIFICATIONS))
                notifications.notify(ID, notification(text))
            handler.postDelayed(this, 1000)
        }
    }

    private fun notification(text: String): Notification {
        val flags = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        val open = packageManager.getLaunchIntentForPackage(packageName)
        val end = PendingIntent.getService(this, 0, Intent(this, RideService::class.java).setAction(STOP), flags)
        return Notification.Builder(this, CHANNEL).setContentTitle("Coastal ride")
            .setContentText(text).setSmallIcon(R.drawable.ride).setOngoing(true).setOnlyAlertOnce(true)
            .setContentIntent(open?.let { PendingIntent.getActivity(this, 0, it, flags) })
            .addAction(Notification.Action.Builder(null, "Finish ride", end).build()).build()
    }

    private fun stop(interrupted: Boolean) {
        releaseCpu()
        if (active) host.finish(interrupted)
        active = false
        handler.removeCallbacks(update)
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onDestroy() {
        handler.removeCallbacks(update)
        releaseCpu()
        locations.removeUpdates(this)
        if (active) host.finish(true)
        super.onDestroy()
    }

    companion object {
        const val STOP = "app.coastal.android.STOP"
        private const val CHANNEL = "ride"
        private const val ID = 1
    }
}
