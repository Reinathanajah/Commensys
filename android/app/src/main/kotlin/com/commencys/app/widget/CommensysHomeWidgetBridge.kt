package com.commencys.app.widget

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.BitmapFactory
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Build
import androidx.core.app.NotificationCompat
import com.commencys.app.MainActivity
import com.commencys.app.R
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class CommensysHomeWidgetBridge(
    private val context: Context,
    private val channel: MethodChannel,
) : MethodChannel.MethodCallHandler {
    companion object {
        const val ENVELOPE_CHANNEL_ID = "commensys_envelope_messages_v1"
        const val ENVELOPE_NOTIF_ID = 94205
        const val RESPONDER_CHANNEL_ID = "commensys_responder_status_v1"
        const val RESPONDER_NOTIF_ID = 94206
        const val DEFAULT_ENVELOPE_TITLE = "Pesan baru pada Envelope"
    }

    private var pendingPopup: String? = null

    fun captureLaunchIntent(intent: Intent?) {
        val popup = intent?.getStringExtra(CommensysPinchedWidgetProvider.EXTRA_WIDGET_POPUP)?.trim()
        if (popup.isNullOrEmpty()) return
        pendingPopup = popup
        channel.invokeMethod("onWidgetPopupRequested", mapOf("popup" to popup))
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "setUnreadNotificationDot" -> {
                val unread = call.argument<Boolean>("hasUnread") ?: false
                CommensysPinchedWidgetProvider.setUnreadDot(context, unread)
                result.success(true)
            }
            "showEnvelopeNotification" -> {
                val title = call.argument<String>("title")?.trim().orEmpty().ifEmpty { DEFAULT_ENVELOPE_TITLE }
                val body = call.argument<String>("body")?.trim().orEmpty().ifEmpty {
                    "Ada pesan terbaru dari Event atau Commensys System."
                }
                showEnvelopeSystemNotification(title, body)
                result.success(true)
            }
            "showResponderStatusNotification" -> {
                val title = call.argument<String>("title")?.trim().orEmpty().ifEmpty { "Status Relawan" }
                val body = call.argument<String>("body")?.trim().orEmpty()
                if (body.isNotEmpty()) showResponderStatusSystemNotification(title, body)
                result.success(true)
            }
            "cancelEnvelopeNotification" -> {
                cancelEnvelopeSystemNotification()
                result.success(true)
            }
            "consumeInitialPopup" -> {
                val next = pendingPopup
                pendingPopup = null
                result.success(next)
            }
            "getWidgetState" -> {
                result.success(
                    mapOf(
                        "hasUnread" to CommensysPinchedWidgetProvider.hasUnreadDot(context),
                        "pendingPopup" to pendingPopup,
                    ),
                )
            }
            else -> result.notImplemented()
        }
    }

    private fun ensureEnvelopeChannel(manager: NotificationManager) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        if (manager.getNotificationChannel(ENVELOPE_CHANNEL_ID) != null) return
        val ch = NotificationChannel(
            ENVELOPE_CHANNEL_ID,
            "Notifikasi Envelope Commensys",
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            description = "Pesan baru Envelope: relawan masuk/keluar event dan pesan Commensys System / Admin"
            enableVibration(true)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            setSound(
                RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION),
                AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION).build(),
            )
        }
        manager.createNotificationChannel(ch)
    }

    private fun showEnvelopeSystemNotification(title: String, body: String) {
        val manager = try {
            context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        } catch (_: Exception) {
            null
        } ?: return
        ensureEnvelopeChannel(manager)
        val openIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra(
                CommensysPinchedWidgetProvider.EXTRA_WIDGET_POPUP,
                CommensysPinchedWidgetProvider.POPUP_NOTIFICATIONS,
            )
        }
        val piFlags = PendingIntent.FLAG_UPDATE_CURRENT or
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
        val openPending = PendingIntent.getActivity(context, ENVELOPE_NOTIF_ID, openIntent, piFlags)
        val logoBitmap = try {
            BitmapFactory.decodeResource(context.resources, R.drawable.logo_commensys)
        } catch (_: Exception) {
            null
        }
        val builder = NotificationCompat.Builder(context, ENVELOPE_CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_widget_envelope)
            .setSubText("Commensys Envelope")
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setColor(0xFF1D4ED8.toInt())
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setAutoCancel(true)
            .setOngoing(false)
            .setContentIntent(openPending)
        if (logoBitmap != null) {
            builder.setLargeIcon(logoBitmap)
        }
        manager.notify(ENVELOPE_NOTIF_ID, builder.build())
    }

    private fun ensureResponderChannel(manager: NotificationManager) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        if (manager.getNotificationChannel(RESPONDER_CHANNEL_ID) != null) return
        val ch = NotificationChannel(
            RESPONDER_CHANNEL_ID,
            "Status Relawan Commensys",
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            description = "Pemberitahuan OS saat relawan menuju lokasi atau sudah tiba di lokasi"
            enableVibration(true)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            setSound(
                RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION),
                AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION).build(),
            )
        }
        manager.createNotificationChannel(ch)
    }

    private fun showResponderStatusSystemNotification(title: String, body: String) {
        val manager = try {
            context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        } catch (_: Exception) {
            null
        } ?: return
        ensureResponderChannel(manager)
        val openIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        val piFlags = PendingIntent.FLAG_UPDATE_CURRENT or
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
        val openPending = PendingIntent.getActivity(context, RESPONDER_NOTIF_ID, openIntent, piFlags)
        val logoBitmap = try {
            BitmapFactory.decodeResource(context.resources, R.drawable.logo_commensys)
        } catch (_: Exception) {
            null
        }
        val builder = NotificationCompat.Builder(context, RESPONDER_CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_widget_envelope)
            .setSubText("Commensys")
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setColor(0xFF1D4ED8.toInt())
            .setCategory(NotificationCompat.CATEGORY_STATUS)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setAutoCancel(true)
            .setOngoing(false)
            .setContentIntent(openPending)
        if (logoBitmap != null) {
            builder.setLargeIcon(logoBitmap)
        }
        manager.notify(RESPONDER_NOTIF_ID, builder.build())
    }

    private fun cancelEnvelopeSystemNotification() {
        val manager = try {
            context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        } catch (_: Exception) {
            null
        }
        manager?.cancel(ENVELOPE_NOTIF_ID)
    }
}
