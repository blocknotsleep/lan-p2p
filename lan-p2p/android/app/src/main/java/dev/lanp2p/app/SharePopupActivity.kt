package dev.lanp2p.app

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.getValue
import androidx.lifecycle.compose.collectAsStateWithLifecycle

/** Lives over the caller only. The launcher activity is never part of this flow. */
class SharePopupActivity : ComponentActivity() {
    private val model by viewModels<SharePopupModel>()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        L10n.init(this)
        enableEdgeToEdge()
        if (!model.initialized) model.prepare(intent.documents())
        setContent {
            val state by model.ui.collectAsStateWithLifecycle()
            MaterialTheme(colorScheme = appColorScheme()) {
                SharePopup(state, onClose = { finish() }) { id, singleName, groupFolder, batchPrefix ->
                    if (!isFinishing && model.sendTo(id, singleName, groupFolder, batchPrefix)) finish()
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        model.prepare(intent.documents())
    }

    override fun onResume() {
        super.onResume()
        model.attach()
    }

    override fun onPause() {
        model.detach()
        super.onPause()
    }

    @Suppress("DEPRECATION")
    private fun Intent.documents(): List<Uri> = runCatching {
        val streams = when (action) {
            Intent.ACTION_VIEW -> listOfNotNull(data)
            Intent.ACTION_SEND -> listOfNotNull(getParcelableExtra<Uri>(Intent.EXTRA_STREAM))
            Intent.ACTION_SEND_MULTIPLE -> getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM).orEmpty()
            else -> return emptyList()
        }
        val items = streams.ifEmpty {
            val clip = clipData ?: return emptyList()
            List(clip.itemCount) { clip.getItemAt(it).uri ?: return emptyList() }
        }
        if (action != Intent.ACTION_SEND_MULTIPLE && items.size != 1) return emptyList()
        require(items.all { it.scheme == "content" && !it.authority.isNullOrEmpty() })
        items.distinct()
    }.getOrDefault(emptyList())
}
