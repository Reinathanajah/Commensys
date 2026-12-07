package com.commencys.app

import android.Manifest
import android.app.PictureInPictureParams
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.util.Rational
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import com.commencys.app.calls.CallNotificationHelper
import com.commencys.app.widget.CommensysHomeWidgetBridge

class MainActivity : FlutterActivity() {
    private var audioHandler: AudioChannelHandler? = null
    private var homeWidgetBridge: CommensysHomeWidgetBridge? = null
    private var callNotificationHelper: CallNotificationHelper? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val audioChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.commencys.app/audio")
        audioHandler = AudioChannelHandler(this, audioChannel).also { audioChannel.setMethodCallHandler(it) }
        val widgetChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.commencys.app/home_widget")
        homeWidgetBridge = CommensysHomeWidgetBridge(applicationContext, widgetChannel).also {
            widgetChannel.setMethodCallHandler(it)
            it.captureLaunchIntent(intent)
        }
        val callsChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.commencys.app/calls")
        callNotificationHelper = CallNotificationHelper(
            applicationContext,
            callsChannel,
            onRequestNotificationPermission = {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                    ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
                ) {
                    ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.POST_NOTIFICATIONS), 94103)
                }
            },
        ).also {
            callsChannel.setMethodCallHandler(it)
            it.captureLaunchIntent(intent)
        }
        setupLocationChannel(flutterEngine)
        setupPhoneChannel(flutterEngine)
        setupVideoMetaChannel(flutterEngine)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        homeWidgetBridge?.captureLaunchIntent(intent)
        callNotificationHelper?.captureLaunchIntent(intent)
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        val helper = callNotificationHelper ?: return
        if (!helper.isCallActive || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        if (!packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)) return
        try {
            val ratio = if (helper.isVideoCall) Rational(9, 16) else Rational(16, 9)
            val params = PictureInPictureParams.Builder().setAspectRatio(ratio).build()
            enterPictureInPictureMode(params)
        } catch (_: Exception) {}
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        callNotificationHelper?.notifyPipModeChanged(isInPictureInPictureMode)
    }

    private fun setupPhoneChannel(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.commencys.app/phone").setMethodCallHandler { call, result ->
            when (call.method) {
                "dialNumber" -> {
                    val compact = normalizeDialablePhone(call.argument<String>("phone"))
                        ?: return@setMethodCallHandler result.error("INVALID_PHONE", "Nomor telepon tidak valid.", null)
                    val dialIntent = Intent(Intent.ACTION_DIAL, Uri.parse("tel:$compact"))
                    try { startActivity(dialIntent); result.success(true) } catch (_: ActivityNotFoundException) { result.success(false) }
                }
                "openUrl" -> {
                    val safeUri = sanitizeExternalSocialUri(call.argument<String>("url"))
                        ?: return@setMethodCallHandler result.error("INVALID_URL", "Tautan eksternal tidak valid.", null)
                    val viewIntent = Intent(Intent.ACTION_VIEW, safeUri).addCategory(Intent.CATEGORY_BROWSABLE)
                    try { startActivity(viewIntent); result.success(true) } catch (_: ActivityNotFoundException) { result.success(false) }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun setupLocationChannel(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.commencys.app/location")
            .setMethodCallHandler { call, result ->
                val preferences = getSharedPreferences("location_permission", MODE_PRIVATE)
                when (call.method) {
                    "markRequested" -> {
                        preferences.edit().putBoolean("requested", true).apply()
                        result.success(null)
                    }
                    "isPermanentlyDenied" -> {
                        val permissions = listOf(
                            Manifest.permission.ACCESS_FINE_LOCATION,
                            Manifest.permission.ACCESS_COARSE_LOCATION,
                        )
                        val denied = permissions.all {
                            ContextCompat.checkSelfPermission(this, it) != PackageManager.PERMISSION_GRANTED
                        }
                        val rationale = permissions.any {
                            ActivityCompat.shouldShowRequestPermissionRationale(this, it)
                        }
                        result.success(preferences.getBoolean("requested", false) && denied && !rationale)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun setupVideoMetaChannel(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.commencys.app/video_meta")
            .setMethodCallHandler { call, result ->
                if (call.method != "getDurationSeconds" && call.method != "getVideoMeta") return@setMethodCallHandler result.notImplemented()
                val path = call.argument<String>("path")?.trim() ?: ""
                if (path.isEmpty()) return@setMethodCallHandler result.success(null)
                val retriever = MediaMetadataRetriever()
                try {
                    retriever.setDataSource(path)
                    val ms = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
                    val dur = if (ms > 0L) ms / 1000.0 else null
                    if (call.method == "getDurationSeconds") return@setMethodCallHandler result.success(dur)
                    val rawW = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: 0
                    val rawH = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 0
                    val rot = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
                    val (w, h) = resolveOrientedVideoDimensions(rawW, rawH, rot)
                    result.success(mapOf("duration" to dur, "width" to w, "height" to h, "rotation" to rot))
                } catch (_: Exception) {
                    result.success(null)
                } finally {
                    try { retriever.release() } catch (_: Exception) {}
                }
            }
    }

    override fun onDestroy() {
        audioHandler?.releasePlayer()
        callNotificationHelper?.release()
        super.onDestroy()
    }

    companion object {
        private val DIALABLE_PHONE_RE = Regex("^\\+?[0-9]{5,18}$")
        private val ALLOWED_SOCIAL_HOSTS = setOf(
            "linkedin.com", "www.linkedin.com", "id.linkedin.com",
            "instagram.com", "www.instagram.com",
            "facebook.com", "www.facebook.com", "m.facebook.com", "fb.com", "www.fb.com",
        )

        fun normalizeDialablePhone(raw: String?): String? {
            val compact = (raw ?: "").trim().replace(Regex("[\\s\\-()]"), "")
            return if (DIALABLE_PHONE_RE.matches(compact)) compact else null
        }

        fun sanitizeExternalSocialUri(raw: String?): Uri? {
            val trimmed = (raw ?: "").trim()
            if (trimmed.isEmpty() || trimmed.length > 240) return null
            val uri = try { Uri.parse(trimmed) } catch (_: Exception) { return null }
            if (uri.scheme?.lowercase() != "https" || !uri.userInfo.isNullOrEmpty()) return null
            val host = uri.host?.lowercase() ?: return null
            val validHost = host in ALLOWED_SOCIAL_HOSTS || Regex("^[a-z]{2}\\.linkedin\\.com$").matches(host)
            return if (validHost) uri else null
        }

        fun resolveOrientedVideoDimensions(width: Int, height: Int, rotationDeg: Int): Pair<Int, Int> {
            val normalizedRot = ((rotationDeg % 360) + 360) % 360
            return if (normalizedRot % 180 == 90) Pair(height, width) else Pair(width, height)
        }
    }
}
