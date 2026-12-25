package io.github.qap1.yfgo.car

import android.content.Context
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Talks with `lib/guide/car_link.dart`. Guidance runs there, here is only what the car shows and what was tapped. */
object CarLink {
    private var channel: MethodChannel? = null

    /** Words in the language of the app. These stand there until Dart sends its own. */
    private var words = mapOf(
        "where" to "Where to?", "search" to "Search", "end" to "End", "quiet" to "Quiet", "speak" to "Speak",
        "nothing" to "Nothing found", "there" to "You are there", "allow" to "Allow",
        "place" to "yfgo needs your place to tell you the turns. Allow it on the phone.",
    )

    /** What `carView` said last. */
    var view: Map<String, Any?> = emptyMap()
        private set
    var folder = ""
        private set

    /** Dart is there and hears. */
    var ready = false
        private set

    /** A car is connected. */
    var connected = false
        set(on) {
            field = on
            if (ready) channel?.invokeMethod("connected", on)
        }

    /** Hear each new view. */
    val listeners = LinkedHashSet<() -> Unit>()

    /** What was asked before Dart was ready. */
    private var first: (() -> Unit)? = null

    fun attach(app: Context, to: BinaryMessenger) {
        folder = app.filesDir.path
        channel = MethodChannel(to, "yfgo/car").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "ready" -> {
                        ready = true
                        call.argument<Map<String, String>>("words")?.let { words = words + it }
                        call.argument<String>("folder")?.let { folder = it }
                        result.success(connected)
                        listeners.toList().forEach { it() }
                        first?.invoke()
                        first = null
                    }
                    "view" -> {
                        view = call.arguments<Map<String, Any?>>() ?: emptyMap()
                        result.success(null)
                        listeners.toList().forEach { it() }
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    fun word(k: String) = words[k] ?: k

    /** Asks Dart. [then] always comes, with null when there was no good answer. */
    fun ask(method: String, with: Any? = null, then: (Any?) -> Unit = {}) {
        val go = {
            channel?.invokeMethod(method, with, object : MethodChannel.Result {
                override fun success(result: Any?) = then(result)
                override fun error(code: String, message: String?, details: Any?) = then(null)
                override fun notImplemented() = then(null)
            })
            Unit
        }
        if (ready) go() else first = go
    }
}
