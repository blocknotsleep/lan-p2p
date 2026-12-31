package dev.lanp2p.app

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

@Composable
internal fun TransferList(state: UiState, onAction: (Act) -> Unit) {
    val colors = MaterialTheme.colorScheme
    if (state.tasks.isEmpty()) {
        Text(L10n.t("暂无传输", "No transfers"), Modifier.fillMaxWidth().padding(vertical = 30.dp),
            textAlign = TextAlign.Center, color = colors.onSurfaceVariant, fontSize = 14.sp)
    }
    val incomingRequests = state.tasks.filter { it.request }
    if (incomingRequests.size > 1) {
        val suggestedFolder = incomingRequests.firstNotNullOfOrNull { it.folder?.takeIf(String::isNotBlank) }.orEmpty()
        var subfolder by remember(suggestedFolder) { mutableStateOf(suggestedFolder) }
        val trimmed = subfolder.trim()
        val valid = trimmed.isEmpty() || FileVault.validComponent(trimmed)
        Column(
            Modifier.fillMaxWidth().background(colors.primaryContainer.copy(alpha = 0.5f), RoundedCornerShape(14.dp)).padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            Text(
                L10n.t("收到 ${incomingRequests.size} 个文件 · 存入今日子文件夹（可选）",
                    "${incomingRequests.size} incoming · Subfolder under today (optional)"),
                fontWeight = FontWeight.SemiBold, fontSize = 13.sp, color = colors.onSurface
            )
            OutlinedTextField(
                value = subfolder,
                onValueChange = { subfolder = it },
                modifier = Modifier.fillMaxWidth(),
                singleLine = true,
                shape = RoundedCornerShape(10.dp),
                placeholder = { Text(L10n.t("不填则直接存入 ${FileVault.today()}/", "Leave empty for ${FileVault.today()}/")) },
                isError = !valid
            )
            if (!valid) {
                Text(L10n.t("文件夹名不合法，请勿包含路径符号或以句点开头", "Invalid folder name"),
                    color = WarningRed, fontSize = 11.5.sp)
            }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                SheetButton(L10n.t("全部拒绝", "Decline All"), Modifier.weight(1f), false) {
                    incomingRequests.forEach { onAction(Act.Task(it.id, "decline")) }
                }
                SheetButton(L10n.t("全部接受 (${incomingRequests.size})", "Accept All (${incomingRequests.size})"),
                    Modifier.weight(1f), enabled = valid) {
                    onAction(Act.AcceptBatch(trimmed))
                    subfolder = ""
                }
            }
        }
    }
    state.tasks.forEach { task ->
        key(task.id) { TaskCard(task, onAction) }
    }
    HorizontalDivider(color = colors.outlineVariant)
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(5.dp)) {
            Text(L10n.t("后台接收", "Background Receive"), fontSize = 16.sp, fontWeight = FontWeight.SemiBold, color = colors.onSurface)
            SheetNote(when {
                state.background -> L10n.t("已开启", "Enabled")
                state.devices.isEmpty() -> L10n.t("配对后可用", "Pair a computer first")
                !state.notifications -> L10n.t("需允许通知权限", "Notifications required")
                else -> L10n.t("离开应用也能接收文件", "Receive while in background")
            })
        }
        Switch(checked = state.background, onCheckedChange = { onAction(Act.ToggleBackground) },
            enabled = state.background || state.devices.isNotEmpty(),
            colors = SwitchDefaults.colors(checkedTrackColor = colors.primary),
            modifier = Modifier.sheetTag("background_receive").semantics { contentDescription = "后台接收" })
    }
    if (!state.notifications) {
        SheetButton("开启系统通知", Modifier.fillMaxWidth().sheetTag("enable_notifications"), false) {
            onAction(Act.EnableNotifications)
        }
    }
}

@Composable
private fun TaskCard(task: TaskUi, onAction: (Act) -> Unit) {
    val colors = MaterialTheme.colorScheme
    Column(Modifier.fillMaxWidth().background(colors.surfaceVariant, RoundedCornerShape(14.dp)).padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            FileArt(task.name, Modifier.size(36.dp))
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(task.name, fontWeight = FontWeight.SemiBold, maxLines = 2,
                    fontSize = 14.sp, overflow = TextOverflow.Ellipsis, color = colors.onSurface)
                Text(task.title, fontSize = 12.sp, color = colors.primary)
            }
            if (task.cancellable && !task.request) {
                TextButton(onClick = { onAction(Act.Task(task.id, "cancel")) }) {
                    Text("取消", color = colors.onSurfaceVariant)
                }
            }
        }
        if (task.progress != null) {
            LinearProgressIndicator(progress = { task.progress.coerceIn(0f, 1f) },
                modifier = Modifier.fillMaxWidth().height(5.dp).clip(RoundedCornerShape(99.dp)),
                color = colors.primary, trackColor = colors.outlineVariant)
        } else if (task.phase == "SAVING") {
            LinearProgressIndicator(Modifier.fillMaxWidth().height(5.dp).clip(RoundedCornerShape(99.dp)),
                color = colors.primary, trackColor = colors.primaryContainer)
        }
        SheetNote(task.detail)
        if (task.request) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                SheetButton("拒绝", Modifier.weight(1f), false) {
                    onAction(Act.Task(task.id, "decline"))
                }
                SheetButton("接受", Modifier.weight(1f)) {
                    onAction(Act.Task(task.id, "accept"))
                }
            }
        }
    }
}

@Composable
internal fun HistoryList(history: List<HistoryUi>, onAction: (Act) -> Unit) {
    val colors = MaterialTheme.colorScheme
    if (history.isEmpty()) {
        Text("暂无传输记录", Modifier.fillMaxWidth().padding(vertical = 30.dp),
            textAlign = TextAlign.Center, color = colors.onSurfaceVariant, fontSize = 14.sp)
        return
    }
    Column {
        history.forEachIndexed { index, entry ->
            val uri = entry.uri
            val open = if (uri == null) Modifier else Modifier.clickable {
                onAction(Act.Open(uri, entry.name))
            }
            Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).then(open)
                .padding(vertical = 12.dp, horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                FileArt(entry.name, Modifier.size(38.dp))
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text(entry.name, fontWeight = FontWeight.Medium, maxLines = 1,
                        overflow = TextOverflow.Ellipsis, fontSize = 14.sp, color = colors.onSurface)
                    Text(entry.note, color = colors.onSurfaceVariant, fontSize = 12.sp, maxLines = 2,
                        overflow = TextOverflow.Ellipsis)
                }
                Text(if (uri != null) "打开" else "已送达",
                    color = if (uri != null) colors.primary else colors.onSurfaceVariant, fontSize = 12.5.sp)
            }
            if (index < history.lastIndex) HorizontalDivider(color = colors.outlineVariant)
        }
    }
}
