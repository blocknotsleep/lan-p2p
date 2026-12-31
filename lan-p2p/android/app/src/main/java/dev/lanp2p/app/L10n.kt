package dev.lanp2p.app

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import java.util.Locale

internal enum class AppLanguage(val code: String) {
    SYSTEM("system"),
    ZH("zh"),
    EN("en");

    fun shortLabel(): String = when (this) {
        SYSTEM -> "自动"
        ZH -> "中文"
        EN -> "EN"
    }
}

/** Reactive localization module for Android (`System / 简体中文 / English`). */
internal object L10n {
    private const val PREFS = "lanp2p_prefs"
    private const val KEY = "language"

    var language by mutableStateOf(AppLanguage.SYSTEM)
        private set

    fun init(context: Context) {
        val saved = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, "system")
        language = AppLanguage.entries.firstOrNull { it.code == saved } ?: AppLanguage.SYSTEM
    }

    fun select(context: Context, lang: AppLanguage) {
        language = lang
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString(KEY, lang.code).apply()
    }

    val isEnglish: Boolean
        get() = when (language) {
            AppLanguage.ZH -> false
            AppLanguage.EN -> true
            AppLanguage.SYSTEM -> !Locale.getDefault().language.startsWith("zh")
        }

    @Composable
    fun t(zh: String, en: String): String = if (isEnglish) en else zh
}
