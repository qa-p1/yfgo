package io.github.qap1.yfgo

import android.app.Activity
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.github.qap1.yfgo.car.CarLink
import java.lang.ref.WeakReference

/**
 * The one engine of the app. It belongs to the process and not to the window, so guidance, a record or a ride go on when the
 * window is swiped away, and the car can begin without a window at all.
 */
object Engines {
    private var engine: FlutterEngine? = null

    /** The window that is open now. */
    var window: WeakReference<MainActivity> = WeakReference(null)

    /** Without a window [start] is needed: else the window starts the app itself. */
    fun main(context: Context, start: Boolean = false): FlutterEngine {
        val app = context.applicationContext
        val e = engine ?: FlutterEngine(app).also {
            engine = it
            val to = it.dartExecutor.binaryMessenger
            system(app, to)
            Given.attach(to)
            CarLink.attach(app, to)
        }
        if (start && !e.dartExecutor.isExecutingDart) e.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        return e
    }

    private fun system(app: Context, to: BinaryMessenger) {
        MethodChannel(to, "yfgo/system").setMethodCallHandler { call, result ->
            when (call.method) {
                "knock" -> {
                    knock(app, call.arguments<List<Int>>() ?: emptyList())
                    result.success(null)
                }
                "wallpaper" -> {
                    val path = call.arguments<String>() ?: ""
                    // A picture for a whole screen takes a moment, so the window does not wait for it.
                    kotlin.concurrent.thread {
                        val ok = try {
                            java.io.File(path).inputStream().use { android.app.WallpaperManager.getInstance(app).setStream(it) }
                            true
                        } catch (e: java.io.IOException) {
                            false
                        } catch (e: SecurityException) {
                            false
                        }
                        android.os.Handler(android.os.Looper.getMainLooper()).post { result.success(ok) }
                    }
                }
                "paired" -> window.get()?.paired(result) ?: result.success(emptyList<Any>())
                "car" -> {
                    CarGone.keptOf(app).edit().putString("car", call.arguments<String>() ?: "").apply()
                    result.success(null)
                }
                "left" -> {
                    val kept = CarGone.keptOf(app)
                    val l = kept.getString("left", null)?.split(" ")
                    kept.edit().remove("left").apply()
                    result.success(
                        if (l?.size != 3) null
                        else mapOf("lon" to l[0].toDouble(), "lat" to l[1].toDouble(), "when" to l[2].toLong())
                    )
                }
                else -> result.notImplemented()
            }
        }
    }

    /** Knocks that are felt in a pocket, also with the screen off. Milliseconds of each one. */
    private fun knock(app: Context, times: List<Int>) {
        if (times.isEmpty()) return
        @Suppress("DEPRECATION")
        val v = if (Build.VERSION.SDK_INT >= 31) app.getSystemService(VibratorManager::class.java).defaultVibrator
        else app.getSystemService(Activity.VIBRATOR_SERVICE) as Vibrator
        if (!v.hasVibrator()) return
        val pattern = times.flatMap { listOf(130L, it.toLong()) }.toLongArray().also { it[0] = 0 }
        val how = VibrationEffect.createWaveform(pattern, -1)
        if (Build.VERSION.SDK_INT >= 33) v.vibrate(how, VibrationAttributes.createForUsage(VibrationAttributes.USAGE_ALARM))
        else v.vibrate(how)
    }
}

/** Links and files that other apps gave. They wait here until the app is ready to hear them. */
object Given {
    private val waiting = mutableListOf<Map<String, String>>()
    private var channel: MethodChannel? = null
    private var heard = false

    fun attach(to: BinaryMessenger) {
        channel = MethodChannel(to, "yfgo/open").apply {
            setMethodCallHandler { call, result ->
                if (call.method == "waiting") {
                    heard = true
                    result.success(waiting.toList())
                    waiting.clear()
                } else {
                    result.notImplemented()
                }
            }
        }
    }

    fun tell(what: Map<String, String>) = Handler(Looper.getMainLooper()).post {
        if (heard) channel?.invokeMethod("open", what) else waiting.add(what)
    }
}
