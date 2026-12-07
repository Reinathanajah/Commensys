package com.commencys.app.widget

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.view.View
import android.widget.RemoteViews
import com.commencys.app.MainActivity
import com.commencys.app.R

class CommensysPinchedWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray) {
        for (appWidgetId in appWidgetIds) {
            appWidgetManager.updateAppWidget(appWidgetId, buildRemoteViews(context))
        }
    }

    companion object {
        const val PREFS_NAME = "commensys_home_widget_prefs"
        const val KEY_HAS_UNREAD_DOT = "has_unread_dot"
        const val EXTRA_WIDGET_POPUP = "commensys_widget_popup"
        const val POPUP_NOTIFICATIONS = "notifications"
        const val POPUP_QUICK_SOS = "quick_sos"

        fun buildPopupAction(popupType: String): String =
            "com.commencys.app.ACTION_WIDGET_${popupType.uppercase()}"

        fun setUnreadDot(context: Context, hasUnread: Boolean) {
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                ?.edit()
                ?.putBoolean(KEY_HAS_UNREAD_DOT, hasUnread)
                ?.apply()
            refreshAllWidgets(context)
        }

        fun hasUnreadDot(context: Context): Boolean =
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                ?.getBoolean(KEY_HAS_UNREAD_DOT, false)
                ?: false

        fun refreshAllWidgets(context: Context) {
            val manager = AppWidgetManager.getInstance(context) ?: return
            val ids = manager.getAppWidgetIds(ComponentName(context, CommensysPinchedWidgetProvider::class.java))
            if (ids == null || ids.isEmpty()) return
            val views = buildRemoteViews(context)
            for (id in ids) {
                manager.updateAppWidget(id, views)
            }
        }

        private fun buildRemoteViews(context: Context): RemoteViews {
            val views = RemoteViews(context.packageName, R.layout.commensys_pinched_widget)
            val showDot = hasUnreadDot(context)
            views.setViewVisibility(R.id.widget_envelope_red_dot, if (showDot) View.VISIBLE else View.GONE)
            views.setOnClickPendingIntent(
                R.id.widget_left_envelope_btn,
                createPopupIntent(context, POPUP_NOTIFICATIONS, 1001),
            )
            views.setOnClickPendingIntent(
                R.id.widget_right_sos_btn,
                createPopupIntent(context, POPUP_QUICK_SOS, 1002),
            )
            return views
        }

        private fun createPopupIntent(context: Context, popupType: String, requestCode: Int): PendingIntent {
            val intent = Intent(context, MainActivity::class.java).apply {
                action = buildPopupAction(popupType)
                putExtra(EXTRA_WIDGET_POPUP, popupType)
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            return PendingIntent.getActivity(
                context,
                requestCode,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }
    }
}
