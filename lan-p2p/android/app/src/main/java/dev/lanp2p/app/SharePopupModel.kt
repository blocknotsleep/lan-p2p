package dev.lanp2p.app

import android.app.Application
import android.net.Uri
import android.text.format.Formatter
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.text.DateFormat

/** Only file metadata and verified peer presence. No pairing, history or incoming UI. */
internal class SharePopupModel(private val app: Application) :
    AndroidViewModel(app), TransferCenter.DeviceListener {
    private val center = TransferCenter.get(app)
    private val transfers = Transfers(app) { _, _ -> }
    private val peers = PairedDevices()
    private val date = DateFormat.getDateInstance(DateFormat.MEDIUM)
    private val state = MutableStateFlow(UiState())
    val ui = state.asStateFlow()
    private var files = emptyList<Transfers.Item>()
    private var loading: Job? = null
    private var active = false
    private var submitted = false
    val initialized get() = loading != null

    fun attach() {
        active = true
        center.attachPopup(this)
    }

    fun detach() {
        active = false
        center.detach(this)
    }

    override fun onCleared() {
        detach()
        super.onCleared()
    }

    private fun size(bytes: Long) =
        if (bytes < 0) "大小未知" else Formatter.formatShortFileSize(app, bytes)

    fun prepare(uris: List<Uri>) {
        loading?.cancel()
        files = emptyList()
        submitted = false
        state.value = UiState()
        loading = viewModelScope.launch {
            try {
                val (known, documents) = withContext(Dispatchers.IO) {
                    require(uris.isNotEmpty())
                    val items = uris.map { transfers.inspect(it) }
                    val result = transfers.call(JSONObject().put("op", "peers"))
                    PairedDevices.parse(result.getJSONArray("peers")) to items
                }
                peers.devices.apply { clear(); putAll(known) }
                center.reload(peers, known)
                files = documents
                val summary = if (documents.size == 1) {
                    documents.first().let { FileUi(it.name(), size(it.size())) }
                } else {
                    val total = if (documents.any { it.size() < 0 }) -1L else documents.sumOf { it.size() }
                    FileUi("${documents.size} 个文件", size(total))
                }
                state.value = UiState(loading = false, devices = peers.snapshot(date),
                    shared = summary)
                tasksChanged()
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                state.value = UiState(loading = false, notice = "无法准备分享", noticeDetail = "请选择可读取的本地文件后重试")
            }
        }
    }

    override fun presence(id: String, status: PresenceMonitor.State, address: String, offer: PresenceMonitor.Offer?) {
        peers.updatePresence(id, status, address, offer)
        state.value = state.value.copy(devices = peers.snapshot(date))
    }

    override fun tasksChanged() {
        if (submitted || files.isEmpty()) return
        val busy = center.outgoing() != null
        if (busy != state.value.busy) {
            state.value = state.value.copy(busy = busy,
                notice = if (busy) "正在发送其他文件，请稍候" else "")
        }
    }

    fun sendTo(id: String): Boolean {
        val current = state.value
        if (!active || submitted || files.isEmpty() || current.loading || current.busy) return false
        val peer = peers.get(id) ?: return false
        if (!peer.online() || peer.expired()) return false
        submitted = true
        if (center.startShare(peer, peers.label(peer), files)) return true
        submitted = false
        state.value = current.copy(notice = "无法开始发送，请检查连接和文件权限后重试")
        return false
    }
}
