package com.commencys.app.calls

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.Ringtone
import android.media.RingtoneManager
import android.os.Build
import androidx.core.app.NotificationCompat
import com.commencys.app.MainActivity
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class CallNotificationHelper(
    private val context: Context,
    private val channel: MethodChannel,
    private val onRequestNotificationPermission: (() -> Unit)? = null,
) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL_ID = "commensys_incoming_calls_v2"
        const val ONGOING_CHANNEL_ID = "commensys_ongoing_calls_v1"
        const val NOTIF_ID = 94102
        const val ONGOING_NOTIF_ID = 94103
        const val EXTRA_INCOMING_CALL_JSON = "commensys_incoming_call_json"
        const val EXTRA_INCOMING_CALL_ACTION = "commensys_incoming_call_action"
        const val ACTION_OPEN = "open"
        const val ACTION_ACCEPT = "accept"
        const val ACTION_DECLINE = "decline"
        val CALL_VIBRATION_PATTERN = longArrayOf(0L, 600L, 350L, 600L, 350L)

        fun formatIncomingCallTitle(mediaType: String, callerName: String): String {
            val kindLabel = if (mediaType == "video") "Panggilan Video" else "Panggilan Suara"
            return "$kindLabel • $callerName"
        }
    }

    private var activeRingtone: Ringtone? = null
    private var pendingCallPayloadJson: String? = null
    private var pendingCallAction: String? = null
    @Volatile var isCallActive: Boolean = false
        private set
    @Volatile var isVideoCall: Boolean = false
        private set

    fun notifyPipModeChanged(isInPip: Boolean) {
        try {
            channel.invokeMethod("onPipModeChanged", mapOf("isInPip" to isInPip))
        } catch (_: Exception) {}
    }

    fun captureLaunchIntent(intent: Intent?) {
        val raw = intent?.getStringExtra(EXTRA_INCOMING_CALL_JSON)?.trim()
        if (raw.isNullOrEmpty()) return
        val action = intent.getStringExtra(EXTRA_INCOMING_CALL_ACTION)?.trim()?.ifEmpty { ACTION_OPEN } ?: ACTION_OPEN
        pendingCallPayloadJson = raw
        pendingCallAction = action
        channel.invokeMethod("onCallNotificationTapped", mapOf("payloadJson" to raw, "action" to action))
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "requestNotificationPermission" -> {
                onRequestNotificationPermission?.invoke()
                result.success(true)
            }
            "showIncomingCallNotification" -> {
                val callerName = call.argument<String>("callerName") ?: "Peserta Event"
                val mediaType = call.argument<String>("mediaType") ?: "voice"
                val eventTitle = call.argument<String>("eventTitle") ?: "Event Commensys"
                val payloadJson = call.argument<String>("payloadJson") ?: ""
                showNotification(callerName, mediaType, eventTitle, payloadJson)
                startRingtone()
                result.success(true)
            }
            "cancelIncomingCallNotification" -> {
                cancelNotification()
                stopRingtone()
                result.success(true)
            }
            "showOngoingCallNotification" -> {
                val title = call.argument<String>("title") ?: "Panggilan Berlangsung"
                val subtitle = call.argument<String>("subtitle") ?: "Ketuk untuk kembali ke panggilan Commensys"
                val isVideo = call.argument<Boolean>("isVideo") ?: false
                isCallActive = true
                isVideoCall = isVideo
                showOngoingNotification(title, subtitle)
                result.success(true)
            }
            "cancelOngoingCallNotification" -> {
                isCallActive = false
                isVideoCall = false
                cancelOngoingNotification()
                result.success(true)
            }
            "consumeLaunchCallPayload" -> {
                val next = pendingCallPayloadJson
                pendingCallPayloadJson = null
                pendingCallAction = null
                result.success(next)
            }
            "setSpeakerphone" -> {
                val enabled = call.argument<Boolean>("enabled") ?: true
                applySpeakerphone(enabled)
                result.success(true)
            }
            "setMicrophoneMute" -> {
                val muted = call.argument<Boolean>("muted") ?: false
                applyMicrophoneMute(muted)
                result.success(true)
            }
            "resetCallAudioMode" -> {
                resetAudioRouting()
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    private fun ensureChannel(manager: NotificationManager) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val existing = manager.getNotificationChannel(CHANNEL_ID)
        if (existing != null) return
        val ch = NotificationChannel(
            CHANNEL_ID,
            "Panggilan Event Commensys",
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            description = "Dering notifikasi panggilan suara & video antar peserta event Commensys"
            enableVibration(true)
            vibrationPattern = CALL_VIBRATION_PATTERN
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            setBypassDnd(true)
            setSound(
                RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE),
                AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE).build(),
            )
        }
        manager.createNotificationChannel(ch)
    }

    private fun buildActionPendingIntent(payloadJson: String, action: String, reqCode: Int): PendingIntent {
        val intent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra(EXTRA_INCOMING_CALL_JSON, payloadJson)
            putExtra(EXTRA_INCOMING_CALL_ACTION, action)
        }
        val piFlags = PendingIntent.FLAG_UPDATE_CURRENT or
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
        return PendingIntent.getActivity(context, reqCode, intent, piFlags)
    }

    private fun showNotification(callerName: String, mediaType: String, eventTitle: String, payloadJson: String) {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        ensureChannel(manager)
        val openPending = buildActionPendingIntent(payloadJson, ACTION_OPEN, NOTIF_ID)
        val acceptPending = buildActionPendingIntent(payloadJson, ACTION_ACCEPT, NOTIF_ID + 1)
        val declinePending = buildActionPendingIntent(payloadJson, ACTION_DECLINE, NOTIF_ID + 2)
        val notif = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.stat_sys_phone_call)
            .setSubText("Commensys • Event")
            .setContentTitle(formatIncomingCallTitle(mediaType, callerName))
            .setContentText(eventTitle)
            .setColor(0xFF1D4ED8.toInt())
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setVibrate(CALL_VIBRATION_PATTERN)
            .setAutoCancel(true)
            .setOngoing(true)
            .setContentIntent(openPending)
            .setFullScreenIntent(openPending, true)
            .addAction(android.R.drawable.ic_menu_close_clear_cancel, "Tolak", declinePending)
            .addAction(android.R.drawable.ic_menu_call, "Terima", acceptPending)
            .build()
        notif.flags = notif.flags or Notification.FLAG_INSISTENT
        manager.notify(NOTIF_ID, notif)
    }

    private fun cancelNotification() {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        manager?.cancel(NOTIF_ID)
    }

    private fun showOngoingNotification(title: String, subtitle: String) {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && manager.getNotificationChannel(ONGOING_CHANNEL_ID) == null) {
            val ch = NotificationChannel(ONGOING_CHANNEL_ID, "Panggilan Aktif Commensys", NotificationManager.IMPORTANCE_DEFAULT)
            ch.description = "Menjaga panggilan suara & video aktif saat pengguna keluar dari aplikasi utama"
            ch.setSound(null, null)
            ch.enableVibration(false)
            manager.createNotificationChannel(ch)
        }
        val openPending = buildActionPendingIntent("", ACTION_OPEN, ONGOING_NOTIF_ID)
        val notif = NotificationCompat.Builder(context, ONGOING_CHANNEL_ID)
            .setSmallIcon(android.R.drawable.stat_sys_phone_call)
            .setContentTitle(title)
            .setContentText(subtitle)
            .setColor(0xFF1D4ED8.toInt())
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setOngoing(true)
            .setSilent(true)
            .setUsesChronometer(true)
            .setWhen(System.currentTimeMillis())
            .setContentIntent(openPending)
            .build()
        manager.notify(ONGOING_NOTIF_ID, notif)
    }

    private fun cancelOngoingNotification() {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        manager?.cancel(ONGOING_NOTIF_ID)
    }

    private fun startRingtone() {
        stopRingtone()
        try {
            val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
            activeRingtone = RingtoneManager.getRingtone(context, uri)?.also {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) it.isLooping = true
                it.play()
            }
        } catch (_: Exception) {}
    }

    @Suppress("DEPRECATION")
    private fun applySpeakerphone(enabled: Boolean) {
        val audio = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
        try {
            audio.mode = AudioManager.MODE_IN_COMMUNICATION
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                if (enabled) {
                    val speaker = audio.availableCommunicationDevices.firstOrNull {
                        it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER
                    }
                    if (speaker != null) audio.setCommunicationDevice(speaker)
                } else {
                    val earpiece = audio.availableCommunicationDevices.firstOrNull {
                        it.type == AudioDeviceInfo.TYPE_BUILTIN_EARPIECE
                    }
                    if (earpiece != null) audio.setCommunicationDevice(earpiece) else audio.clearCommunicationDevice()
                }
            } else {
                audio.isSpeakerphoneOn = enabled
            }
        } catch (_: Exception) {}
    }

    private fun applyMicrophoneMute(muted: Boolean) {
        val audio = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
        try {
            audio.mode = AudioManager.MODE_IN_COMMUNICATION
            audio.isMicrophoneMute = muted
        } catch (_: Exception) {}
    }

    @Suppress("DEPRECATION")
    private fun resetAudioRouting() {
        val audio = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
        try {
            audio.isMicrophoneMute = false
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                audio.clearCommunicationDevice()
            } else {
                audio.isSpeakerphoneOn = false
            }
            audio.mode = AudioManager.MODE_NORMAL
        } catch (_: Exception) {}
    }

    fun release() {
        isCallActive = false
        isVideoCall = false
        stopRingtone()
        cancelNotification()
        cancelOngoingNotification()
        resetAudioRouting()
    }

    private fun stopRingtone() {
        try { activeRingtone?.stop() } catch (_: Exception) {}
        activeRingtone = null
    }
}
