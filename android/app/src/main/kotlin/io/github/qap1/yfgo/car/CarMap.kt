package io.github.qap1.yfgo.car

import android.app.Presentation
import android.graphics.Rect
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import androidx.car.app.AppManager
import androidx.car.app.CarContext
import androidx.car.app.SurfaceCallback
import androidx.car.app.SurfaceContainer
import com.github.dart_lang.jni.JniPlugin
import io.flutter.FlutterInjector
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import org.maplibre.maplibre_native.MaplibreNativePlugin
import kotlin.math.ln

/**
 * The map on the screen of the car: `carMap` of `lib/guide/car_map.dart` in an engine of its own, drawn on the surface that the
 * car lends. It has only the parts of the app that a map needs.
 */
class CarMap(private val car: CarContext) : SurfaceCallback {
    private var engine: FlutterEngine? = null
    private var channel: MethodChannel? = null
    private var display: VirtualDisplay? = null
    private var shown: Presentation? = null
    private var view: FlutterView? = null
    private var width = 1
    private var height = 1
    private var free: Rect? = null
    private var drawn = false

    /** What is sent only once in a while, for a map that came later. */
    private var far: Any? = null
    private val tell: () -> Unit = {
        val v = CarLink.view
        v["far"]?.let { far = it }
        if (drawn && v["at"] != null) channel?.invokeMethod("view", v)
    }

    fun start() {
        car.getCarService(AppManager::class.java).setSurfaceCallback(this)
        CarLink.listeners.add(tell)
    }

    fun stop() {
        CarLink.listeners.remove(tell)
        drop()
        engine?.destroy()
        engine = null
        channel = null
        drawn = false
    }

    private fun engine(): FlutterEngine = engine ?: FlutterEngine(car.applicationContext, null, false).also { e ->
        engine = e
        e.plugins.add(JniPlugin())
        e.plugins.add(MaplibreNativePlugin())
        channel = MethodChannel(e.dartExecutor.binaryMessenger, "yfgo/car-map").apply {
            setMethodCallHandler { call, result ->
                if (call.method != "ready") return@setMethodCallHandler result.notImplemented()
                result.success(null)
                drawn = true
                sendFree()
                if (CarLink.view["at"] != null) invokeMethod("view", CarLink.view + ("far" to far))
            }
        }
        val bundle = FlutterInjector.instance().flutterLoader().findAppBundlePath()
        e.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint(bundle, "package:yfgo/guide/car_map.dart", "carMap"),
            listOf(CarLink.folder),
        )
    }

    override fun onSurfaceAvailable(container: SurfaceContainer) {
        val surface = container.surface ?: return
        if (container.width < 1 || container.height < 1) return
        drop()
        width = container.width
        height = container.height
        val d = car.getSystemService(DisplayManager::class.java).createVirtualDisplay(
            "yfgo", width, height, container.dpi.coerceAtLeast(120), surface,
            DisplayManager.VIRTUAL_DISPLAY_FLAG_OWN_CONTENT_ONLY,
        ) ?: return
        display = d
        val e = engine()
        shown = Presentation(car, d.display).also { p ->
            val v = FlutterView(p.context)
            view = v
            p.setContentView(v)
            v.attachToFlutterEngine(e)
            p.show()
        }
        e.lifecycleChannel.appIsResumed()
        sendFree()
    }

    override fun onSurfaceDestroyed(container: SurfaceContainer) = drop()

    /** The part that no bar of the car covers. */
    override fun onVisibleAreaChanged(area: Rect) {
        free = area
        sendFree()
    }

    override fun onScale(focusX: Float, focusY: Float, scaleFactor: Float) {
        if (scaleFactor > 0) closer(ln(scaleFactor.toDouble()) / ln(2.0))
    }

    fun closer(levels: Double) {
        if (drawn) channel?.invokeMethod("closer", levels)
    }

    private fun sendFree() {
        val r = free ?: return
        if (!drawn || r.isEmpty) return
        fun part(v: Int, of: Int) = (v.toDouble() / of).coerceIn(0.0, 0.8)
        channel?.invokeMethod(
            "free",
            listOf(part(r.left, width), part(r.top, height), part(width - r.right, width), part(height - r.bottom, height)),
        )
    }

    private fun drop() {
        engine?.lifecycleChannel?.appIsPaused()
        view?.detachFromFlutterEngine()
        view = null
        shown?.dismiss()
        shown = null
        display?.release()
        display = null
    }
}
