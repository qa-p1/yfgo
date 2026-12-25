package io.github.qap1.yfgo

import android.Manifest
import android.bluetooth.BluetoothManager
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.OpenableColumns
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.IntentCompat
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.concurrent.thread

/** A fragment activity, because Health Connect asks for its permissions through one. */
class MainActivity : FlutterFragmentActivity() {
    private var channel: MethodChannel? = null

    /** What came before the app was ready to hear it. */
    private val waiting = mutableListOf<Map<String, String>>()
    private var heard = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // After a turn of the phone or a new start by the system the same intent comes again.
        if (savedInstanceState == null) take(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "yfgo/system").setMethodCallHandler { call, result ->
            when (call.method) {
                "knock" -> {
                    knock(call.arguments<List<Int>>() ?: emptyList())
                    result.success(null)
                }
                "paired" -> paired(result)
                "car" -> {
                    CarGone.keptOf(this).edit().putString("car", call.arguments<String>() ?: "").apply()
                    result.success(null)
                }
                "left" -> {
                    val kept = CarGone.keptOf(this)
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
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "yfgo/open").apply {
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

    /** Knocks that are felt in a pocket, also with the screen off. Milliseconds of each one. */
    private fun knock(times: List<Int>) {
        @Suppress("DEPRECATION")
        val v = if (Build.VERSION.SDK_INT >= 31) getSystemService(VibratorManager::class.java).defaultVibrator
        else getSystemService(VIBRATOR_SERVICE) as Vibrator
        if (!v.hasVibrator()) return
        val pattern = times.flatMap { listOf(130L, it.toLong()) }.toLongArray().also { it[0] = 0 }
        if (Build.VERSION.SDK_INT >= 26) {
            val how = VibrationEffect.createWaveform(pattern, -1)
            if (Build.VERSION.SDK_INT >= 33) v.vibrate(how, VibrationAttributes.createForUsage(VibrationAttributes.USAGE_ALARM))
            else v.vibrate(how)
        } else {
            @Suppress("DEPRECATION")
            v.vibrate(pattern, -1)
        }
    }

    private var asked: MethodChannel.Result? = null

    /** All devices that are paired with this phone, after asking for the permission. */
    private fun paired(result: MethodChannel.Result) {
        val need = if (Build.VERSION.SDK_INT >= 31) Manifest.permission.BLUETOOTH_CONNECT else Manifest.permission.BLUETOOTH
        if (ContextCompat.checkSelfPermission(this, need) == PackageManager.PERMISSION_GRANTED) return result.success(devices())
        asked?.success(emptyList<Any>())
        asked = result
        ActivityCompat.requestPermissions(this, arrayOf(need), CAR)
    }

    private fun devices(): List<Map<String, String>> = try {
        getSystemService(BluetoothManager::class.java)?.adapter?.bondedDevices.orEmpty()
            .map { mapOf("address" to it.address, "name" to (it.name ?: it.address)) }
    } catch (e: SecurityException) {
        emptyList()
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != CAR) return
        asked?.success(if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) devices() else emptyList<Any>())
        asked = null
    }

    private companion object {
        const val CAR = 7301
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        take(intent)
    }

    private fun take(intent: Intent?) {
        val what = intent ?: return
        val uri: Uri? = when (what.action) {
            Intent.ACTION_VIEW -> what.data
            Intent.ACTION_SEND -> IntentCompat.getParcelableExtra(what, Intent.EXTRA_STREAM, Uri::class.java)
            else -> return
        }
        if (uri != null && (uri.scheme == "content" || uri.scheme == "file")) return copy(uri)
        val text = uri?.toString() ?: what.getStringExtra(Intent.EXTRA_TEXT) ?: return
        tell(mapOf("text" to text))
    }

    /** Other apps lend a file only for a moment, so it is copied before it is read. */
    private fun copy(uri: Uri) {
        thread { lend(uri) }
    }

    private fun lend(uri: Uri) {
        try {
            val name = (nameOf(uri) ?: uri.lastPathSegment ?: "file").substringAfterLast('/').take(120)
            val folder = File(cacheDir, "opened").apply { deleteRecursively(); mkdirs() }
            val to = File(folder, "file")
            contentResolver.openInputStream(uri)?.use { from -> to.outputStream().use { from.copyTo(it) } } ?: return
            val type = contentResolver.getType(uri) ?: ""
            Handler(Looper.getMainLooper()).post {
                tell(mapOf("path" to to.path, "name" to name, "type" to type))
            }
        } catch (e: Exception) {
            // The other app took the file back. There is nothing to open then.
            android.util.Log.w("yfgo", "open: ${e.javaClass.simpleName}")
        }
    }

    private fun nameOf(uri: Uri): String? =
        if (uri.scheme != "content") null
        else contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) it.getString(0) else null
        }

    private fun tell(what: Map<String, String>) {
        val to = channel
        if (heard && to != null) to.invokeMethod("open", what) else waiting.add(what)
    }
}
