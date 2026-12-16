package com.lightwave.wait

import com.lightwave.wait.core.Adverts
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AdvertsTest {
    /** The transmitter's service id the way it goes over the air: lowest byte first. */
    private val service = byteArrayOf(
        0xFB.toByte(), 0x34, 0x9B.toByte(), 0x5F, 0x80.toByte(), 0x00, 0x00, 0x80.toByte(),
        0x00, 0x10, 0x00, 0x00, 0x01, 0x00, 0x83.toByte(), 0xA7.toByte(),
    )

    private fun part(type: Int, body: ByteArray): ByteArray =
        byteArrayOf((body.size + 1).toByte(), type.toByte()) + body

    private fun tagged(tag: String) = part(0x21, service + tag.toByteArray())

    @Test fun readsNameAndServiceData() {
        val parsed = Adverts.parse(part(0x01, byteArrayOf(0x06)) + tagged("MM_ESP") + part(0x09, "MM_ESP".toByteArray()))
        assertEquals("MM_ESP", parsed.localName)
        assertEquals("MM_ESP", String(parsed.serviceData[Adverts.SERVICE_UUID]!!))
    }

    @Test fun shortIdsAreWidenedToFullOnes() {
        val parsed = Adverts.parse(part(0x16, byteArrayOf(0x0F, 0x18, 0x64)))
        assertEquals(listOf("0000180F-0000-1000-8000-00805F9B34FB"), parsed.serviceData.keys.toList())
        assertEquals(1, parsed.serviceData.values.first().size)
    }

    @Test fun transmitterIsToldFromAPhoneRelay() {
        assertTrue(Adverts.isTransmitter(null, tagged("MM_ESP")))
        assertTrue(Adverts.isTransmitter(null, part(0x09, "MM_ESP".toByteArray())))
        assertTrue(Adverts.isTransmitter("MagicMaker-ESP32", null))
        // A phone relaying for Magic Maker carries the same service but its own tag.
        assertFalse(Adverts.isTransmitter(null, tagged("MM_AND")))
        assertFalse(Adverts.isTransmitter("MM_ESP", tagged("MM_AND")))
        assertFalse(Adverts.isTransmitter("Soundbar", part(0x09, "Soundbar".toByteArray())))
        assertFalse(Adverts.isTransmitter(null, null))
    }

    @Test fun brokenAdvertsAreReadAsFarAsTheyGo() {
        val whole = part(0x09, "MM_ESP".toByteArray()) + tagged("MM_ESP")
        // Cut short in the middle of the second part, then padded with zeros as Android does.
        val cut = whole.copyOf(whole.size - 5) + ByteArray(4)
        val parsed = Adverts.parse(cut)
        assertEquals("MM_ESP", parsed.localName)
        assertTrue(parsed.serviceData.isEmpty())
        assertNull(Adverts.parse(ByteArray(0)).localName)
        assertNull(Adverts.parse(byteArrayOf(0x05)).localName)
    }
}
