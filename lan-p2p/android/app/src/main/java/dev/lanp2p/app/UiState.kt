package dev.lanp2p.app

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import java.text.DateFormat
import java.util.Date

internal val Ink = Color(0xFF1F2329)
internal val Brand = Color(0xFF1A73E8)
internal val Muted = Color(0xFF6B7280)
internal val CanvasBg = Color(0xFFF4F6FA)
internal val Mist = Color(0xFFE8F0FE)
internal val AppLightColors = lightColorScheme(
    primary = Color(0xFF1A73E8),
    onPrimary = Color.White,
    primaryContainer = Color(0xFFE8F0FE),
    onPrimaryContainer = Color(0xFF1557B0),
    secondary = Color(0xFF1A73E8),
    onSecondary = Color.White,
    background = Color(0xFFF4F6FA),
    onBackground = Color(0xFF1F2329),
    surface = Color.White,
    onSurface = Color(0xFF1F2329),
    surfaceVariant = Color(0xFFEDF1F7),
    onSurfaceVariant = Color(0xFF6B7280),
    outlineVariant = Color(0xFFE5E9F0),
    surfaceTint = Color(0xFF1A73E8)
)
internal val AppDarkColors = darkColorScheme(
    primary = Color(0xFF4D9EFF),
    onPrimary = Color.White,
    primaryContainer = Color(0xFF192C47),
    onPrimaryContainer = Color(0xFFB5D4FF),
    secondary = Color(0xFF4D9EFF),
    onSecondary = Color.White,
    background = Color(0xFF111317),
    onBackground = Color(0xFFF2F4F8),
    surface = Color(0xFF1C1F26),
    onSurface = Color(0xFFF2F4F8),
    surfaceVariant = Color(0xFF252A34),
    onSurfaceVariant = Color(0xFF949DAA),
    outlineVariant = Color(0xFF2E3440),
    surfaceTint = Color(0xFF4D9EFF)
)
internal val AppColors = AppLightColors
@Composable
internal fun appColorScheme() = if (isSystemInDarkTheme()) AppDarkColors else AppLightColors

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
    val cancellable: Boolean, val request: Boolean, val folder: String? = null
)
internal enum class AppTab { DEVICES, TRANSFERS, VAULT }
internal enum class Sheet { ADD, CODE, PASTE, DEVICE, DETAILS, ADDRESS, REVOKE, CONFIRM, INCOMING, TASKS, HISTORY, SELF, VAULT_PICK }
internal data class UiState(
    val tab: AppTab = AppTab.DEVICES,
    val devices: List<DeviceUi> = emptyList(),
    val tasks: List<TaskUi> = emptyList(),
    val history: List<HistoryUi> = emptyList(),
    val vault: List<VaultEntry> = emptyList(),
    val localName: String = android.os.Build.MODEL,
    val localId: String = "",
    val onlineOnly: Boolean = false,
    val loading: Boolean = true,
    val busy: Boolean = false,
    val background: Boolean = false,
    val notifications: Boolean = false,
    val shared: FileUi? = null,
    val sharedCount: Int = 0,
    val sheet: Sheet? = null,
    val target: DeviceUi? = null,
    val file: FileUi? = null,
    val incoming: TaskUi? = null,
    val notice: String = "",
    val noticeDetail: String = "",
    val noticeAction: String = ""
)
internal sealed interface Act {
    data class SwitchTab(val tab: AppTab) : Act
    data class Show(val sheet: Sheet, val peerId: String? = null) : Act
    data class Filter(val online: Boolean) : Act
    data class Tap(val id: String) : Act
    data class Open(val uri: String, val name: String) : Act
    data class PairCode(val address: String, val code: String) : Act
    data class PairInvite(val invite: String) : Act
    data class Save(val nickname: String, val autoAccept: Boolean) : Act
    data class RenameSelf(val name: String) : Act
    data class Address(val address: String) : Act
    data class Task(val id: String, val action: String) : Act
    data class AcceptBatch(val folder: String) : Act
    data class ConfirmSend(val customName: String?) : Act
    data class VaultPreview(val relPath: String, val name: String) : Act
    data class VaultExport(val relPath: String, val name: String) : Act
    data class VaultRename(val relPath: String, val newName: String) : Act
    data class VaultDelete(val relPath: String) : Act
    data class VaultPickConfirm(val relPaths: List<String>) : Act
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
