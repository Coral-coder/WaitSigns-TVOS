package com.lightwave.wait

import android.content.Context
import com.lightwave.wait.core.KeyValue

/** Small values kept between launches (settings, shows, the remembered transmitter). */
class Prefs(context: Context) : KeyValue {
    private val prefs = context.getSharedPreferences("parkpulse", Context.MODE_PRIVATE)

    override fun get(key: String): String? = prefs.getString(key, null)

    override fun put(key: String, value: String?) {
        val edit = prefs.edit()
        if (value == null) edit.remove(key) else edit.putString(key, value)
        edit.apply()
    }

    /** Written to storage before returning, for a value that must survive the app being closed at once. */
    fun putNow(key: String, value: String?) {
        val edit = prefs.edit()
        if (value == null) edit.remove(key) else edit.putString(key, value)
        edit.commit()
    }
}
