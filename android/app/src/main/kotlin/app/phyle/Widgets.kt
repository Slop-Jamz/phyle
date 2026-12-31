package app.phyle

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews

/** What a widget's button asks for, as the intent's action. */
const val ACTION_PREFIX = "app.phyle.open."

/** Home screen widgets: buttons that open Phyle at the right place. */
abstract class PhyleWidget(
    private val layout: Int,
    private val buttons: Map<Int, String>,
) : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        val views = RemoteViews(context.packageName, layout)
        for ((button, place) in buttons) {
            val intent = Intent(context, MainActivity::class.java)
                .setAction(ACTION_PREFIX + place)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            views.setOnClickPendingIntent(
                button,
                PendingIntent.getActivity(
                    context, 0, intent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                ),
            )
        }
        manager.updateAppWidget(ids, views)
    }
}

class AllWidget : PhyleWidget(
    R.layout.widget_all,
    mapOf(R.id.send to "send", R.id.paste to "paste", R.id.receive to "receive"),
)

class ReceiveWidget : PhyleWidget(
    R.layout.widget_receive,
    mapOf(R.id.receive to "receive"),
)
