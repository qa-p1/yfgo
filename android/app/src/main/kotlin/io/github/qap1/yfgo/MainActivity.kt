package io.github.qap1.yfgo

import android.Manifest
import android.bluetooth.BluetoothManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.OpenableColumns
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.IntentCompat
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.lang.ref.WeakReference
import kotlin.concurrent.thread

/** A fragment activity, because Health Connect asks for its permissions through one. The app itself runs in [Engines]. */
class MainActivity : FlutterFragmentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        Engines.window = WeakReference(this)
        smooth()
        // After a turn of the phone or a new start by the system the same intent comes again.
        if (savedInstanceState == null) take(intent)
    }

    /** Some phones show an app with 60 pictures a second until it asks for all that the screen can do. */
    private fun smooth() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        val now = display?.mode ?: return
        val best = display?.supportedModes
            ?.filter { it.physicalWidth == now.physicalWidth && it.physicalHeight == now.physicalHeight }
            ?.maxByOrNull { it.refreshRate } ?: return
        if (best.refreshRate > now.refreshRate) window.attributes = window.attributes.apply { preferredDisplayModeId = best.modeId }
    }

    override fun provideFlutterEngine(context: Context): FlutterEngine = Engines.main(context)

    private var asked: MethodChannel.Result? = null

    /** All devices that are paired with this phone, after asking for the permission. */
    fun paired(result: MethodChannel.Result) {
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
        if (uri != null && (uri.scheme == "content" || uri.scheme == "file")) {
            copy(uri)
            return
        }
        val text = uri?.toString() ?: what.getStringExtra(Intent.EXTRA_TEXT) ?: return
        Given.tell(mapOf("text" to text))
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
            Given.tell(mapOf("path" to to.path, "name" to name, "type" to type))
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
}
