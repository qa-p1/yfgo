package io.github.qap1.yfgo

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.graphics.BitmapFactory
import android.net.Uri
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetProvider
import org.json.JSONException
import org.json.JSONObject
import java.io.File

/** Opens a link in yfgo. Each link has its own number, or the phone would give all rows the last one. */
private fun open(context: Context, link: String): PendingIntent {
    val i = Intent(Intent.ACTION_VIEW, Uri.parse(link), context, MainActivity::class.java)
        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    return PendingIntent.getActivity(
        context, link.hashCode(), i, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
    )
}

private fun start(context: Context): PendingIntent = PendingIntent.getActivity(
    context, 0, Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
)

/** The field and three round buttons. Works without the app having run. */
class SearchGlance : HomeWidgetProvider() {
    override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray, widgetData: SharedPreferences) {
        for (id in appWidgetIds) {
            val v = RemoteViews(context.packageName, R.layout.glance_search)
            widgetData.getString("hint", null)?.let { v.setTextViewText(R.id.field, it) }
            v.setOnClickPendingIntent(R.id.field, open(context, "yfgo://search"))
            v.setOnClickPendingIntent(R.id.home, open(context, "yfgo://home"))
            v.setOnClickPendingIntent(R.id.car, open(context, "yfgo://parked"))
            v.setOnClickPendingIntent(R.id.leaves, open(context, "yfgo://departures"))
            appWidgetManager.updateAppWidget(id, v)
        }
    }
}

/** A title and up to six rows that yfgo wrote down when it went to the back. */
abstract class RowsGlance(private val key: String) : HomeWidgetProvider() {
    override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray, widgetData: SharedPreferences) {
        val said = try {
            JSONObject(widgetData.getString(key, null) ?: "{}")
        } catch (e: JSONException) {
            JSONObject()
        }
        val rows = said.optJSONArray("rows")
        for (id in appWidgetIds) {
            val v = RemoteViews(context.packageName, R.layout.glance_rows)
            v.setTextViewText(R.id.title, said.optString("title", "yfgo"))
            v.setOnClickPendingIntent(R.id.title, start(context))
            v.removeAllViews(R.id.rows)
            val n = minOf(rows?.length() ?: 0, 6)
            for (i in 0 until n) {
                val r = rows?.optJSONObject(i) ?: continue
                val one = RemoteViews(context.packageName, R.layout.glance_row)
                one.setTextViewText(R.id.row_title, r.optString("t"))
                one.setTextViewText(R.id.row_under, r.optString("u"))
                one.setViewVisibility(R.id.row_under, if (r.optString("u").isEmpty()) View.GONE else View.VISIBLE)
                one.setOnClickPendingIntent(R.id.row, open(context, r.optString("l", "yfgo://search")))
                v.addView(R.id.rows, one)
            }
            v.setViewVisibility(R.id.none, if (n == 0) View.VISIBLE else View.GONE)
            v.setTextViewText(R.id.none, said.optString("none", context.getString(R.string.glance_none)))
            v.setOnClickPendingIntent(R.id.none, start(context))
            appWidgetManager.updateAppWidget(id, v)
        }
    }
}

class NowGlance : RowsGlance("now")

class ListGlance : RowsGlance("list")

/** The small map of where one was last. */
class MapGlance : HomeWidgetProvider() {
    override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray, widgetData: SharedPreferences) {
        val path = widgetData.getString("map", null)
        val picture = if (path != null && File(path).exists()) BitmapFactory.decodeFile(path) else null
        for (id in appWidgetIds) {
            val v = RemoteViews(context.packageName, R.layout.glance_map)
            if (picture != null) v.setImageViewBitmap(R.id.map, picture)
            v.setViewVisibility(R.id.none, if (picture == null) View.VISIBLE else View.GONE)
            v.setOnClickPendingIntent(R.id.frame, start(context))
            appWidgetManager.updateAppWidget(id, v)
        }
    }
}
