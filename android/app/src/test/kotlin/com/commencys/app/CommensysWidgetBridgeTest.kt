package com.commencys.app

import android.content.ContextWrapper
import android.content.Intent
import android.content.SharedPreferences
import com.commencys.app.calls.CallNotificationHelper
import com.commencys.app.widget.CommensysHomeWidgetBridge
import com.commencys.app.widget.CommensysPinchedWidgetProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.ByteBuffer

internal class RecordingResult : MethodChannel.Result {
    var successValue: Any? = null
    var hasSuccess: Boolean = false
    var errorCode: String? = null
    var errorMessage: String? = null
    var notImplementedCalled: Boolean = false

    override fun success(result: Any?) {
        hasSuccess = true
        successValue = result
    }

    override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {
        this.errorCode = errorCode
        this.errorMessage = errorMessage
    }

    override fun notImplemented() {
        notImplementedCalled = true
    }
}

internal class RecordingBinaryMessenger : BinaryMessenger {
    val sentChannels = mutableListOf<String>()

    override fun send(channel: String, message: ByteBuffer?) {
        sentChannels.add(channel)
    }

    override fun send(channel: String, message: ByteBuffer?, callback: BinaryMessenger.BinaryReply?) {
        sentChannels.add(channel)
    }

    override fun setMessageHandler(channel: String, handler: BinaryMessenger.BinaryMessageHandler?) = Unit
}

internal class FakeIntent(private val extrasMap: Map<String, String>) : Intent() {
    override fun getStringExtra(name: String?): String? = extrasMap[name]
}

internal class InMemorySharedPreferences : SharedPreferences {
    private val data = mutableMapOf<String, Any?>()

    override fun getAll(): MutableMap<String, *> = data.toMutableMap()
    override fun getString(key: String?, defValue: String?): String? = (data[key] as? String) ?: defValue
    override fun getStringSet(key: String?, defValues: MutableSet<String>?): MutableSet<String>? = defValues
    override fun getInt(key: String?, defValue: Int): Int = (data[key] as? Int) ?: defValue
    override fun getLong(key: String?, defValue: Long): Long = (data[key] as? Long) ?: defValue
    override fun getFloat(key: String?, defValue: Float): Float = (data[key] as? Float) ?: defValue
    override fun getBoolean(key: String?, defValue: Boolean): Boolean = (data[key] as? Boolean) ?: defValue
    override fun contains(key: String?): Boolean = data.containsKey(key)
    override fun registerOnSharedPreferenceChangeListener(l: SharedPreferences.OnSharedPreferenceChangeListener?) = Unit
    override fun unregisterOnSharedPreferenceChangeListener(l: SharedPreferences.OnSharedPreferenceChangeListener?) = Unit

    override fun edit(): SharedPreferences.Editor = object : SharedPreferences.Editor {
        private val pending = mutableMapOf<String, Any?>()
        private var clearAll = false

        override fun putString(key: String?, value: String?) = apply { if (key != null) pending[key] = value }
        override fun putStringSet(key: String?, values: MutableSet<String>?) = this
        override fun putInt(key: String?, value: Int) = apply { if (key != null) pending[key] = value }
        override fun putLong(key: String?, value: Long) = apply { if (key != null) pending[key] = value }
        override fun putFloat(key: String?, value: Float) = apply { if (key != null) pending[key] = value }
        override fun putBoolean(key: String?, value: Boolean) = apply { if (key != null) pending[key] = value }
        override fun remove(key: String?) = apply { if (key != null) pending[key] = null }
        override fun clear() = apply { clearAll = true }
        override fun commit(): Boolean {
            apply()
            return true
        }
        override fun apply() {
            if (clearAll) data.clear()
            for ((k, v) in pending) {
                if (v == null) data.remove(k) else data[k] = v
            }
        }
    }
}

internal class FakePrefsContext : ContextWrapper(null) {
    private val prefsByName = mutableMapOf<String, InMemorySharedPreferences>()

    override fun getSharedPreferences(name: String?, mode: Int): SharedPreferences =
        prefsByName.getOrPut(name ?: "default") { InMemorySharedPreferences() }
}

class CommensysWidgetBridgeTest {
    @Test
    fun widgetActionNamesAndUnreadDotPersistRoundTrip() {
        val ctx = FakePrefsContext()
        assertEquals(
            "com.commencys.app.ACTION_WIDGET_NOTIFICATIONS",
            CommensysPinchedWidgetProvider.buildPopupAction(CommensysPinchedWidgetProvider.POPUP_NOTIFICATIONS),
        )
        assertEquals(
            "com.commencys.app.ACTION_WIDGET_QUICK_SOS",
            CommensysPinchedWidgetProvider.buildPopupAction(CommensysPinchedWidgetProvider.POPUP_QUICK_SOS),
        )
        assertFalse(CommensysPinchedWidgetProvider.hasUnreadDot(ctx))
        CommensysPinchedWidgetProvider.setUnreadDot(ctx, true)
        assertTrue(CommensysPinchedWidgetProvider.hasUnreadDot(ctx))
        CommensysPinchedWidgetProvider.setUnreadDot(ctx, false)
        assertFalse(CommensysPinchedWidgetProvider.hasUnreadDot(ctx))
    }

    @Test
    fun bridgeCapturesLaunchIntentAndConsumesPopupOnce() {
        val ctx = FakePrefsContext()
        val messenger = RecordingBinaryMessenger()
        val channel = MethodChannel(messenger, "com.commencys.app/home_widget")
        val bridge = CommensysHomeWidgetBridge(ctx, channel)

        bridge.captureLaunchIntent(FakeIntent(mapOf(CommensysPinchedWidgetProvider.EXTRA_WIDGET_POPUP to "   ")))
        assertTrue(messenger.sentChannels.isEmpty())

        bridge.captureLaunchIntent(
            FakeIntent(mapOf(CommensysPinchedWidgetProvider.EXTRA_WIDGET_POPUP to " quick_sos ")),
        )
        assertEquals(listOf("com.commencys.app/home_widget"), messenger.sentChannels)

        val setRes = RecordingResult()
        bridge.onMethodCall(MethodCall("setUnreadNotificationDot", mapOf("hasUnread" to true)), setRes)
        assertTrue(setRes.hasSuccess)
        assertEquals(true, setRes.successValue)

        val stateRes = RecordingResult()
        bridge.onMethodCall(MethodCall("getWidgetState", null), stateRes)
        assertEquals(mapOf("hasUnread" to true, "pendingPopup" to "quick_sos"), stateRes.successValue)

        val firstConsume = RecordingResult()
        bridge.onMethodCall(MethodCall("consumeInitialPopup", null), firstConsume)
        assertEquals("quick_sos", firstConsume.successValue)

        val secondConsume = RecordingResult()
        bridge.onMethodCall(MethodCall("consumeInitialPopup", null), secondConsume)
        assertTrue(secondConsume.hasSuccess)
        assertNull(secondConsume.successValue)

        val unknown = RecordingResult()
        bridge.onMethodCall(MethodCall("unsupportedMethod", null), unknown)
        assertTrue(unknown.notImplementedCalled)
    }

    @Test
    fun envelopeNotificationChannelAndIdsStaySeparateFromCallChannel() {
        assertNotEquals(CallNotificationHelper.CHANNEL_ID, CommensysHomeWidgetBridge.ENVELOPE_CHANNEL_ID)
        assertNotEquals(CallNotificationHelper.NOTIF_ID, CommensysHomeWidgetBridge.ENVELOPE_NOTIF_ID)
        assertEquals("Pesan baru pada Envelope", CommensysHomeWidgetBridge.DEFAULT_ENVELOPE_TITLE)

        val ctx = FakePrefsContext()
        val messenger = RecordingBinaryMessenger()
        val channel = MethodChannel(messenger, "com.commencys.app/home_widget")
        val bridge = CommensysHomeWidgetBridge(ctx, channel)

        val showRes = RecordingResult()
        bridge.onMethodCall(
            MethodCall(
                "showEnvelopeNotification",
                mapOf("title" to "Pesan baru pada Envelope", "body" to "Relawan masuk Event"),
            ),
            showRes,
        )
        assertTrue(showRes.hasSuccess)
        assertEquals(true, showRes.successValue)

        val cancelRes = RecordingResult()
        bridge.onMethodCall(MethodCall("cancelEnvelopeNotification", null), cancelRes)
        assertTrue(cancelRes.hasSuccess)
        assertEquals(true, cancelRes.successValue)
    }
}
