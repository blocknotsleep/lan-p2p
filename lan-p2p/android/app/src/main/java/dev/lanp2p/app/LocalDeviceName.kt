package dev.lanp2p.app

import android.content.Context
import android.os.Build

/** Persists the user's custom self device name used in pairing and heartbeat sync. */
internal object LocalDeviceName {
    private const val PREFS = "lanp2p_prefs"
    private const val KEY = "self_device_name"

    @JvmStatic
    fun current(context: Context): String {
        val saved = context.applicationContext
            .getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(KEY, null)
            ?.trim()
            .orEmpty()
        return saved.ifEmpty { Build.MODEL }
    }

    @JvmStatic
    fun save(context: Context, raw: String): Boolean {
        val trimmed = raw.trim()
        if (trimmed.isEmpty() || trimmed.toByteArray(Charsets.UTF_8).size > 64) return false
        if (trimmed.any { it.isISOControl() }) return false
        context.applicationContext
            .getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY, trimmed)
            .apply()
        return true
    }
}
