package io.github.qap1.yfgo.car

import android.Manifest
import android.os.Handler
import android.os.Looper
import androidx.car.app.CarContext
import androidx.car.app.CarToast
import androidx.car.app.Screen
import androidx.car.app.model.Action
import androidx.car.app.model.ActionStrip
import androidx.car.app.model.DateTimeWithZone
import androidx.car.app.model.Distance
import androidx.car.app.model.ItemList
import androidx.car.app.model.ListTemplate
import androidx.car.app.model.MessageTemplate
import androidx.car.app.model.Row
import androidx.car.app.model.SearchTemplate
import androidx.car.app.model.Template
import androidx.car.app.navigation.model.Destination
import androidx.car.app.navigation.model.Lane
import androidx.car.app.navigation.model.LaneDirection
import androidx.car.app.navigation.model.Maneuver
import androidx.car.app.navigation.model.MessageInfo
import androidx.car.app.navigation.model.NavigationTemplate
import androidx.car.app.navigation.model.RoutingInfo
import androidx.car.app.navigation.model.Step
import androidx.car.app.navigation.model.TravelEstimate
import androidx.car.app.navigation.model.Trip
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import java.util.TimeZone

fun say(car: CarContext, what: String) = CarToast.makeText(car, what, CarToast.LENGTH_LONG).show()

private fun Any?.map(): Map<*, *> = this as? Map<*, *> ?: emptyMap<Any, Any>()
private fun Any?.number(): Double = (this as? Number)?.toDouble() ?: 0.0

private fun distance(v: Map<*, *>): Distance {
    val n = v["n"].number()
    return Distance.create(
        n,
        when (v["unit"]) {
            "km" -> if (n < 10) Distance.UNIT_KILOMETERS_P1 else Distance.UNIT_KILOMETERS
            "mi" -> if (n < 10) Distance.UNIT_MILES_P1 else Distance.UNIT_MILES
            "ft" -> Distance.UNIT_FEET
            "yd" -> Distance.UNIT_YARDS
            else -> Distance.UNIT_METERS
        },
    )
}

private fun maneuver(car: CarContext, v: Map<*, *>): Maneuver {
    val exit = v["exit"].number().toInt()
    val type = when (v["act"]) {
        "start" -> Maneuver.TYPE_DEPART
        "slightLeft" -> Maneuver.TYPE_TURN_SLIGHT_LEFT
        "left" -> Maneuver.TYPE_TURN_NORMAL_LEFT
        "sharpLeft" -> Maneuver.TYPE_TURN_SHARP_LEFT
        "slightRight" -> Maneuver.TYPE_TURN_SLIGHT_RIGHT
        "right" -> Maneuver.TYPE_TURN_NORMAL_RIGHT
        "sharpRight" -> Maneuver.TYPE_TURN_SHARP_RIGHT
        "uTurn" -> Maneuver.TYPE_U_TURN_LEFT
        "keepLeft" -> Maneuver.TYPE_KEEP_LEFT
        "keepRight" -> Maneuver.TYPE_KEEP_RIGHT
        "exitLeft" -> Maneuver.TYPE_OFF_RAMP_NORMAL_LEFT
        "exitRight" -> Maneuver.TYPE_OFF_RAMP_NORMAL_RIGHT
        "merge" -> Maneuver.TYPE_MERGE_SIDE_UNSPECIFIED
        // Which way round it goes is on the map. The number of the exit is what counts.
        "roundabout" -> if (exit > 0) Maneuver.TYPE_ROUNDABOUT_ENTER_AND_EXIT_CCW else Maneuver.TYPE_ROUNDABOUT_ENTER_CCW
        "ferry" -> Maneuver.TYPE_FERRY_BOAT
        "stop", "arrive" -> Maneuver.TYPE_DESTINATION
        else -> Maneuver.TYPE_STRAIGHT
    }
    return Maneuver.Builder(type).apply {
        if (type == Maneuver.TYPE_ROUNDABOUT_ENTER_AND_EXIT_CCW) setRoundaboutExitNumber(exit)
        val sign = v["sign"].number().toInt()
        if (sign > 0) setIcon(Signs.of(car, sign))
    }.build()
}

private fun step(car: CarContext, v: Map<*, *>, lanes: List<*> = emptyList<Any>()): Step {
    val b = Step.Builder("${v["words"]}").setManeuver(maneuver(car, v))
    "${v["street"] ?: ""}".takeIf { it.isNotEmpty() }?.let(b::setRoad)
    val read = lanes.map { l -> (l.map()["arrows"] as? List<*> ?: emptyList<Any>()).map { "$it" } to (l.map()["good"] == true) }
    val drawn = Signs.lanes(read)
    if (drawn != null) {
        b.setLanesImage(drawn)
        for ((arrows, good) in read) b.addLane(
            Lane.Builder().apply {
                for (a in arrows.ifEmpty { listOf("through") }) addDirection(
                    LaneDirection.create(
                        when (a) {
                            "sharpLeft" -> LaneDirection.SHAPE_SHARP_LEFT
                            "left" -> LaneDirection.SHAPE_NORMAL_LEFT
                            "slightLeft" -> LaneDirection.SHAPE_SLIGHT_LEFT
                            "through" -> LaneDirection.SHAPE_STRAIGHT
                            "slightRight" -> LaneDirection.SHAPE_SLIGHT_RIGHT
                            "right" -> LaneDirection.SHAPE_NORMAL_RIGHT
                            "sharpRight" -> LaneDirection.SHAPE_SHARP_RIGHT
                            "reverse" -> LaneDirection.SHAPE_U_TURN_LEFT
                            else -> LaneDirection.SHAPE_UNKNOWN
                        },
                        good,
                    )
                )
            }.build()
        )
    }
    return b.build()
}

private fun estimate(way: Map<*, *>, arrive: Double, seconds: Double) = TravelEstimate.Builder(
    distance(way),
    DateTimeWithZone.create((arrive * 1000).toLong().coerceAtLeast(1), TimeZone.getDefault()),
).setRemainingTimeSeconds(seconds.toLong().coerceAtLeast(0)).build()

/** For the other screens of the car, such as the one behind the wheel. */
fun trip(car: CarContext, v: Map<String, Any?>): Trip? {
    val next = v["next"].map()
    if (next.isEmpty()) return null
    val arrive = v["arrive"].number()
    val seconds = v["seconds"].number()
    val all = v["left"].map()["metres"].number().coerceAtLeast(1.0)
    // The time to the turn, by its part of the way that is left.
    val near = (seconds * (next["metres"].number() / all)).coerceIn(0.0, seconds)
    return Trip.Builder()
        .addStep(step(car, next), estimate(next, arrive - seconds + near, near))
        .addDestination(Destination.Builder().setName("${v["to"]}".ifEmpty { " " }).build(), estimate(v["left"].map(), arrive, seconds))
        .build()
}

/** Asks for a new picture of a screen whenever Dart says something new, as long as the screen is there. */
abstract class Fresh(car: CarContext) : Screen(car), DefaultLifecycleObserver {
    private val tell: () -> Unit = { if (changed()) invalidate() }

    init {
        lifecycle.addObserver(this)
    }

    open fun changed() = true
    override fun onCreate(owner: LifecycleOwner) {
        CarLink.listeners.add(tell)
    }

    override fun onDestroy(owner: LifecycleOwner) {
        CarLink.listeners.remove(tell)
    }
}

/** The map with the next turn, or with "Where to?" when nobody drives anywhere. */
class DriveScreen(car: CarContext, private val map: CarMap) : Fresh(car) {
    private var seen: Any? = null

    /** The car wants a new picture only when words or numbers changed: the map moves by itself. */
    override fun changed(): Boolean {
        val v = CarLink.view
        val now = listOf(
            CarLink.ready, v["on"], v["arrived"], v["looking"], v["quiet"], v["next"].map()["words"], v["next"].map()["n"],
            v["next"].map()["unit"], v["then"].map()["words"], v["lanes"], v["arrive"].number().toLong() / 60, v["left"].map()["n"],
        )
        return (now != seen).also { seen = now }
    }

    private fun button(word: String, click: () -> Unit) =
        Action.Builder().setTitle(CarLink.word(word)).setOnClickListener(click).build()

    private fun mark(text: String, click: () -> Unit) =
        Action.Builder().setIcon(Signs.of(carContext, text.codePointAt(0))).setOnClickListener(click).build()

    override fun onGetTemplate(): Template {
        if (!mayLocate(carContext)) return MessageTemplate.Builder(CarLink.word("place"))
            .setTitle("yfgo")
            .addAction(
                button("allow") {
                    carContext.requestPermissions(
                        listOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION),
                    ) { yes, _ ->
                        if (yes.isNotEmpty()) CarLink.connected = true
                        invalidate()
                    }
                }
            ).build()
        val v = CarLink.view
        val on = v["on"] == true
        val b = NavigationTemplate.Builder()
            .setMapActionStrip(
                ActionStrip.Builder()
                    .addAction(mark(PLUS) { map.closer(1.0) })
                    .addAction(mark(MINUS) { map.closer(-1.0) })
                    .build()
            )
        if (!on) {
            if (v["arrived"] == true) b.setNavigationInfo(MessageInfo.Builder(CarLink.word("there")).build())
            return b.setActionStrip(
                ActionStrip.Builder().addAction(button("where") { screenManager.push(PlacesScreen(carContext)) }).build()
            ).build()
        }
        val next = v["next"].map()
        b.setNavigationInfo(
            if (v["looking"] == true || next.isEmpty()) RoutingInfo.Builder().setLoading(true).build()
            else RoutingInfo.Builder().apply {
                setCurrentStep(step(carContext, next, v["lanes"] as? List<*> ?: emptyList<Any>()), distance(next))
                v["then"].map().takeIf { it.isNotEmpty() }?.let { setNextStep(step(carContext, it)) }
            }.build()
        )
        b.setDestinationTravelEstimate(estimate(v["left"].map(), v["arrive"].number(), v["seconds"].number()))
        val quiet = v["quiet"] == true
        return b.setActionStrip(
            ActionStrip.Builder()
                .addAction(button(if (quiet) "speak" else "quiet") { CarLink.ask("quiet", !quiet) })
                .addAction(button("where") { screenManager.push(PlacesScreen(carContext)) })
                .addAction(button("end") { CarLink.ask("end") })
                .build()
        ).build()
    }

    private companion object {
        // Plus and minus of the icon font.
        const val PLUS = "\ue3d4"
        const val MINUS = "\ue32a"
    }
}

private fun rows(car: CarContext, l: List<*>, tap: (Int) -> Unit): ItemList = ItemList.Builder().apply {
    setNoItemsMessage(CarLink.word("nothing"))
    l.take(6).forEachIndexed { i, x ->
        val r = Row.Builder().setTitle("${x.map()["title"]}".ifEmpty { " " }).setOnClickListener { tap(i) }
        "${x.map()["text"] ?: ""}".takeIf { it.isNotEmpty() }?.let(r::addText)
        addItem(r.build())
    }
}.build()

private fun Screen.go(i: Int) = CarLink.ask("go", i) { why ->
    if (why is String) say(carContext, why) else screenManager.popToRoot()
}

/** Home, work, and what was looked for last. */
class PlacesScreen(car: CarContext) : Screen(car) {
    private var list: List<*>? = null

    init {
        CarLink.ask("places") {
            list = it as? List<*> ?: emptyList<Any>()
            invalidate()
        }
    }

    override fun onGetTemplate(): Template = ListTemplate.Builder()
        .setTitle(CarLink.word("where"))
        .setHeaderAction(Action.BACK)
        .setActionStrip(
            ActionStrip.Builder().addAction(
                Action.Builder().setTitle(CarLink.word("search"))
                    .setOnClickListener { screenManager.push(FindScreen(carContext)) }.build()
            ).build()
        )
        .apply { list?.let { setSingleList(rows(carContext, it) { i -> go(i) }) } ?: setLoading(true) }
        .build()
}

/** Search with the keyboard or the microphone of the car. */
class FindScreen(car: CarContext) : Screen(car) {
    private var list: List<*> = emptyList<Any>()
    private var busy = false
    private var asked = ""
    private val wait = Handler(Looper.getMainLooper())

    private fun find(words: String) {
        wait.removeCallbacksAndMessages(null)
        asked = words
        if (words.isBlank()) {
            list = emptyList<Any>()
            busy = false
            return invalidate()
        }
        busy = true
        invalidate()
        CarLink.ask("search", words) {
            // Only the answer to what stands there now.
            if (words != asked) return@ask
            list = it as? List<*> ?: emptyList<Any>()
            busy = false
            invalidate()
        }
    }

    override fun onGetTemplate(): Template = SearchTemplate.Builder(object : SearchTemplate.SearchCallback {
        override fun onSearchTextChanged(text: String) {
            wait.removeCallbacksAndMessages(null)
            wait.postDelayed({ find(text) }, 500)
        }

        override fun onSearchSubmitted(text: String) = find(text)
    })
        .setHeaderAction(Action.BACK)
        .setSearchHint(CarLink.word("where"))
        .setShowKeyboardByDefault(true)
        .apply { if (busy) setLoading(true) else setItemList(rows(carContext, list) { i -> go(i) }) }
        .build()
}
