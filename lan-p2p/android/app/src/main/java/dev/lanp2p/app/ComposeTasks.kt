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
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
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
    if (state.tasks.isEmpty()) {
        Text("暂无进行中的传输", Modifier.fillMaxWidth().padding(vertical = 30.dp),
            textAlign = TextAlign.Center, color = Muted, fontSize = 14.sp)
    }
    state.tasks.forEach { task ->
        key(task.id) { TaskCard(task, onAction) }
    }
    HorizontalDivider(color = Color(0xffe6efec))
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(5.dp)) {
            Text("后台接收", fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
            SheetNote(when {
                state.background -> "已开启。可在系统通知中停止。"
                state.devices.isEmpty() -> "先配对电脑，即可在后台接收文件。"
                !state.notifications -> "开启后允许通知，就能在后台收到文件请求。"
                else -> "离开应用后，仍能接收已配对设备发来的文件。"
            })
        }
        Switch(checked = state.background, onCheckedChange = { onAction(Act.ToggleBackground) },
            enabled = state.background || state.devices.isNotEmpty(),
            colors = SwitchDefaults.colors(checkedTrackColor = Brand),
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
    Column(Modifier.fillMaxWidth().background(CanvasBg, RoundedCornerShape(16.dp)).padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(11.dp)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            FileArt(task.name, Modifier.size(40.dp))
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(task.name, fontWeight = FontWeight.SemiBold, maxLines = 2,
                    fontSize = 15.sp, overflow = TextOverflow.Ellipsis)
                Text(task.title, fontSize = 13.sp, color = Brand)
            }
            if (task.cancellable && !task.request) {
                TextButton(onClick = { onAction(Act.Task(task.id, "cancel")) }) {
                    Text("取消", color = Brand)
                }
            }
        }
        if (task.progress != null) {
            LinearProgressIndicator(progress = { task.progress.coerceIn(0f, 1f) },
                modifier = Modifier.fillMaxWidth().height(6.dp), color = Brand, trackColor = Color(0xffdceae4))
        } else if (task.phase == "SAVING") {
            LinearProgressIndicator(Modifier.fillMaxWidth().height(6.dp), color = Brand, trackColor = Mist)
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
    if (history.isEmpty()) {
        Text("暂无传输记录", Modifier.fillMaxWidth().padding(vertical = 30.dp),
            textAlign = TextAlign.Center, color = Muted, fontSize = 14.sp)
        return
    }
    Column {
        history.forEachIndexed { index, entry ->
            val uri = entry.uri
            val open = if (uri == null) Modifier else Modifier.clickable {
                onAction(Act.Open(uri, entry.name))
            }
            Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).then(open)
                .padding(vertical = 13.dp, horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                FileArt(entry.name, Modifier.size(42.dp))
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(entry.name, fontWeight = FontWeight.Medium, maxLines = 1,
                        overflow = TextOverflow.Ellipsis, fontSize = 15.sp)
                    Text(entry.note, color = Muted, fontSize = 12.sp, maxLines = 2,
                        overflow = TextOverflow.Ellipsis)
                }
                Text(if (uri != null) "打开" else "已送达",
                    color = if (uri != null) Brand else Muted, fontSize = 13.sp)
            }
            if (index < history.lastIndex) HorizontalDivider(color = CanvasBg)
        }
    }
}
