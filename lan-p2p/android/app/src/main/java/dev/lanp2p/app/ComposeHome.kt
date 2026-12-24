package dev.lanp2p.app

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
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
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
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

private val CardOutline = BorderStroke(1.dp, Color(0xffdfe7e4))
private val SoftCorner = RoundedCornerShape(16.dp)
private val Amber = Color(0xff985c11)

private fun Modifier.homeId(name: String) = testTag("dev.lanp2p.app:id/$name")

@Composable
internal fun ComposeHome(state: UiState, onAction: (Act) -> Unit) {
    val sharing = state.shared != null
    val online = state.devices.count { it.online }
    val listed = if (sharing || state.onlineOnly) state.devices.filter { it.online } else state.devices
    val showNotice = state.notice.isNotBlank()
    val grid = rememberLazyGridState()
    LaunchedEffect(state.shared, state.onlineOnly) { grid.scrollToItem(0) }
    Box(
        modifier = Modifier.fillMaxSize().background(CanvasBg).windowInsetsPadding(WindowInsets.safeDrawing),
        contentAlignment = Alignment.TopCenter
    ) {
        Column(modifier = Modifier.widthIn(max = 850.dp).fillMaxSize()) {
            AppBar(state, onAction)
            if (state.tasks.isNotEmpty()) TaskSummary(state.tasks, onAction)
            BoxWithConstraints(modifier = Modifier.fillMaxWidth().weight(1f)) {
                val columns = when {
                    maxWidth >= 730.dp -> 4
                    maxWidth >= 540.dp -> 3
                    maxWidth >= 282.dp -> 2
                    else -> 1
                }
                LazyVerticalGrid(
                    columns = GridCells.Fixed(columns),
                    state = grid,
                    modifier = Modifier.fillMaxSize().homeId("target_list"),
                    contentPadding = PaddingValues(start = 16.dp, top = 6.dp, end = 16.dp, bottom = 10.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    if (sharing || state.devices.isNotEmpty()) {
                        item("heading", span = { GridItemSpan(maxLineSpan) }) {
                            DevicesHeader(state, online, onAction)
                        }
                    }
                    state.shared?.let { file ->
                        item("file", span = { GridItemSpan(maxLineSpan) }) {
                            FileSummary(file.name, file.size, shared = true)
                        }
                    }
                    when {
                        state.loading && state.devices.isEmpty() ->
                            item("loading", span = { GridItemSpan(maxLineSpan) }) {
                                EmptyMessage("正在读取设备…", true)
                            }
                        state.devices.isEmpty() ->
                            item("connect", span = { GridItemSpan(maxLineSpan) }) {
                                Welcome(state.busy, onAction)
                            }
                        listed.isEmpty() ->
                            item("offline", span = { GridItemSpan(maxLineSpan) }) {
                                val searching = state.devices.any { it.status == "连接中" }
                                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                                    EmptyMessage(
                                        if (searching) "正在查找已配对设备…"
                                        else "暂无在线设备\n请在电脑上打开局域互传，确认网络可互访。",
                                        searching
                                    )
                                    if (!sharing && !searching) {
                                        TextButton(onClick = { onAction(Act.Filter(false)) }) {
                                            Text("显示全部设备", color = Brand)
                                        }
                                    }
                                }
                            }
                        else -> items(listed, key = { it.id }) { peer ->
                            ComputerTile(peer, !state.busy, sharing, onAction)
                        }
                    }
                    if (!sharing && state.devices.isNotEmpty()) {
                        state.history.firstOrNull()?.let { entry ->
                            item("recent", span = { GridItemSpan(maxLineSpan) }) {
                                RecentSection(entry, onAction)
                            }
                        }
                    }
                }
            }
            if (showNotice) Feedback(state, onAction)
            if (!sharing && !showNotice) {
                TextButton(
                    onClick = { onAction(Act.Show(Sheet.SELF)) },
                    modifier = Modifier.align(Alignment.CenterHorizontally).homeId("device_id")
                ) {
                    Text(
                        "本机 · ${state.localName}  ›", fontSize = 13.sp,
                        color = Muted, maxLines = 1, overflow = TextOverflow.Ellipsis
                    )
                }
            }
        }
    }
}

@Composable
private fun AppBar(state: UiState, onAction: (Act) -> Unit) {
    Row(
        Modifier.fillMaxWidth().padding(start = 18.dp, end = 8.dp, top = 5.dp, bottom = 4.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Image(painterResource(R.drawable.mark), null, Modifier.size(29.dp))
        Text(
            "局域互传", modifier = Modifier.padding(start = 10.dp).weight(1f),
            fontSize = 18.sp, lineHeight = 24.sp, fontWeight = FontWeight.Bold,
            color = Ink, maxLines = 1, overflow = TextOverflow.Ellipsis
        )
        IconButton(
            onClick = { onAction(Act.Show(Sheet.TASKS)) },
            modifier = Modifier.homeId("transfer_tasks")
        ) {
            Box {
                Image(painterResource(R.drawable.tasks), "传输列表", Modifier.size(22.dp))
                if (state.tasks.isNotEmpty()) {
                    Box(
                        Modifier.align(Alignment.TopEnd).size(8.dp)
                            .background(if (state.tasks.any { it.request }) Amber else Brand, CircleShape)
                    )
                }
            }
        }
        IconButton(
            onClick = { onAction(Act.Show(Sheet.HISTORY)) },
            modifier = Modifier.homeId("history")
        ) {
            Image(painterResource(R.drawable.history), "传输记录", Modifier.size(21.dp))
        }
        if (state.devices.isNotEmpty()) {
            IconButton(
                onClick = { onAction(Act.Show(Sheet.ADD)) },
                modifier = Modifier.homeId("target_pair"), enabled = !state.busy
            ) {
                Image(painterResource(R.drawable.add), "添加设备", Modifier.size(33.dp))
            }
        }
    }
}

@Composable
private fun DevicesHeader(state: UiState, online: Int, onAction: (Act) -> Unit) {
    Row(
        modifier = Modifier.fillMaxWidth().heightIn(min = 46.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Text(
            if (state.shared == null) "我的设备" else "发送到",
            modifier = Modifier.homeId("target_heading"), color = Ink,
            fontSize = 21.sp, fontWeight = FontWeight.Bold
        )
        Text(
            "$online 台在线",
            modifier = Modifier.weight(1f).padding(horizontal = 9.dp).homeId("summary"),
            color = Muted, fontSize = 12.sp, lineHeight = 16.sp,
            maxLines = 2, overflow = TextOverflow.Ellipsis
        )
        if (state.shared != null) {
            IconButton(onClick = { onAction(Act.CloseShare) }, enabled = !state.busy,
                modifier = Modifier.homeId("target_close")) {
                Image(painterResource(R.drawable.target_close_icon), "取消分享", Modifier.size(21.dp))
            }
        } else {
            Row(
                modifier = Modifier.background(Color(0xffe6edea), RoundedCornerShape(12.dp))
                    .padding(3.dp).selectableGroup()
            ) {
                listOf(false, true).forEach { onlineOnly ->
                    val chosen = state.onlineOnly == onlineOnly
                    Box(
                        modifier = Modifier.clip(RoundedCornerShape(9.dp))
                            .background(if (chosen) Color.White else Color.Transparent)
                            .selectable(
                                selected = chosen,
                                onClick = { onAction(Act.Filter(onlineOnly)) },
                                role = Role.Tab
                            ).homeId(if (onlineOnly) "online" else "all")
                            .widthIn(min = 51.dp).heightIn(min = 33.dp).padding(horizontal = 9.dp),
                        contentAlignment = Alignment.Center
                    ) {
                        Text(
                            if (onlineOnly) "在线" else "全部", fontSize = 13.sp,
                            fontWeight = if (chosen) FontWeight.SemiBold else FontWeight.Normal,
                            color = if (chosen) Ink else Muted
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun ComputerTile(peer: DeviceUi, enabled: Boolean, sharing: Boolean, onAction: (Act) -> Unit) {
    val statusColor = when {
        !peer.online -> Muted
        peer.status == "有文件待收" -> Amber
        else -> Brand
    }
    Surface(
        modifier = Modifier.fillMaxWidth(),
        color = Color.White, shape = SoftCorner, border = CardOutline
    ) {
        Box {
            Column(
                modifier = Modifier.fillMaxWidth().heightIn(min = 158.dp)
                    .clickable(
                        enabled = enabled,
                        onClickLabel = if (sharing) "发送给${peer.title}" else "传输文件",
                        role = Role.Button,
                        onClick = { onAction(Act.Tap(peer.id)) }
                    ).homeId("device_card")
                    .padding(start = 9.dp, end = 9.dp, top = 24.dp, bottom = 15.dp),
                verticalArrangement = Arrangement.Center,
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                LaptopArt(peer.id, peer.online, Modifier.width(106.dp).height(78.dp))
                Text(
                    peer.title, modifier = Modifier.padding(top = 3.dp).homeId("target_name"),
                    maxLines = 1, overflow = TextOverflow.MiddleEllipsis,
                    fontSize = 15.sp, lineHeight = 21.sp, fontWeight = FontWeight.SemiBold,
                    color = if (peer.online) Ink else Muted
                )
                Row(
                    modifier = Modifier.padding(top = 5.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Box(
                        Modifier.size(7.dp).background(
                            when {
                                !peer.online -> Color(0xffadbbb7)
                                peer.status == "有文件待收" -> Color(0xffde9315)
                                else -> Color(0xff15ad78)
                            }, CircleShape
                        )
                    )
                    Text(
                        peer.status, modifier = Modifier.padding(start = 6.dp).homeId("target_state"),
                        fontSize = 12.sp, lineHeight = 17.sp, color = statusColor, maxLines = 1
                    )
                }
            }
            IconButton(
                onClick = { onAction(Act.Show(Sheet.DETAILS, peer.id)) },
                enabled = enabled,
                modifier = Modifier.align(Alignment.TopEnd).homeId("target_more")
            ) {
                Image(painterResource(R.drawable.more), "${peer.title} · 设备详情", Modifier.size(19.dp))
            }
        }
    }
}

@Composable
private fun EmptyMessage(title: String, checking: Boolean) {
    Column(
        Modifier.fillMaxWidth().homeId("target_empty").padding(top = 32.dp, bottom = 6.dp),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        if (checking) {
            CircularProgressIndicator(Modifier.size(25.dp), color = Brand, strokeWidth = 2.dp)
        } else {
            LaptopArt("offline", false, Modifier.width(118.dp).height(87.dp))
        }
        Text(
            title, modifier = Modifier.padding(top = 16.dp), textAlign = TextAlign.Center,
            color = Muted, fontSize = 14.sp, lineHeight = 22.sp
        )
    }
}

@Composable
private fun Welcome(busy: Boolean, onAction: (Act) -> Unit) {
    Column(
        modifier = Modifier.fillMaxWidth().homeId("pair_panel").padding(top = 24.dp),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        Box(
            modifier = Modifier.size(192.dp),
            contentAlignment = Alignment.Center
        ) {
            Surface(
                shape = CircleShape, color = Color.Transparent,
                border = BorderStroke(1.dp, Color(0xffd4e8e1)), modifier = Modifier.fillMaxSize()
            ) {}
            Box(Modifier.size(158.dp).background(Mist, CircleShape))
            LaptopArt("", true, Modifier.width(150.dp).height(118.dp))
        }
        Text(
            "连接你的第一台设备", color = Ink,
            fontSize = 23.sp, fontWeight = FontWeight.Bold,
            modifier = Modifier.padding(top = 24.dp), textAlign = TextAlign.Center
        )
        Text(
            "在同一局域网的电脑上打开局域互传，\n点击「添加设备」，用手机扫码或输入配对码。",
            color = Muted, fontSize = 14.sp, lineHeight = 22.sp, textAlign = TextAlign.Center,
            modifier = Modifier.padding(top = 11.dp, bottom = 24.dp)
        )
        val button = Modifier.widthIn(max = 340.dp).fillMaxWidth().heightIn(min = 51.dp)
        Button(
            onClick = { onAction(Act.Scan) },
            enabled = !busy, modifier = button.homeId("scan"),
            colors = ButtonDefaults.buttonColors(containerColor = Brand, contentColor = Color.White),
            shape = RoundedCornerShape(14.dp)
        ) { Text("扫码配对", fontWeight = FontWeight.SemiBold, fontSize = 16.sp) }
        Spacer(Modifier.height(11.dp))
        OutlinedButton(
            onClick = { onAction(Act.Show(Sheet.CODE)) },
            enabled = !busy, modifier = button.homeId("code"),
            colors = ButtonDefaults.outlinedButtonColors(contentColor = Brand, containerColor = Color.White),
            shape = RoundedCornerShape(14.dp), border = BorderStroke(1.dp, Color(0xffbcd6ce))
        ) { Text("输入配对码", fontWeight = FontWeight.SemiBold, fontSize = 16.sp) }
        TextButton(
            onClick = { onAction(Act.Show(Sheet.PASTE)) }, enabled = !busy,
            modifier = Modifier.padding(top = 4.dp).homeId("paste")
        ) { Text("粘贴完整邀请", color = Muted) }
    }
}

@Composable
private fun RecentSection(entry: HistoryUi, onAction: (Act) -> Unit) {
    Column(Modifier.padding(top = 2.dp).homeId("recent")) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                "最近传输", color = Ink, fontSize = 16.sp, fontWeight = FontWeight.SemiBold,
                modifier = Modifier.weight(1f)
            )
            TextButton(
                modifier = Modifier.homeId("all_history"),
                contentPadding = PaddingValues(horizontal = 4.dp),
                onClick = { onAction(Act.Show(Sheet.HISTORY)) }
            ) { Text("全部记录  ›", color = Muted, fontSize = 13.sp) }
        }
        FileSummary(entry.name, entry.note, shared = false, received = entry.uri != null) {
            if (entry.uri != null) onAction(Act.Open(entry.uri, entry.name))
            else onAction(Act.Show(Sheet.HISTORY))
        }
    }
}

@Composable
private fun FileSummary(
    name: String, note: String, shared: Boolean, received: Boolean = false, action: (() -> Unit)? = null
) {
    Surface(
        modifier = Modifier.fillMaxWidth(),
        color = Color.White, shape = SoftCorner, border = CardOutline
    ) {
        Row(
            modifier = Modifier.then(
                if (action != null) Modifier.clickable(role = Role.Button, onClick = action) else Modifier
            ).padding(14.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            FileArt(name, Modifier.size(41.dp))
            Column(Modifier.weight(1f)) {
                Text(
                    name, maxLines = 1, overflow = TextOverflow.MiddleEllipsis, color = Ink,
                    fontWeight = FontWeight.SemiBold, fontSize = 14.sp, lineHeight = 20.sp,
                    modifier = if (shared) Modifier.homeId("target_file_name") else Modifier
                )
                Text(
                    note, maxLines = 1, overflow = TextOverflow.Ellipsis, color = Muted,
                    fontSize = 12.sp, lineHeight = 18.sp,
                    modifier = Modifier.padding(top = 3.dp).then(
                        if (shared) Modifier.homeId("target_file_size") else Modifier
                    )
                )
            }
            if (!shared) {
                Text(if (received) "打开" else "已送达", color = Brand, fontSize = 13.sp)
            }
        }
    }
}

@Composable
private fun TaskSummary(tasks: List<TaskUi>, onAction: (Act) -> Unit) {
    val waiting = tasks.count { it.request }
    val current = tasks.firstOrNull { it.request } ?: tasks.first()
    val title = when {
        tasks.size == 1 -> current.title
        waiting > 0 -> "$waiting 项待接受 · 共 ${tasks.size} 项传输"
        else -> "${tasks.size} 项传输"
    }
    Surface(
        onClick = { onAction(Act.Show(Sheet.TASKS)) },
        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 3.dp)
            .homeId("activity_summary"), shape = SoftCorner,
        color = if (waiting > 0) Color(0xfffff4df) else Mist
    ) {
        Column(Modifier.padding(horizontal = 14.dp, vertical = 11.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Column(Modifier.weight(1f)) {
                    Text(
                        title, color = if (waiting > 0) Amber else Brand, fontSize = 14.sp,
                        lineHeight = 19.sp, fontWeight = FontWeight.SemiBold,
                        maxLines = 1, overflow = TextOverflow.Ellipsis
                    )
                    Text(
                        when {
                            tasks.size > 1 || current.progress == null -> current.name
                            else -> current.detail
                        }, fontSize = 12.sp, lineHeight = 17.sp, color = Ink,
                        maxLines = 1, overflow = TextOverflow.Ellipsis
                    )
                }
                if (tasks.size == 1 && current.cancellable && !current.request) {
                    TextButton(
                        onClick = { onAction(Act.Task(current.id, "cancel")) },
                        modifier = Modifier.homeId("feedback_action")
                    ) { Text("取消", color = Brand, fontSize = 13.sp) }
                } else {
                    Text(if (waiting > 0) "处理  ›" else "查看  ›", color = Ink, fontSize = 13.sp)
                }
            }
            current.progress?.let { fraction ->
                LinearProgressIndicator(
                    progress = { fraction.coerceIn(0f, 1f) },
                    modifier = Modifier.fillMaxWidth().padding(top = 8.dp).height(5.dp).homeId("target_progress"),
                    color = Brand, trackColor = Color.White
                )
            }
        }
    }
}

@Composable
private fun Feedback(state: UiState, onAction: (Act) -> Unit) {
    Surface(
        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 9.dp)
            .homeId("feedback").semantics { liveRegion = LiveRegionMode.Polite },
        color = Ink, shape = SoftCorner
    ) {
        Row(
            modifier = Modifier.padding(start = 16.dp, top = 6.dp, bottom = 6.dp, end = 4.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Column(Modifier.weight(1f).padding(vertical = 6.dp)) {
                Text(
                    state.notice, color = Color.White, fontSize = 14.sp, lineHeight = 20.sp,
                    fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.homeId("target_status")
                )
                if (state.noticeDetail.isNotEmpty()) {
                    Text(
                        state.noticeDetail, color = Color(0xffc3e1da),
                        fontSize = 12.sp, lineHeight = 18.sp,
                        maxLines = 3, overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.homeId("target_details")
                    )
                }
            }
            if (state.noticeAction.isNotEmpty()) {
                TextButton(
                    onClick = { onAction(Act.NoticeClick) },
                    modifier = Modifier.homeId("feedback_action")
                ) { Text(state.noticeAction, color = Color(0xffcbfba1), fontWeight = FontWeight.SemiBold) }
            }
            if (!state.busy) {
                IconButton(
                    onClick = { onAction(Act.NoticeClose) },
                    modifier = Modifier.homeId("feedback_close")
                ) {
                    Icon(
                        painterResource(R.drawable.target_close_icon), "关闭", Modifier.size(17.dp),
                        tint = Color(0xffd8e7e1)
                    )
                }
            }
        }
    }
}
