package com.lightwave.wait.core

/** The yule log's own switches, kept between launches. Both start off. */
class YuleChoices(private val kv: KeyValue) {
    /** The whole fire at half its real speed. */
    var halfSpeed: Boolean
        get() = kv.get(HALF) == "1"
        set(value) = kv.put(HALF, if (value) "1" else null)

    /** The brand burnt into the end of each log. */
    var brand: Boolean
        get() = kv.get(BRAND) == "1"
        set(value) = kv.put(BRAND, if (value) "1" else null)

    private companion object {
        const val HALF = "yule.halfSpeed"
        const val BRAND = "yule.brand"
    }
}
