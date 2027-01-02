package com.jleoz.scp

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.widget.RemoteViews

class ScpHomeWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        for (appWidgetId in appWidgetIds) {
            updateWidget(context, appWidgetManager, appWidgetId)
        }
    }

    companion object {
        const val PREFS_NAME = "scp_home_widget_prefs"
        const val KEY_LAST_TITLE = "last_title"
        const val KEY_LAST_LINK = "last_link"
        const val EXTRA_WIDGET_ACTION = "scp_widget_action"
        const val EXTRA_WIDGET_LINK = "scp_widget_link"
        const val EXTRA_WIDGET_TITLE = "scp_widget_title"

        fun saveLastRead(context: Context, title: String, link: String) {
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putString(KEY_LAST_TITLE, title)
                .putString(KEY_LAST_LINK, link)
                .apply()
            updateAll(context)
        }

        fun updateAll(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val component = ComponentName(context, ScpHomeWidgetProvider::class.java)
            val ids = manager.getAppWidgetIds(component)
            for (id in ids) {
                updateWidget(context, manager, id)
            }
        }

        private fun updateWidget(
            context: Context,
            manager: AppWidgetManager,
            appWidgetId: Int
        ) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val title = prefs.getString(KEY_LAST_TITLE, "") ?: ""
            val link = prefs.getString(KEY_LAST_LINK, "") ?: ""

            val views = RemoteViews(context.packageName, R.layout.scp_home_widget)
            views.setTextViewText(
                R.id.widget_title,
                if (title.isNotEmpty()) title else "打开应用开始阅读 SCP 档案"
            )

            val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            } else {
                PendingIntent.FLAG_UPDATE_CURRENT
            }

            val continueIntent = Intent(context, MainActivity::class.java).apply {
                action = "com.jleoz.scp.WIDGET_CONTINUE"
                putExtra(EXTRA_WIDGET_ACTION, if (link.isNotEmpty()) "continue" else "home")
                putExtra(EXTRA_WIDGET_LINK, link)
                putExtra(EXTRA_WIDGET_TITLE, title)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            }
            val continuePi = PendingIntent.getActivity(context, 1001, continueIntent, flags)
            views.setOnClickPendingIntent(R.id.widget_btn_continue, continuePi)
            views.setOnClickPendingIntent(R.id.widget_title, continuePi)

            val randomIntent = Intent(context, MainActivity::class.java).apply {
                action = "com.jleoz.scp.WIDGET_RANDOM"
                putExtra(EXTRA_WIDGET_ACTION, "random")
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            }
            val randomPi = PendingIntent.getActivity(context, 1002, randomIntent, flags)
            views.setOnClickPendingIntent(R.id.widget_btn_random, randomPi)

            manager.updateAppWidget(appWidgetId, views)
        }
    }
}
