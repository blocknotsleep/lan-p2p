package dev.lanp2p.app

import android.app.Application
import android.net.Uri
import android.text.format.Formatter
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.File
import java.io.FileNotFoundException
import java.text.DateFormat
import java.util.Date
import java.util.UUID

/** Owns the Compose screen state; long-running jobs belong to the application, never a sheet. */
internal class TransferModel(private val app: Application) :
    AndroidViewModel(app), TransferCenter.Listener {

    private val center = TransferCenter.get(app)
    private val transfers = Transfers(app) { _, _ -> }
    private val peers = PairedDevices()
    private val mutable = MutableStateFlow(UiState())
    val ui: StateFlow<UiState> = mutable
    private var state: UiState
        get() = mutable.value
        set(value) { mutable.value = value }
    private var active = false
    private var sharedItem: Transfers.Item? = null
    private var candidate: Transfers.Item? = null
    private var candidateLocalFile: File? = null
    private var pickId: String? = null
    private var sending: Pair<String, Transfers.Item>? = null
    private var privateFile: File? = null
    private var afterNotice: (() -> Unit)? = null
    private var fade: Job? = null
    private var importJob: Job? = null
    private var operation = false
    private val date = DateFormat.getDateInstance(DateFormat.MEDIUM)
    private val time = DateFormat.getTimeInstance(DateFormat.SHORT)
    private var deviceCache = emptyList<DeviceUi>()

    init { refresh() }

    fun attach() {
        active = true
        center.attach(this)
        state = state.copy(localName = LocalDeviceName.current(app))
        readHistory()
        refreshVault()
        updateTasks()
        if (!state.loading) offerPrivateDownload()
    }

    private fun refreshVault() {
        viewModelScope.launch {
            val items = withContext(Dispatchers.IO) { FileVault.reconcile(app) }
            if (items != state.vault) {
                state = state.copy(vault = items)
            }
        }
    }

    fun detach() {
        active = false
        center.detach(this)
        if (state.sheet == Sheet.INCOMING) clearSheet()
    }

    override fun onCleared() {
        center.detach(this)
        super.onCleared()
    }

    private fun showSize(size: Long): String =
        if (size < 0) "大小未知" else Formatter.formatShortFileSize(app, size)

    private fun fileUi(item: Transfers.Item) = FileUi(item.name(), showSize(item.size()))

    private fun readHistory() {
        val next = RecentTransfers.read(app).map { entry ->
            val direction = if (entry.output() == null) "发给" else "来自"
            val subtitle = "$direction ${entry.peer()} · ${time.format(Date(entry.time()))}"
            HistoryUi(entry.name(), subtitle, entry.output()?.toString())
        }
        if (next != state.history) {
            state = state.copy(history = next)
        }
    }

    private fun updateDevices() {
        deviceCache = peers.snapshot(date)
        val target = deviceCache.find { it.id == state.target?.id }
        if (deviceCache != state.devices || target != state.target) {
            state = state.copy(devices = deviceCache, target = target)
        }
        if (state.sheet == Sheet.CONFIRM && (target == null || target.expired || target.status == "离线")) {
            val retryFile = candidate
            clearSheet()
            if (retryFile != null) stage(retryFile)
            notify("设备已离线", "请选择其他在线设备")
        }
    }

    private fun refresh(success: String? = null) {
        state = state.copy(loading = true)
        viewModelScope.launch {
            try {
                val (local, known) = withContext(Dispatchers.IO) {
                    val id = call("status").getString("localId")
                    id to PairedDevices.parse(call("peers").getJSONArray("peers"))
                }
                peers.devices.apply { clear(); putAll(known) }
                state = state.copy(localId = local)
                center.reload(peers, known)
                updateDevices()
                state = state.copy(loading = false)
                if (success != null) notify(success)
                offerPrivateDownload()
            } catch (e: Exception) {
                if (e is CancellationException) throw e
                state = state.copy(loading = false)
                notify("读取设备失败", reason(e), "重试") { refresh() }
            }
            updateTasks()
        }
    }

    private fun call(op: String, vararg fields: Pair<String, Any>): JSONObject {
        val request = JSONObject().put("op", op)
        fields.forEach { (key, value) -> request.put(key, value) }
        return transfers.call(request)
    }

    private fun reason(error: Exception): String = when (error) {
        is SecurityException, is FileNotFoundException -> app.getString(R.string.file_access_failed)
        else -> error.message ?: "请检查网络连接后重试"
    }

    private fun doWork(title: String, action: () -> String) {
        if (operation || state.loading) return
        operation = true
        clearSheet()
        updateBusy()
        viewModelScope.launch {
            try {
                val result = withContext(Dispatchers.IO) { action() }
                refresh(result)
            } catch (e: Exception) {
                if (e is CancellationException) throw e
                notify(title, reason(e))
            } finally {
                operation = false
                updateTasks()
            }
        }
    }

    private fun updateBusy() {
        state = state.copy(busy = operation || importJob?.isActive == true || center.outgoing() != null)
    }

    override fun presence(id: String, status: PresenceMonitor.State, address: String, offer: PresenceMonitor.Offer?) {
        peers.updatePresence(id, status, address, offer)
        updateDevices()
    }

    override fun tasksChanged() = updateTasks()

    override fun peerNameChanged() {
        viewModelScope.launch {
            val known = withContext(Dispatchers.IO) {
                runCatching { PairedDevices.parse(call("peers").getJSONArray("peers")) }.getOrNull()
            } ?: return@launch
            peers.devices.apply { clear(); putAll(known) }
            updateDevices()
        }
    }

    private fun updateTasks() {
        val live = center.tasks()
        val tasks = live.map { task ->
            val baseDetail = task.detail(app)
            val detail = if (!task.subfolder.isNullOrBlank()) "$baseDetail · 分组：${task.subfolder}" else baseDetail
            TaskUi(task.id, task.peerId, task.peer, task.name, task.title(), detail,
                task.phase.name, if (task.indeterminate()) null else task.permille() / 1000f,
                task.cancellable(), task.phase == TransferCenter.Phase.REQUEST, task.subfolder)
        }
        val allowed = center.notices.canAsk()
        state = state.copy(tasks = tasks, background = center.background(), notifications = allowed)
        updateBusy()
        if (state.sheet == Sheet.INCOMING && tasks.none { it.request && it.id == state.incoming?.id }) {
            clearSheet()
        }
        if (!active || state.loading || state.sheet != null || state.busy || pickId != null) return
        val request = tasks.firstOrNull { it.request && (!allowed || center.find(it.id)?.notified != true) } ?: return
        val peer = deviceCache.find { it.id == request.peerId } ?: return
        state = state.copy(sheet = Sheet.INCOMING, target = peer, incoming = request,
            file = FileUi(request.name, request.detail))
    }

    override fun uploadFinished(result: TransferCenter.UploadResult) {
        readHistory()
        val original = sending?.takeIf { it.first == result.task().id }?.second
        if (original == null) {
            notify(result.title(), result.detail())
            return
        }
        sending = null
        if (result.delivered()) {
            notify(result.title(), result.detail())
        } else {
            stage(original)
            notify(result.title(), result.detail(), "重试") { confirm(result.task().peerId, original) }
        }
    }

    override fun receipt(task: TransferCenter.Task, file: Transfers.Published?, title: String, detail: String) {
        readHistory()
        refreshVault()
        if (file != null) {
            notify(title, detail, "查看") { state = state.copy(tab = AppTab.VAULT) }
        } else if (title == "已保存到应用内") {
            offerPrivateDownload()
        } else notify(title, detail)
    }

    private fun openHistory() { state = state.copy(sheet = Sheet.HISTORY) }

    private fun clearSheet() {
        state = state.copy(sheet = null, target = null, incoming = null, file = null)
        candidate = null
        candidateLocalFile = null
    }

    fun dismiss() {
        clearSheet()
        updateTasks()
    }

    private fun stage(item: Transfers.Item?) {
        sharedItem = item
        state = state.copy(shared = item?.let(::fileUi))
    }

    fun importFile(uri: Uri?, targetId: String? = null) {
        if (center.outgoing() != null || operation) {
            notify("已有任务在进行", "完成后再打开这份文件")
            return
        }
        importJob?.cancel()
        sending = null
        clearSheet()
        stage(null)
        clearNotice()
        state = state.copy(busy = true)
        importJob = viewModelScope.launch {
            try {
                val file = withContext(Dispatchers.IO) { transfers.inspect(uri) }
                if (targetId == null || state.loading) stage(file) else confirm(targetId, file)
            } catch (e: Exception) {
                if (e is CancellationException) throw e
                notify("无法打开文件", reason(e))
            } finally {
                if (importJob === coroutineContext[Job]) {
                    importJob = null
                    updateTasks()
                }
            }
        }
    }

    fun pick(): String? {
        val target = state.target ?: return null
        if (!target.online || state.busy) return null
        clearSheet()
        pickId = target.id
        return target.id
    }

    fun picked(uri: Uri?, savedPeer: String?) {
        val id = pickId ?: savedPeer
        pickId = null
        if (uri != null && id != null) importFile(uri, id) else updateTasks()
    }

    private fun confirm(id: String, file: Transfers.Item) {
        val target = deviceCache.find { it.id == id }
        if (target == null || target.expired || target.status == "离线") {
            stage(file)
            notify("设备不可用，请重新选择")
            return
        }
        candidate = file
        state = state.copy(sheet = Sheet.CONFIRM, target = target, file = fileUi(file))
    }

    private fun send(customName: String? = null) {
        val peer = peers.get(state.target?.id) ?: return
        val localFile = candidateLocalFile
        val item = candidate
        if (state.sheet != Sheet.CONFIRM || !peer.online() || peer.expired() || !active || state.busy) return
        val id = UUID.randomUUID().toString()
        stage(null)
        clearSheet()
        clearNotice()
        if (localFile != null) {
            center.uploadLocal(id, peer, peers.label(peer), localFile, customName)
        } else if (item != null) {
            sending = id to item
            center.upload(id, peer, peers.label(peer), item, customName)
        }
    }

    private fun offerPrivateDownload() {
        if (state.shared != null || state.sheet != null || !active) return
        val file = transfers.pending() ?: return
        privateFile = file
        notify("文件已保存到应用内", file.name, "另存到…") { /* Handled by the Activity. */ }
    }
    fun privateExport(): File? = if (state.noticeAction == "另存到…") privateFile else null

    fun export(file: File, uri: Uri) {
        viewModelScope.launch {
            try {
                withContext(Dispatchers.IO) {
                    transfers.export(file, uri)
                    file.delete()
                }
                privateFile = null
                RecentTransfers.persist(app, file.name, "应用内文件", uri)
                readHistory()
                notify("保存完成", file.name)
                offerPrivateDownload()
            } catch (e: Exception) {
                if (e is CancellationException) throw e
                notify("保存未完成", reason(e), "另存到…") {}
            }
        }
    }

    fun notify(title: String, detail: String = "", action: String = "", handler: (() -> Unit)? = null) {
        fade?.cancel()
        afterNotice = handler
        state = state.copy(notice = title, noticeDetail = detail, noticeAction = action)
        if (action.isEmpty()) fade = viewModelScope.launch { delay(5500); clearNotice() }
    }

    private fun clearNotice() {
        fade?.cancel()
        afterNotice = null
        state = state.copy(notice = "", noticeDetail = "", noticeAction = "")
    }

    fun grantNotifications(background: Boolean) {
        if (background && center.notices.canAsk()) center.enableBackground()
        updateTasks()
    }

    fun handle(action: Act) {
        when (action) {
            is Act.SwitchTab -> {
                state = state.copy(tab = action.tab)
                if (action.tab == AppTab.VAULT) refreshVault()
            }
            is Act.Show -> {
                val target = action.peerId?.let { id -> deviceCache.find { it.id == id } } ?: state.target
                state = state.copy(sheet = action.sheet, target = target)
                if (action.sheet == Sheet.VAULT_PICK) refreshVault()
            }
            is Act.Tap -> {
                if (state.busy) return
                val target = deviceCache.find { it.id == action.id } ?: return
                val file = sharedItem
                if (file != null) confirm(target.id, file)
                else state = state.copy(sheet = Sheet.DEVICE, target = target)
            }
            is Act.PairCode -> {
                val addr = PairInput.address(action.address) ?: return
                val code = PairInput.digits(action.code) ?: return
                doWork("配对未完成") {
                    val reply = call("pair_code", "name" to LocalDeviceName.current(app), "address" to addr, "code" to code)
                    "已连接 " + reply.getString("peer")
                }
            }
            is Act.PairInvite -> doWork("配对未完成") {
                val reply = call("pair", "name" to LocalDeviceName.current(app), "invite" to action.invite.trim())
                "已连接 " + reply.getString("peer")
            }
            is Act.RenameSelf -> {
                if (LocalDeviceName.save(app, action.name)) {
                    val updated = LocalDeviceName.current(app)
                    state = state.copy(localName = updated)
                    notify("本机名称已更新", "下次心跳将同步给已配对电脑")
                } else {
                    notify("名称无效", "需为 1–64 字节且不含控制字符")
                }
            }
            is Act.Save -> {
                val id = state.target?.id ?: return
                doWork("保存失败") {
                    call("preferences", "peerId" to id, "nickname" to action.nickname.trim(),
                        "autoAccept" to action.autoAccept)
                    "设备设置已保存"
                }
            }
            is Act.Address -> {
                val id = state.target?.id ?: return
                val next = PairInput.address(action.address) ?: return
                clearSheet()
                peers.updatePresence(id, PresenceMonitor.State.SEARCHING, next, null)
                updateDevices()
                center.setAddress(id, next)
                notify("正在验证新地址")
            }
            Act.Revoke -> {
                val id = state.target?.id ?: return
                doWork("移除失败") {
                    call("revoke", "peerId" to id)
                    "已解除配对"
                }
            }
            is Act.Task -> {
                if (state.sheet == Sheet.INCOMING && state.incoming?.id != action.id) return
                if (state.sheet == Sheet.INCOMING) clearSheet()
                center.act(action.id, action.action)
                updateTasks()
            }
            is Act.AcceptBatch -> {
                val pending = state.tasks.filter { it.request }
                val folder = action.folder.trim().ifEmpty { null }
                if (folder != null && !FileVault.validComponent(folder)) {
                    notify("文件夹名不合法")
                    return
                }
                pending.forEach { center.act(it.id, TransferNotices.ACCEPT, folder) }
                updateTasks()
            }
            is Act.ConfirmSend -> send(action.customName)
            is Act.VaultRename -> {
                viewModelScope.launch {
                    val res = withContext(Dispatchers.IO) { FileVault.rename(app, action.relPath, action.newName) }
                    res.onSuccess { refreshVault(); notify("已重命名") }
                        .onFailure { notify("重命名失败", it.message.orEmpty()) }
                }
            }
            is Act.VaultDelete -> {
                viewModelScope.launch {
                    val res = withContext(Dispatchers.IO) { FileVault.delete(app, action.relPath) }
                    res.onSuccess { refreshVault(); notify("已从文件库移除") }
                        .onFailure { notify("移除失败", it.message.orEmpty()) }
                }
            }
            is Act.VaultPickConfirm -> {
                val peerUi = state.target ?: return
                val peer = peers.get(peerUi.id) ?: return
                val files = action.relPaths.mapNotNull { FileVault.fileFor(app, it) }.filter { it.isFile }
                if (files.isEmpty()) return
                if (files.size == 1) {
                    val only = files.first()
                    candidate = null
                    candidateLocalFile = only
                    state = state.copy(sheet = Sheet.CONFIRM, target = peerUi, file = FileUi(only.name, showSize(only.length())))
                } else {
                    clearSheet()
                    val items = files.map { Transfers.Item(FileVault.contentUri(app, it), it.name, it.length()) }
                    if (!center.startShare(peer, peers.label(peer), items)) {
                        notify("发送未开始", "请确认电脑在线且无其他发送任务")
                    }
                }
            }
            Act.ToggleBackground -> if (center.background()) center.disableBackground() else center.enableBackground()
            Act.Send -> send(null)
            Act.Dismiss -> dismiss()
            Act.CloseShare -> stage(null)
            is Act.Filter -> state = state.copy(onlineOnly = action.online)
            Act.NoticeClick -> {
                val callback = afterNotice
                clearNotice()
                callback?.invoke()
            }
            Act.NoticeClose -> clearNotice()
            else -> Unit // File picker, camera and runtime permissions belong to the Activity.
        }
    }
}
