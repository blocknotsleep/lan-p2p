package dev.lanp2p.app

import androidx.compose.material3.lightColorScheme
import androidx.compose.ui.graphics.Color
import java.text.DateFormat
import java.util.Date

internal val Ink = Color(0xFF172E2B)
internal val Brand = Color(0xFF08765D)
internal val Muted = Color(0xFF617772)
internal val CanvasBg = Color(0xFFF4F7F6)
internal val Mist = Color(0xFFE4F5EC)
internal val AppColors = lightColorScheme(
    primary = Brand, onPrimary = Color.White, primaryContainer = Mist,
    secondary = Brand, onSecondary = Color.White, onPrimaryContainer = Ink,
    surface = Color.White, background = CanvasBg, onSurface = Ink,
    onBackground = Ink, onSurfaceVariant = Muted, surfaceTint = Brand
)

internal data class DeviceUi(
    val id: String, val name: String, val nickname: String, val title: String,
    val address: String, val expires: String, val autoAccept: Boolean,
    val status: String, val online: Boolean, val expired: Boolean, val tone: Int
)
internal fun PairedDevices.snapshot(date: DateFormat) = devices.values.map { p ->
    DeviceUi(p.id, p.name, p.nickname, label(p), p.address,
        date.format(Date(p.expires * 1000L)), p.autoAccept, p.status(),
        p.online() && !p.expired(), p.expired(), p.id.take(2).toInt(16) % 6)
}
internal data class FileUi(val name: String, val size: String)
internal data class HistoryUi(val name: String, val note: String, val uri: String?)
internal data class TaskUi(
    val id: String, val peerId: String, val peer: String, val name: String,
    val title: String, val detail: String, val phase: String, val progress: Float?,
    val cancellable: Boolean, val request: Boolean
)
internal enum class Sheet { ADD, CODE, PASTE, DEVICE, DETAILS, ADDRESS, REVOKE, CONFIRM, INCOMING, TASKS, HISTORY, SELF }
internal data class UiState(
    val devices: List<DeviceUi> = emptyList(),
    val tasks: List<TaskUi> = emptyList(),
    val history: List<HistoryUi> = emptyList(),
    val localName: String = android.os.Build.MODEL,
    val localId: String = "",
    val onlineOnly: Boolean = false,
    val loading: Boolean = true,
    val busy: Boolean = false,
    val background: Boolean = false,
    val notifications: Boolean = false,
    val shared: FileUi? = null,
    val sheet: Sheet? = null,
    val target: DeviceUi? = null,
    val file: FileUi? = null,
    val incoming: TaskUi? = null,
    val notice: String = "",
    val noticeDetail: String = "",
    val noticeAction: String = ""
)
internal sealed interface Act {
    data class Show(val sheet: Sheet, val peerId: String? = null) : Act
    data class Filter(val online: Boolean) : Act
    data class Tap(val id: String) : Act
    data class Open(val uri: String, val name: String) : Act
    data class PairCode(val address: String, val code: String) : Act
    data class PairInvite(val invite: String) : Act
    data class Save(val nickname: String, val autoAccept: Boolean) : Act
    data class Address(val address: String) : Act
    data class Task(val id: String, val action: String) : Act
    data object Dismiss : Act
    data object CloseShare : Act
    data object Scan : Act
    data object Pick : Act
    data object Send : Act
    data object Revoke : Act
    data object EnableNotifications : Act
    data object ToggleBackground : Act
    data object NoticeClick : Act
    data object NoticeClose : Act
}
