package com.commencys.app

import com.commencys.app.calls.CallNotificationHelper
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AudioAndCallChannelTest {
    @Test
    fun audioHandlerRejectsBlankUrlAndHandlesIdleControls() {
        val ctx = FakePrefsContext()
        val channel = MethodChannel(RecordingBinaryMessenger(), "com.commencys.app/audio")
        val handler = AudioChannelHandler(ctx, channel)

        assertEquals(emptyMap<String, String>(), AudioChannelHandler.buildAuthHeaders(null))
        assertEquals(emptyMap<String, String>(), AudioChannelHandler.buildAuthHeaders("   "))
        assertEquals(
            mapOf("Authorization" to "Bearer tok-123"),
            AudioChannelHandler.buildAuthHeaders("Bearer tok-123"),
        )

        val blankUrl = RecordingResult()
        handler.onMethodCall(MethodCall("play", mapOf("url" to "  ")), blankUrl)
        assertEquals("INVALID_URL", blankUrl.errorCode)

        for (method in listOf("pause", "resume", "stop")) {
            val res = RecordingResult()
            handler.onMethodCall(MethodCall(method, null), res)
            assertTrue("Expected success for $method", res.hasSuccess)
        }

        val seekRes = RecordingResult()
        handler.onMethodCall(MethodCall("seek", mapOf("positionMs" to 1500)), seekRes)
        assertTrue(seekRes.hasSuccess)

        val posRes = RecordingResult()
        handler.onMethodCall(MethodCall("position", null), posRes)
        assertEquals(0, posRes.successValue)

        val durRes = RecordingResult()
        handler.onMethodCall(MethodCall("duration", null), durRes)
        assertEquals(0, durRes.successValue)

        val unknown = RecordingResult()
        handler.onMethodCall(MethodCall("nonExistent", null), unknown)
        assertTrue(unknown.notImplementedCalled)
    }

    @Test
    fun callNotificationHelperFormatsTitlesAndDrainsLaunchPayloadOnce() {
        assertEquals(
            "Panggilan Video • Relawan Budi",
            CallNotificationHelper.formatIncomingCallTitle("video", "Relawan Budi"),
        )
        assertEquals(
            "Panggilan Suara • Pelapor Siti",
            CallNotificationHelper.formatIncomingCallTitle("voice", "Pelapor Siti"),
        )

        val ctx = FakePrefsContext()
        val messenger = RecordingBinaryMessenger()
        val channel = MethodChannel(messenger, "com.commencys.app/calls")
        val helper = CallNotificationHelper(ctx, channel)

        val payloadJson = """{"callId":"call-42","mediaType":"voice"}"""
        helper.captureLaunchIntent(
            FakeIntent(mapOf(CallNotificationHelper.EXTRA_INCOMING_CALL_JSON to " $payloadJson ")),
        )
        assertEquals(listOf("com.commencys.app/calls"), messenger.sentChannels)

        val first = RecordingResult()
        helper.onMethodCall(MethodCall("consumeLaunchCallPayload", null), first)
        assertEquals(payloadJson, first.successValue)

        val second = RecordingResult()
        helper.onMethodCall(MethodCall("consumeLaunchCallPayload", null), second)
        assertTrue(second.hasSuccess)
        assertNull(second.successValue)

        val cancel = RecordingResult()
        helper.onMethodCall(MethodCall("cancelIncomingCallNotification", null), cancel)
        assertEquals(true, cancel.successValue)

        val perm = RecordingResult()
        helper.onMethodCall(MethodCall("requestNotificationPermission", null), perm)
        assertEquals(true, perm.successValue)

        val spk = RecordingResult()
        helper.onMethodCall(MethodCall("setSpeakerphone", mapOf("enabled" to true)), spk)
        assertEquals(true, spk.successValue)

        val mic = RecordingResult()
        helper.onMethodCall(MethodCall("setMicrophoneMute", mapOf("muted" to true)), mic)
        assertEquals(true, mic.successValue)

        val reset = RecordingResult()
        helper.onMethodCall(MethodCall("resetCallAudioMode", null), reset)
        assertEquals(true, reset.successValue)

        val unknown = RecordingResult()
        helper.onMethodCall(MethodCall("unknownCallOp", null), unknown)
        assertTrue(unknown.notImplementedCalled)
    }
}
