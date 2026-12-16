package com.lightwave.wait.core

import java.util.Locale

/**
 * Reads Bluetooth LE adverts to tell the ESP32 transmitter from everything else, the same way
 * the Apple apps do: its service-data tag or its name ("MM_ESP"; older builds
 * "MagicMaker-ESP32"). A phone running Magic Maker as a relay tags the same service "MM_AND" and
 * is never linked.
 */
object Adverts {
    const val SERVICE_UUID = "A7830001-0000-1000-8000-00805F9B34FB"
    const val TRANSMIT_UUID = "A7830002-0000-1000-8000-00805F9B34FB"
    val ESP32_NAMES = listOf("MM_ESP", "MagicMaker-ESP32")
    const val ANDROID_TAG = "MM_AND"
    private const val BASE_TAIL = "-0000-1000-8000-00805F9B34FB"

    class Parsed(val localName: String?, val serviceData: Map<String, ByteArray>)

    /**
     * Walks the raw advert (and scan response, which Android appends). Done by hand because old
     * Android versions only understand service data with a 16-bit id.
     */
    fun parse(record: ByteArray?): Parsed {
        var name: String? = null
        val data = HashMap<String, ByteArray>()
        if (record == null) return Parsed(null, data)
        var i = 0
        while (i < record.size) {
            val len = record[i].toInt() and 0xFF
            if (len == 0 || i + 1 + len > record.size) break
            val type = record[i + 1].toInt() and 0xFF
            val start = i + 2
            val end = i + 1 + len
            when (type) {
                0x08, 0x09 -> if (type == 0x09 || name == null) name = String(record, start, end - start, Charsets.UTF_8)
                0x16 -> if (end - start >= 2) {
                    data[String.format(Locale.US, "0000%02X%02X", record[start + 1], record[start]) + BASE_TAIL] =
                        record.copyOfRange(start + 2, end)
                }
                0x20 -> if (end - start >= 4) {
                    data[String.format(Locale.US, "%02X%02X%02X%02X", record[start + 3], record[start + 2], record[start + 1], record[start]) + BASE_TAIL] =
                        record.copyOfRange(start + 4, end)
                }
                0x21 -> if (end - start >= 16) {
                    val hex = StringBuilder()
                    for (k in 15 downTo 0) {
                        hex.append(String.format(Locale.US, "%02X", record[start + k]))
                        if (k == 12 || k == 10 || k == 8 || k == 6) hex.append('-')
                    }
                    data[hex.toString()] = record.copyOfRange(start + 16, end)
                }
            }
            i = end
        }
        return Parsed(name, data)
    }

    fun isTransmitter(deviceName: String?, record: ByteArray?): Boolean {
        val parsed = parse(record)
        val tag = parsed.serviceData[SERVICE_UUID]?.let { String(it, Charsets.UTF_8) }
        if (tag != null) {
            if (tag.startsWith(ANDROID_TAG)) return false
            if (tag.startsWith("MM_ESP")) return true
        }
        for (n in listOfNotNull(parsed.localName, deviceName)) {
            if (ESP32_NAMES.any { n.startsWith(it) }) return true
        }
        return false
    }
}
