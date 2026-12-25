package io.github.qap1.yfgo.car

import android.Manifest
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import androidx.car.app.CarAppService
import androidx.car.app.CarContext
import androidx.car.app.Screen
import androidx.car.app.Session
import androidx.car.app.navigation.NavigationManager
import androidx.car.app.navigation.NavigationManagerCallback
import androidx.car.app.validation.HostValidator
import androidx.core.content.ContextCompat
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import io.github.qap1.yfgo.Engines

/** yfgo on the screen of the car. */
class YfgoCarService : CarAppService() {
    override fun createHostValidator(): HostValidator =
        if (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0) HostValidator.ALLOW_ALL_HOSTS_VALIDATOR
        else HostValidator.Builder(applicationContext).addAllowedHosts(androidx.car.app.R.array.hosts_allowlist_sample).build()

    override fun onCreateSession(): Session = YfgoSession()
}

class YfgoSession : Session(), DefaultLifecycleObserver {
    private var map: CarMap? = null
    private var guided = false
    private val tell: () -> Unit = { follow() }

    init {
        lifecycle.addObserver(this)
    }

    override fun onCreateScreen(intent: Intent): Screen {
        Engines.main(carContext, start = true)
        CarLink.connected = true
        CarLink.listeners.add(tell)
        val m = CarMap(carContext).also { it.start() }
        map = m
        carContext.getCarService(NavigationManager::class.java).setNavigationManagerCallback(object : NavigationManagerCallback {
            override fun onStopNavigation() = CarLink.ask("end")
        })
        go(intent)
        return DriveScreen(carContext, m)
    }

    override fun onNewIntent(intent: Intent) = go(intent)

    /** "Navigate to" of the assistant, or from another app of the car. */
    private fun go(intent: Intent) {
        if (intent.action != CarContext.ACTION_NAVIGATE) return
        val to = intent.data?.toString() ?: return
        CarLink.ask("navigate", to) { why -> if (why is String) say(carContext, why) }
    }

    /** The car is told when guidance begins and ends, so that no other app talks at the same time. */
    private fun follow() {
        val on = CarLink.view["on"] == true
        val manager = carContext.getCarService(NavigationManager::class.java)
        if (on != guided) {
            guided = on
            if (on) manager.navigationStarted() else manager.navigationEnded()
        }
        if (on) trip(carContext, CarLink.view)?.let(manager::updateTrip)
    }

    override fun onDestroy(owner: LifecycleOwner) {
        CarLink.listeners.remove(tell)
        if (guided) carContext.getCarService(NavigationManager::class.java).navigationEnded()
        guided = false
        map?.stop()
        map = null
        CarLink.connected = false
    }
}

fun mayLocate(car: CarContext) =
    ContextCompat.checkSelfPermission(car, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
