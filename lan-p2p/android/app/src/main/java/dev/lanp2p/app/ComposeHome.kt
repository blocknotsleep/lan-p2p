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
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.systemBars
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

internal val OnlineGreen = Color(0xFF34C759)
internal val Amber = Color(0xFFFF9500)
internal val CardCorner = RoundedCornerShape(16.dp)

internal fun Modifier.homeId(name: String) = testTag("dev.lanp2p.app:id/$name")

@Composable
internal fun ComposeHome(state: UiState, onAction: (Act) -> Unit) {
    val colors = MaterialTheme.colorScheme
    val sharing = state.shared != null
    val online = state.devices.filter { it.online }
    val offline = state.devices.filter { !it.online }
    val showNotice = state.notice.isNotBlank()
    var showOffline by remember { mutableStateOf(false) }
    var vaultSort by remember { mutableStateOf(VaultSort.NEWEST) }
    var vaultGrid by remember { mutableStateOf(false) }
    var vaultQuery by remember { mutableStateOf("") }
    var vaultSearching by remember { mutableStateOf(false) }
    val isVaultTab = !sharing && state.tab == AppTab.VAULT

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(if (isVaultTab) colors.surface else colors.background)
            .windowInsetsPadding(WindowInsets.systemBars),
        contentAlignment = Alignment.TopCenter
    ) {
        Column(modifier = Modifier.widthIn(max = 640.dp).fillMaxSize()) {
            if (isVaultTab) {
                VaultTopBar(
                    searching = vaultSearching,
                    query = vaultQuery,
                    onQueryChange = { vaultQuery = it },
                    onOpenSearch = { vaultSearching = true },
                    onCloseSearch = { vaultQuery = ""; vaultSearching = false },
                    sort = vaultSort,
                    onSort = { vaultSort = it },
                    isGrid = vaultGrid,
                    onGrid = { vaultGrid = it }
                )
            } else {
                AppBar(
                    state = state,
                    vaultSort = vaultSort,
                    vaultGrid = vaultGrid,
                    onVaultSort = { vaultSort = it },
                    onToggleVaultGrid = { vaultGrid = !vaultGrid },
                    onAction = onAction
                )
            }
            Column(
                modifier = Modifier.weight(1f).fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .imePadding()
                    .homeId("target_list")
                    .padding(horizontal = if (isVaultTab) 0.dp else 16.dp, vertical = 4.dp),
                verticalArrangement = Arrangement.spacedBy(if (isVaultTab) 0.dp else 14.dp)
            ) {
                // Inline active task card (zero modal)
                if (state.tasks.isNotEmpty() && !isVaultTab) {
                    InlineTaskCard(state.tasks, onAction)
                }

                // Shared file banner when opened via system share into MainActivity
                state.shared?.let { file ->
                    FileSummary(file.name, file.size, shared = true)
                }

                when {
                    isVaultTab ->
                        VaultScreen(state, sort = vaultSort, isGrid = vaultGrid, query = vaultQuery, onQueryChange = { vaultQuery = it }, onAction = onAction)

                    !sharing && state.tab == AppTab.TRANSFERS ->
                        TransferList(state, onAction)

                    state.loading && state.devices.isEmpty() ->
                        EmptyMessage("正在读取设备…", true)

                    state.devices.isEmpty() ->
                        Welcome(state.busy, onAction)

                    else -> {
                        // v4 signature 3-pill Quick Action Strip
                        if (!sharing) {
                            QuickStrip(
                                firstOnlineId = online.firstOrNull()?.id,
                                enabled = !state.busy,
                                onAction = onAction
                            )
                        }

                        // Grouped online computers + collapsible offline disclosure
                        Column(verticalArrangement = Arrangement.spacedBy(7.dp)) {
                            DevicesHeader(state, online.size, onAction)
                            Surface(
                                modifier = Modifier.fillMaxWidth(),
                                color = colors.surface,
                                shape = CardCorner,
                                border = BorderStroke(0.5.dp, colors.outlineVariant)
                            ) {
                                Column {
                                    if (online.isEmpty()) {
                                        val searching = state.devices.any { it.status == "连接中" }
                                        Row(
                                            Modifier.fillMaxWidth().homeId("target_empty").padding(14.dp),
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(10.dp)
                                        ) {
                                            if (searching) {
                                                CircularProgressIndicator(Modifier.size(18.dp), color = colors.primary, strokeWidth = 2.dp)
                                            }
                                            Text(
                                                if (searching) L10n.t("查找设备中…", "Searching…")
                                                else L10n.t("暂无在线电脑", "No online computers"),
                                                color = colors.onSurfaceVariant,
                                                fontSize = 13.sp
                                            )
                                        }
                                    } else {
                                        online.forEachIndexed { idx, peer ->
                                            if (idx > 0) {
                                                HorizontalDivider(
                                                    modifier = Modifier.padding(start = 60.dp),
                                                    thickness = 0.5.dp,
                                                    color = colors.outlineVariant
                                                )
                                            }
                                            DeviceRow(peer, !state.busy, sharing, onAction)
                                        }
                                    }

                                    if (!sharing && offline.isNotEmpty()) {
                                        HorizontalDivider(thickness = 0.5.dp, color = colors.outlineVariant)
                                        Row(
                                            modifier = Modifier.fillMaxWidth().heightIn(min = 38.dp)
                                                .clickable { showOffline = !showOffline }
                                                .homeId("all")
                                                .padding(horizontal = 14.dp),
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.SpaceBetween
                                        ) {
                                            Text(
                                                L10n.t("${offline.size} 台离线设备", "${offline.size} offline"),
                                                fontSize = 12.sp,
                                                color = colors.onSurfaceVariant
                                            )
                                            ChevronDownIcon(
                                                tint = colors.onSurfaceVariant,
                                                rotatedUp = showOffline,
                                                modifier = Modifier.size(14.dp)
                                            )
                                        }
                                        if (showOffline) {
                                            offline.forEach { peer ->
                                                HorizontalDivider(
                                                    modifier = Modifier.padding(start = 60.dp),
                                                    thickness = 0.5.dp,
                                                    color = colors.outlineVariant
                                                )
                                                DeviceRow(peer, !state.busy, sharing, onAction)
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // Unified recent feed (up to 3 items in one grouped card)
                        if (!sharing && state.history.isNotEmpty()) {
                            RecentSection(state.history.take(3), onAction)
                        }
                    }
                }
                Spacer(Modifier.height(6.dp))
            }

            if (showNotice) Feedback(state, onAction)
            if (!sharing && !showNotice && state.tab == AppTab.DEVICES) {
                TextButton(
                    onClick = { onAction(Act.Show(Sheet.SELF)) },
                    modifier = Modifier.align(Alignment.CenterHorizontally).padding(bottom = 0.dp).homeId("device_id")
                ) {
                    Text(
                        L10n.t("本机 · ${state.localName}", "This Device · ${state.localName}"),
                        fontSize = 12.sp,
                        color = colors.onSurfaceVariant,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                    Spacer(Modifier.width(3.dp))
                    ChevronRightIcon(colors.onSurfaceVariant.copy(alpha = 0.6f), Modifier.size(12.dp))
                }
            }
            if (!sharing) {
                BottomTabBar(state, onAction)
            }
        }
    }
}

@Composable
private fun BottomTabBar(state: UiState, onAction: (Act) -> Unit) {
    val colors = MaterialTheme.colorScheme
    Column(modifier = Modifier.fillMaxWidth().background(colors.surface)) {
        HorizontalDivider(thickness = 0.5.dp, color = colors.outlineVariant)
        Row(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 6.dp),
            horizontalArrangement = Arrangement.SpaceEvenly,
            verticalAlignment = Alignment.CenterVertically
        ) {
            listOf(
                Triple(AppTab.DEVICES, L10n.t("设备", "Devices"), 0),
                Triple(AppTab.TRANSFERS, L10n.t("传输", "Transfers"), state.tasks.size),
                Triple(AppTab.VAULT, L10n.t("文件库", "Vault"), 0)
            ).forEach { (tab, label, badge) ->
                val active = state.tab == tab
                val tint = if (active) colors.primary else colors.onSurfaceVariant
                Column(
                    modifier = Modifier
                        .weight(1f)
                        .clip(RoundedCornerShape(12.dp))
                        .clickable(role = Role.Tab) { onAction(Act.SwitchTab(tab)) }
                        .padding(vertical = 4.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(3.dp)
                ) {
                    Box(contentAlignment = Alignment.Center) {
                        Box(
                            modifier = Modifier
                                .width(52.dp)
                                .height(28.dp)
                                .clip(RoundedCornerShape(14.dp))
                                .background(if (active) colors.primaryContainer else Color.Transparent),
                            contentAlignment = Alignment.Center
                        ) {
                            Canvas(Modifier.size(18.dp)) {
                                val s = size.width / 24f
                                val st = Stroke(
                                    width = (if (active) 2.1f else 1.75f) * s,
                                    cap = StrokeCap.Round,
                                    join = StrokeJoin.Round
                                )
                                when (tab) {
                                    AppTab.DEVICES -> {
                                        drawRoundRect(tint, Offset(3 * s, 3 * s), Size(7.5f * s, 7.5f * s), CornerRadius(1.8f * s), style = st)
                                        drawRoundRect(tint, Offset(13.5f * s, 3 * s), Size(7.5f * s, 7.5f * s), CornerRadius(1.8f * s), style = st)
                                        drawRoundRect(tint, Offset(3 * s, 13.5f * s), Size(7.5f * s, 7.5f * s), CornerRadius(1.8f * s), style = st)
                                        drawRoundRect(tint, Offset(13.5f * s, 13.5f * s), Size(7.5f * s, 7.5f * s), CornerRadius(1.8f * s), style = st)
                                    }
                                    AppTab.TRANSFERS -> {
                                        drawPath(Path().apply {
                                            moveTo(7 * s, 9 * s); lineTo(3 * s, 13 * s); lineTo(7 * s, 17 * s)
                                            moveTo(3 * s, 13 * s); lineTo(16 * s, 13 * s)
                                            moveTo(17 * s, 5 * s); lineTo(21 * s, 9 * s); lineTo(17 * s, 13 * s)
                                            moveTo(21 * s, 9 * s); lineTo(8 * s, 9 * s)
                                        }, tint, style = st)
                                    }
                                    AppTab.VAULT -> {
                                        drawPath(Path().apply {
                                            moveTo(3 * s, 7 * s); lineTo(3 * s, 18 * s)
                                            lineTo(21 * s, 18 * s); lineTo(21 * s, 8 * s)
                                            lineTo(12 * s, 8 * s); lineTo(10 * s, 5.5f * s)
                                            lineTo(4.5f * s, 5.5f * s); close()
                                        }, tint, style = st)
                                    }
                                }
                            }
                        }
                        if (badge > 0) {
                            Box(
                                modifier = Modifier
                                    .align(Alignment.TopEnd)
                                    .padding(end = 6.dp)
                                    .background(if (state.tasks.any { it.request }) Amber else colors.primary, CircleShape)
                                    .padding(horizontal = 4.5.dp, vertical = 0.5.dp),
                                contentAlignment = Alignment.Center
                            ) {
                                Text(
                                    "$badge",
                                    fontSize = 9.5.sp,
                                    lineHeight = 11.sp,
                                    fontWeight = FontWeight.Bold,
                                    color = Color.White
                                )
                            }
                        }
                    }
                    Text(
                        label,
                        fontSize = 11.sp,
                        lineHeight = 13.sp,
                        fontWeight = if (active) FontWeight.SemiBold else FontWeight.Medium,
                        color = tint,
                        maxLines = 1
                    )
                }
            }
        }
    }
}

@Composable
private fun AppBar(
    state: UiState,
    vaultSort: VaultSort,
    vaultGrid: Boolean,
    onVaultSort: (VaultSort) -> Unit,
    onToggleVaultGrid: () -> Unit,
    onAction: (Act) -> Unit
) {
    val colors = MaterialTheme.colorScheme
    val title = when (state.tab) {
        AppTab.DEVICES -> L10n.t("局域互传", "LAN P2P")
        AppTab.TRANSFERS -> L10n.t("传输", "Transfers")
        AppTab.VAULT -> L10n.t("文件库", "Vault")
    }
    Row(
        Modifier.fillMaxWidth().padding(start = 18.dp, end = 12.dp, top = 8.dp, bottom = 6.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Text(
            title,
            modifier = Modifier.weight(1f),
            fontSize = 22.sp,
            lineHeight = 28.sp,
            fontWeight = FontWeight.Bold,
            color = colors.onBackground,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis
        )
        if (state.tab == AppTab.VAULT && state.shared == null) {
            SortPillMenu(sort = vaultSort, onSelect = onVaultSort)
            Spacer(Modifier.width(2.dp))
            Box(
                modifier = Modifier
                    .size(34.dp)
                    .clip(CircleShape)
                    .clickable(onClick = onToggleVaultGrid),
                contentAlignment = Alignment.Center
            ) {
                ViewToggleIcon(isGrid = vaultGrid, tint = colors.onSurfaceVariant)
            }
        } else if (state.tab == AppTab.DEVICES && state.devices.isNotEmpty()) {
            Surface(
                onClick = { onAction(Act.Show(Sheet.ADD)) },
                enabled = !state.busy,
                shape = CircleShape,
                color = colors.primaryContainer,
                modifier = Modifier.homeId("target_pair")
            ) {
                Text(
                    L10n.t("+ 添加", "+ Add"),
                    modifier = Modifier.padding(horizontal = 12.dp, vertical = 6.dp),
                    fontSize = 12.5.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = colors.onPrimaryContainer
                )
            }
        }
    }
}

@Composable
private fun DevicesHeader(state: UiState, online: Int, onAction: (Act) -> Unit) {
    val colors = MaterialTheme.colorScheme
    Row(
        modifier = Modifier.fillMaxWidth().padding(horizontal = 4.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Text(
            if (state.shared == null) L10n.t("在线电脑 ($online)", "Online Computers ($online)") else L10n.t("发送到", "Send to"),
            modifier = Modifier.homeId("target_heading"),
            color = colors.onSurfaceVariant,
            fontSize = 12.sp,
            fontWeight = FontWeight.SemiBold
        )
        Spacer(Modifier.weight(1f))
        if (state.shared != null) {
            TextButton(
                onClick = { onAction(Act.CloseShare) },
                enabled = !state.busy,
                modifier = Modifier.homeId("target_close"),
                contentPadding = PaddingValues(horizontal = 6.dp)
            ) {
                Text("取消", color = colors.primary, fontSize = 12.sp)
            }
        }
    }
}

@Composable
private fun RecentSection(entries: List<HistoryUi>, onAction: (Act) -> Unit) {
    val colors = MaterialTheme.colorScheme
    Column(modifier = Modifier.homeId("recent"), verticalArrangement = Arrangement.spacedBy(7.dp)) {
        Row(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 4.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Text(
                L10n.t("最近动态", "Recent"),
                color = colors.onSurfaceVariant,
                fontSize = 12.sp,
                fontWeight = FontWeight.SemiBold,
                modifier = Modifier.weight(1f)
            )
            TextButton(
                modifier = Modifier.homeId("all_history"),
                contentPadding = PaddingValues(horizontal = 4.dp),
                onClick = { onAction(Act.Show(Sheet.HISTORY)) }
            ) {
                Text(L10n.t("全部记录", "History"), color = colors.primary, fontSize = 12.sp)
                ChevronRightIcon(colors.primary, Modifier.size(12.dp))
            }
        }
        Surface(
            modifier = Modifier.fillMaxWidth(),
            color = colors.surface,
            shape = CardCorner,
            border = BorderStroke(0.5.dp, colors.outlineVariant)
        ) {
            Column {
                entries.forEachIndexed { idx, entry ->
                    if (idx > 0) {
                        HorizontalDivider(
                            modifier = Modifier.padding(start = 52.dp),
                            thickness = 0.5.dp,
                            color = colors.outlineVariant
                        )
                    }
                    Row(
                        modifier = Modifier.fillMaxWidth()
                            .clickable(role = Role.Button) {
                                if (entry.uri != null) onAction(Act.Open(entry.uri, entry.name))
                                else onAction(Act.Show(Sheet.HISTORY))
                            }
                            .padding(horizontal = 12.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp)
                    ) {
                        FileArt(entry.name, Modifier.size(30.dp))
                        Column(Modifier.weight(1f)) {
                            Text(
                                entry.name,
                                maxLines = 1,
                                overflow = TextOverflow.MiddleEllipsis,
                                color = colors.onSurface,
                                fontWeight = FontWeight.Medium,
                                fontSize = 12.5.sp
                            )
                            Text(
                                entry.note,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                color = colors.onSurfaceVariant,
                                fontSize = 11.sp
                            )
                        }
                        if (entry.uri != null) {
                            Text("打开", color = colors.primary, fontSize = 11.5.sp, fontWeight = FontWeight.Medium)
                        }
                    }
                }
            }
        }
    }
}

