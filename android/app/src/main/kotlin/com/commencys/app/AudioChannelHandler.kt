package com.commencys.app

import android.content.Context
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.net.Uri
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class AudioChannelHandler(
    private val context: Context,
    private val channel: MethodChannel,
) :
    MethodChannel.MethodCallHandler {
    private var player: MediaPlayer? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "play" -> {
                val url = call.argument<String>("url")
                val auth = call.argument<String>("authorization")
                if (url.isNullOrBlank()) {
                    result.error("INVALID_URL", "Audio URL is required.", null)
                    return
                }
                startPlayback(url, auth, result)
            }
            "pause" -> {
                player?.takeIf { it.isPlaying }?.pause()
                result.success(null)
            }
            "resume" -> {
                player?.takeIf { !it.isPlaying }?.start()
                result.success(null)
            }
            "seek" -> {
                val positionMs = call.argument<Int>("positionMs") ?: 0
                player?.seekTo(positionMs)
                result.success(null)
            }
            "stop" -> {
                releasePlayer()
                result.success(null)
            }
            "position" -> result.success(player?.currentPosition ?: 0)
            "duration" -> result.success(player?.duration ?: 0)
            else -> result.notImplemented()
        }
    }

    private fun startPlayback(
        url: String,
        authorization: String?,
        result: MethodChannel.Result,
    ) {
        releasePlayer()
        var settled = false
        val mediaPlayer = MediaPlayer().apply {
            setAudioAttributes(
                AudioAttributes.Builder()
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .build(),
            )
            setOnPreparedListener {
                it.start()
                mainHandler.post {
                    channel.invokeMethod("onDuration", it.duration)
                }
                if (!settled) {
                    settled = true
                    result.success(it.duration)
                }
            }
            setOnCompletionListener {
                releasePlayer()
                mainHandler.post { channel.invokeMethod("onComplete", null) }
            }
            setOnErrorListener { _, what, extra ->
                releasePlayer()
                val msg = "MediaPlayer error $what/$extra"
                mainHandler.post {
                    channel.invokeMethod("onError", msg)
                }
                if (!settled) {
                    settled = true
                    result.error("AUDIO_PLAY_ERROR", msg, null)
                }
                true
            }
        }
        try {
            val headers = buildAuthHeaders(authorization)
            mediaPlayer.setDataSource(context, Uri.parse(url), headers)
            player = mediaPlayer
            mediaPlayer.prepareAsync()
        } catch (exc: Exception) {
            mediaPlayer.release()
            if (!settled) {
                settled = true
                result.error("AUDIO_PLAY_ERROR", exc.message, null)
            }
        }
    }

    fun releasePlayer() {
        player?.let {
            try {
                if (it.isPlaying) it.stop()
            } catch (exc: Exception) {
                android.util.Log.w("CommencysAudio", "MediaPlayer stop warning: ${exc.javaClass.simpleName}")
            }
            it.release()
        }
        player = null
    }

    companion object {
        fun buildAuthHeaders(authorization: String?): Map<String, String> =
            if (!authorization.isNullOrBlank()) mapOf("Authorization" to authorization) else emptyMap()
    }
}
