package io.github.qap1.yfgo

import android.Manifest
import android.bluetooth.BluetoothDevice
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationManager
import android.os.Build
import android.os.CancellationSignal
import androidx.core.content.ContextCompat
import androidx.core.content.IntentCompat
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * The Bluetooth of the car went away: somebody left it. The place of this moment is written into the settings of yfgo and goes
 * nowhere else. Nothing happens for any other device, and nothing without a car that was chosen on the page "Where I parked".
 */
class CarGone : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != BluetoothDevice.ACTION_ACL_DISCONNECTED) return
        val kept = keptOf(context)
        val car = kept.getString("car", "").orEmpty()
        val device = IntentCompat.getParcelableExtra(intent, BluetoothDevice.EXTRA_DEVICE, BluetoothDevice::class.java)
        if (car.isEmpty() || device?.address != car) return
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED) return
        val places = context.getSystemService(LocationManager::class.java)
        val provider = when {
            Build.VERSION.SDK_INT >= 31 && places.isProviderEnabled(LocationManager.FUSED_PROVIDER) -> LocationManager.FUSED_PROVIDER
            places.isProviderEnabled(LocationManager.GPS_PROVIDER) -> LocationManager.GPS_PROVIDER
            else -> return
        }
        val done = goAsync()
        val stop = CancellationSignal()
        val run = Executors.newSingleThreadScheduledExecutor()
        var ended = false
        fun end(at: Location?) = synchronized(this) {
            if (ended) return@synchronized
            ended = true
            if (at != null) {
                kept.edit().putString("left", "${at.longitude} ${at.latitude} ${System.currentTimeMillis() / 1000}").apply()
            }
            done.finish()
            run.shutdown()
        }
        try {
            val last = places.getLastKnownLocation(provider)
            // The system ends us after ten seconds. What was known last is good enough when it is not a minute old.
            run.schedule({ stop.cancel(); end(last?.takeIf { System.currentTimeMillis() - it.time < 60_000 }) }, 8, TimeUnit.SECONDS)
            if (Build.VERSION.SDK_INT >= 30) places.getCurrentLocation(provider, stop, run) { end(it ?: last) } else end(last)
        } catch (e: SecurityException) {
            end(null)
        }
    }

    companion object {
        fun keptOf(context: Context) = context.getSharedPreferences("yfgo.car", Context.MODE_PRIVATE)
    }
}
