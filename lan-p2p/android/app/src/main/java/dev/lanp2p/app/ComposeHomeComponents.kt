package dev.lanp2p.app

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

@Composable
internal fun QuickStrip(firstOnlineId: String?, enabled: Boolean, onAction: (Act) -> Unit) {
    val colors = MaterialTheme.colorScheme
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        QuickPill(
            label = L10n.t("发照片/录屏", "Media"),
            tint = colors.primary,
            bg = colors.primaryContainer,
            kind = "photo",
            modifier = Modifier.weight(1f),
            enabled = enabled
        ) {
            if (firstOnlineId != null) onAction(Act.Tap(firstOnlineId))
            else onAction(Act.Show(Sheet.ADD))
        }
        QuickPill(
            label = L10n.t("发文件", "File"),
            tint = OnlineGreen,
            bg = OnlineGreen.copy(alpha = 0.14f),
            kind = "file",
            modifier = Modifier.weight(1f),
            enabled = enabled
        ) {
            if (firstOnlineId != null) onAction(Act.Tap(firstOnlineId))
            else onAction(Act.Show(Sheet.ADD))
        }
        QuickPill(
            label = L10n.t("扫码配对", "Scan QR"),
            tint = colors.onSurfaceVariant,
            bg = colors.surfaceVariant,
            kind = "qr",
            modifier = Modifier.weight(1f),
            enabled = enabled
        ) {
            onAction(Act.Scan)
        }
    }
}

@Composable
private fun QuickPill(
    label: String,
    tint: Color,
    bg: Color,
    kind: String,
    modifier: Modifier = Modifier,
    enabled: Boolean,
    onClick: () -> Unit
) {
    val colors = MaterialTheme.colorScheme
    Surface(
        onClick = onClick,
        enabled = enabled,
        modifier = modifier,
        shape = RoundedCornerShape(16.dp),
        color = colors.surface,
        border = BorderStroke(0.5.dp, colors.outlineVariant)
    ) {
        Column(
            modifier = Modifier.padding(vertical = 11.dp, horizontal = 6.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(6.dp)
        ) {
            Box(
                modifier = Modifier.size(32.dp).background(bg, RoundedCornerShape(9.dp)),
                contentAlignment = Alignment.Center
            ) {
                Canvas(Modifier.size(16.dp)) {
                    val s = size.width / 24f
                    val st = Stroke(width = 1.9f * s, cap = StrokeCap.Round, join = StrokeJoin.Round)
                    when (kind) {
                        "photo" -> {
                            drawRoundRect(tint, Offset(3 * s, 5 * s), Size(18 * s, 14 * s), CornerRadius(2 * s), style = st)
                            drawCircle(tint, 1.5f * s, Offset(8.5f * s, 10 * s))
                            drawPath(Path().apply {
                                moveTo(21 * s, 15 * s); lineTo(16 * s, 10 * s); lineTo(6 * s, 19 * s)
                            }, tint, style = st)
                        }
                        "file" -> {
                            drawPath(Path().apply {
                                moveTo(6 * s, 3 * s); lineTo(14 * s, 3 * s); lineTo(19 * s, 8 * s)
                                lineTo(19 * s, 21 * s); lineTo(6 * s, 21 * s); close()
                                moveTo(14 * s, 3 * s); lineTo(14 * s, 8 * s); lineTo(19 * s, 8 * s)
                            }, tint, style = st)
                        }
                        else -> {
                            drawRoundRect(tint, Offset(3 * s, 3 * s), Size(7 * s, 7 * s), CornerRadius(1.2f * s), style = st)
                            drawRoundRect(tint, Offset(14 * s, 3 * s), Size(7 * s, 7 * s), CornerRadius(1.2f * s), style = st)
                            drawRoundRect(tint, Offset(3 * s, 14 * s), Size(7 * s, 7 * s), CornerRadius(1.2f * s), style = st)
                            drawRect(tint, Offset(14 * s, 14 * s), Size(3.2f * s, 3.2f * s))
                            drawRect(tint, Offset(18 * s, 18 * s), Size(3 * s, 3 * s))
                        }
                    }
                }
            }
            Text(
                label,
                fontSize = 11.5.sp,
                fontWeight = FontWeight.Medium,
                color = colors.onSurface,
                maxLines = 1
            )
        }
    }
}

@Composable
internal fun DeviceRow(peer: DeviceUi, enabled: Boolean, sharing: Boolean, onAction: (Act) -> Unit) {
    val colors = MaterialTheme.colorScheme
    val statusColor = when {
        !peer.online -> colors.onSurfaceVariant
        peer.status == "有文件待收" -> Amber
        else -> colors.onSurfaceVariant
    }
    Row(
        modifier = Modifier.fillMaxWidth().heightIn(min = 58.dp)
            .alpha(if (peer.online) 1f else 0.62f)
            .clickable(
                enabled = enabled,
                onClickLabel = if (sharing) "发送给${peer.title}" else "传输文件",
                role = Role.Button,
                onClick = { onAction(Act.Tap(peer.id)) }
            ).homeId("device_card")
            .padding(start = 12.dp, end = 4.dp, top = 9.dp, bottom = 9.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Box(modifier = Modifier.size(36.dp)) {
            Box(
                modifier = Modifier.fillMaxSize()
                    .background(if (peer.online) colors.primaryContainer else colors.surfaceVariant, RoundedCornerShape(10.dp)),
                contentAlignment = Alignment.Center
            ) {
                LaptopArt(peer.id, peer.online, Modifier.size(20.dp))
            }
            if (peer.online) {
                Box(
                    Modifier.align(Alignment.BottomEnd)
                        .size(10.dp)
                        .background(colors.surface, CircleShape)
                        .padding(1.5.dp)
                        .background(if (peer.status == "有文件待收") Amber else OnlineGreen, CircleShape)
                )
            }
        }
        Column(modifier = Modifier.weight(1f).padding(horizontal = 12.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(
                    peer.title,
                    modifier = Modifier.homeId("target_name"),
                    maxLines = 1,
                    overflow = TextOverflow.MiddleEllipsis,
                    fontSize = 14.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = colors.onSurface
                )
                if (peer.autoAccept && peer.online) {
                    Text(
                        L10n.t("自动", "Auto"),
                        fontSize = 10.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = OnlineGreen,
                        modifier = Modifier.background(OnlineGreen.copy(alpha = 0.14f), RoundedCornerShape(4.dp))
                            .padding(horizontal = 5.dp, vertical = 1.dp)
                    )
                }
            }
            val hasAlias = peer.nickname.isNotBlank() && peer.nickname != peer.name
            val hasPending = peer.status == "有文件待收"
            val subText: String? = when {
                hasAlias && peer.online && !hasPending -> L10n.t("原名：${peer.name}", "Orig: ${peer.name}")
                hasAlias -> "${peer.status} · ${peer.name}"
                !peer.online || hasPending -> peer.status
                else -> null
            }
            if (subText != null) {
                Text(
                    subText,
                    modifier = Modifier.padding(top = 1.dp).homeId("target_state"),
                    fontSize = 11.5.sp,
                    color = statusColor,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }
        }
        IconButton(
            onClick = { onAction(Act.Show(Sheet.DETAILS, peer.id)) },
            enabled = enabled,
            modifier = Modifier.homeId("target_more")
        ) {
            ChevronRightIcon(colors.onSurfaceVariant.copy(alpha = 0.6f), Modifier.size(15.dp))
        }
    }
}

@Composable
internal fun EmptyMessage(title: String, checking: Boolean) {
    val colors = MaterialTheme.colorScheme
    Column(
        Modifier.fillMaxWidth().homeId("target_empty").padding(top = 48.dp, bottom = 12.dp),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        if (checking) {
            CircularProgressIndicator(Modifier.size(24.dp), color = colors.primary, strokeWidth = 2.dp)
        }
        Text(
            title,
            modifier = Modifier.padding(top = 14.dp),
            textAlign = TextAlign.Center,
            color = colors.onSurfaceVariant,
            fontSize = 13.5.sp,
            lineHeight = 20.sp
        )
    }
}

@Composable
internal fun Welcome(busy: Boolean, onAction: (Act) -> Unit) {
    val colors = MaterialTheme.colorScheme
    Column(
        modifier = Modifier.fillMaxWidth().homeId("pair_panel").padding(top = 56.dp),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        Box(
            modifier = Modifier.size(64.dp).background(colors.primaryContainer, RoundedCornerShape(18.dp)),
            contentAlignment = Alignment.Center
        ) {
            Image(painterResource(R.drawable.mark), null, Modifier.size(36.dp))
        }
        Text(
            L10n.t("连接你的第一台电脑", "Pair your first computer"),
            color = colors.onBackground,
            fontSize = 20.sp,
            fontWeight = FontWeight.Bold,
            modifier = Modifier.padding(top = 18.dp),
            textAlign = TextAlign.Center
        )
        Text(
            L10n.t("打开 Mac 端扫码即可配对", "Open Mac app and scan to pair"),
            color = colors.onSurfaceVariant,
            fontSize = 13.sp,
            textAlign = TextAlign.Center,
            modifier = Modifier.padding(top = 8.dp, bottom = 24.dp)
        )
        val button = Modifier.widthIn(max = 310.dp).fillMaxWidth().heightIn(min = 46.dp)
        Button(
            onClick = { onAction(Act.Scan) },
            enabled = !busy,
            modifier = button.homeId("scan"),
            colors = ButtonDefaults.buttonColors(containerColor = colors.primary, contentColor = Color.White),
            shape = RoundedCornerShape(12.dp)
        ) { Text(L10n.t("扫码配对", "Scan QR Code"), fontWeight = FontWeight.SemiBold, fontSize = 14.5.sp) }
        Spacer(Modifier.height(10.dp))
        OutlinedButton(
            onClick = { onAction(Act.Show(Sheet.CODE)) },
            enabled = !busy,
            modifier = button.homeId("code"),
            colors = ButtonDefaults.outlinedButtonColors(contentColor = colors.onSurface, containerColor = colors.surface),
            shape = RoundedCornerShape(12.dp),
            border = BorderStroke(0.5.dp, colors.outlineVariant)
        ) { Text("输入 8 位配对码或粘贴邀请", fontWeight = FontWeight.Medium, fontSize = 13.5.sp) }
        TextButton(
            onClick = { onAction(Act.Show(Sheet.PASTE)) },
            enabled = !busy,
            modifier = Modifier.padding(top = 2.dp).homeId("paste")
        ) { Text("粘贴完整邀请", color = colors.onSurfaceVariant, fontSize = 12.5.sp) }
    }
}

@Composable
internal fun FileSummary(
    name: String, note: String, shared: Boolean, received: Boolean = false, action: (() -> Unit)? = null
) {
    val colors = MaterialTheme.colorScheme
    Surface(
        modifier = Modifier.fillMaxWidth(),
        color = colors.surface,
        shape = CardCorner,
        border = BorderStroke(0.5.dp, colors.outlineVariant)
    ) {
        Row(
            modifier = Modifier.then(
                if (action != null) Modifier.clickable(role = Role.Button, onClick = action) else Modifier
            ).padding(12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(11.dp)
        ) {
            FileArt(name, Modifier.size(36.dp))
            Column(Modifier.weight(1f)) {
                Text(
                    name,
                    maxLines = 1,
                    overflow = TextOverflow.MiddleEllipsis,
                    color = colors.onSurface,
                    fontWeight = FontWeight.SemiBold,
                    fontSize = 13.5.sp,
                    modifier = if (shared) Modifier.homeId("target_file_name") else Modifier
                )
                Text(
                    note,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    color = colors.onSurfaceVariant,
                    fontSize = 11.5.sp,
                    modifier = Modifier.padding(top = 2.dp).then(
                        if (shared) Modifier.homeId("target_file_size") else Modifier
                    )
                )
            }
            if (!shared) {
                Text(if (received) "打开" else "已送达", color = colors.primary, fontSize = 12.sp)
            }
        }
    }
}

@Composable
internal fun InlineTaskCard(tasks: List<TaskUi>, onAction: (Act) -> Unit) {
    val colors = MaterialTheme.colorScheme
    val current = tasks.firstOrNull { it.request } ?: tasks.first()
    Surface(
        onClick = { onAction(Act.Show(Sheet.TASKS)) },
        modifier = Modifier.fillMaxWidth().homeId("activity_summary"),
        shape = CardCorner,
        color = colors.surface,
        border = BorderStroke(if (current.request) 1.dp else 0.5.dp, if (current.request) colors.primary.copy(alpha = 0.4f) else colors.outlineVariant)
    ) {
        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                FileArt(current.name, Modifier.size(34.dp))
                Column(Modifier.weight(1f)) {
                    Text(
                        current.name,
                        color = colors.onSurface,
                        fontSize = 13.sp,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1,
                        overflow = TextOverflow.MiddleEllipsis
                    )
                    Text(
                        if (tasks.size > 1) "${current.title} · 共 ${tasks.size} 项任务" else current.detail,
                        fontSize = 11.5.sp,
                        color = if (current.request) Amber else colors.onSurfaceVariant,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
                if (!current.request && current.cancellable) {
                    TextButton(
                        onClick = { onAction(Act.Task(current.id, "cancel")) },
                        modifier = Modifier.homeId("feedback_action")
                    ) { Text("取消", color = colors.onSurfaceVariant, fontSize = 12.sp) }
                }
            }
            current.progress?.let { fraction ->
                LinearProgressIndicator(
                    progress = { fraction.coerceIn(0f, 1f) },
                    modifier = Modifier.fillMaxWidth().height(4.dp).clip(CircleShape).homeId("target_progress"),
                    color = colors.primary,
                    trackColor = colors.surfaceVariant
                )
            }
            if (current.request) {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedButton(
                        onClick = { onAction(Act.Task(current.id, "decline")) },
                        modifier = Modifier.weight(1f).height(34.dp),
                        shape = RoundedCornerShape(9.dp),
                        border = BorderStroke(0.5.dp, colors.outlineVariant),
                        contentPadding = PaddingValues(0.dp)
                    ) { Text(L10n.t("拒绝", "Decline"), fontSize = 12.5.sp, color = colors.onSurface) }
                    Button(
                        onClick = { onAction(Act.Task(current.id, "accept")) },
                        modifier = Modifier.weight(1f).height(34.dp),
                        shape = RoundedCornerShape(9.dp),
                        colors = ButtonDefaults.buttonColors(containerColor = colors.primary, contentColor = Color.White),
                        contentPadding = PaddingValues(0.dp)
                    ) { Text(L10n.t("接受并保存", "Accept & Save"), fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold) }
                }
            }
        }
    }
}

@Composable
internal fun Feedback(state: UiState, onAction: (Act) -> Unit) {
    val colors = MaterialTheme.colorScheme
    Surface(
        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp)
            .homeId("feedback").semantics { liveRegion = LiveRegionMode.Polite },
        color = colors.onSurface,
        shape = RoundedCornerShape(99.dp)
    ) {
        Row(
            modifier = Modifier.padding(start = 16.dp, top = 4.dp, bottom = 4.dp, end = 6.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Column(Modifier.weight(1f).padding(vertical = 6.dp)) {
                Text(
                    state.notice,
                    color = colors.surface,
                    fontSize = 13.sp,
                    fontWeight = FontWeight.Medium,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.homeId("target_status")
                )
                if (state.noticeDetail.isNotEmpty()) {
                    Text(
                        state.noticeDetail,
                        color = colors.surface.copy(alpha = 0.72f),
                        fontSize = 11.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.homeId("target_details")
                    )
                }
            }
            if (state.noticeAction.isNotEmpty()) {
                TextButton(
                    onClick = { onAction(Act.NoticeClick) },
                    modifier = Modifier.homeId("feedback_action")
                ) { Text(state.noticeAction, color = colors.primary, fontWeight = FontWeight.SemiBold, fontSize = 12.5.sp) }
            }
            if (!state.busy) {
                IconButton(
                    onClick = { onAction(Act.NoticeClose) },
                    modifier = Modifier.homeId("feedback_close")
                ) {
                    Icon(
                        painterResource(R.drawable.target_close_icon),
                        "关闭",
                        Modifier.size(16.dp),
                        tint = colors.surface.copy(alpha = 0.7f)
                    )
                }
            }
        }
    }
}
