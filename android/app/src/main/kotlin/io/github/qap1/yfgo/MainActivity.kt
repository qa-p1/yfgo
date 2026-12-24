package io.github.qap1.yfgo

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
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
    private fun copy(uri: Uri) = thread {
        try {
            val name = (nameOf(uri) ?: uri.lastPathSegment ?: "file").substringAfterLast('/').take(120)
            val folder = File(cacheDir, "opened").apply { deleteRecursively(); mkdirs() }
            val to = File(folder, "file")
            contentResolver.openInputStream(uri)?.use { from -> to.outputStream().use { from.copyTo(it) } } ?: return@thread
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
