package com.commencys.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class MainActivityHelpersTest {
    @Test
    fun normalizeDialablePhoneSanitizesValidNumbersAndRejectsUnsafeInput() {
        assertEquals("+628123456789", MainActivity.normalizeDialablePhone(" +62 812-3456 (789) "))
        assertEquals("0217863444", MainActivity.normalizeDialablePhone("021-786-3444"))
        assertNull(MainActivity.normalizeDialablePhone("1234"))
        assertNull(MainActivity.normalizeDialablePhone("+62812;drop"))
        assertNull(MainActivity.normalizeDialablePhone("tel:0812345678"))
        assertNull(MainActivity.normalizeDialablePhone(null))
        assertNull(MainActivity.normalizeDialablePhone("1234567890123456789"))
    }

    @Test
    fun resolveOrientedVideoDimensionsSwapsOnQuarterTurns() {
        assertEquals(Pair(1920, 1080), MainActivity.resolveOrientedVideoDimensions(1920, 1080, 0))
        assertEquals(Pair(1080, 1920), MainActivity.resolveOrientedVideoDimensions(1920, 1080, 90))
        assertEquals(Pair(1920, 1080), MainActivity.resolveOrientedVideoDimensions(1920, 1080, 180))
        assertEquals(Pair(1080, 1920), MainActivity.resolveOrientedVideoDimensions(1920, 1080, 270))
        assertEquals(Pair(1080, 1920), MainActivity.resolveOrientedVideoDimensions(1920, 1080, -90))
    }
}
