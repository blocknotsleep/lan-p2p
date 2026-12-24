package dev.lanp2p.app

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.IconButton
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/** One tap on a verified device starts delivery. Horizontal swipes only scroll. */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalComposeUiApi::class)
@Composable
internal fun SharePopup(state: UiState, onClose: () -> Unit, onSend: (String) -> Unit) {
    val online = state.devices.filter { it.online && !it.expired }
    val file = state.shared
    ModalBottomSheet(
        onDismissRequest = onClose,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        sheetMaxWidth = 560.dp,
        shape = RoundedCornerShape(topStart = 26.dp, topEnd = 26.dp),
        containerColor = Color.White, contentColor = Ink,
        scrimColor = Color(0x520d201f),
        dragHandle = {
            Spacer(Modifier.padding(top = 9.dp).size(36.dp, 4.dp)
                .background(Color(0xffd5e0dd), CircleShape))
        }
    ) {
        Column(Modifier.fillMaxWidth().sheetTag("share_popup")
            .semantics { testTagsAsResourceId = true }.verticalScroll(rememberScrollState())) {
            Row(Modifier.fillMaxWidth().padding(start = 20.dp, end = 9.dp, top = 6.dp, bottom = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                if (file == null) Image(painterResource(R.drawable.mark), null, Modifier.size(36.dp))
                else FileArt(file.name, Modifier.size(39.dp))
                Column(Modifier.weight(1f)) {
                    Text(file?.name ?: "局域互传", Modifier.sheetTag("target_file_name"),
                        fontWeight = FontWeight.SemiBold, fontSize = 16.sp,
                        maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
                    if (file != null) {
                        Text(file.size, Modifier.sheetTag("target_file_size"), color = Muted,
                            fontSize = 13.sp, lineHeight = 18.sp)
                    }
                }
                IconButton(onClick = onClose, modifier = Modifier.sheetTag("target_close")) {
                    Image(painterResource(R.drawable.target_close_icon), "取消分享",
                        Modifier.size(29.dp).background(CanvasBg, CircleShape).padding(5.dp))
                }
            }
            HorizontalDivider(Modifier.padding(horizontal = 20.dp), color = Color(0xffe8eeeb))
            if (state.notice.isNotBlank()) {
                Text(listOf(state.notice, state.noticeDetail).filter(String::isNotBlank).joinToString(" · "),
                    Modifier.sheetTag("target_status").padding(horizontal = 20.dp, vertical = 16.dp)
                        .semantics { liveRegion = LiveRegionMode.Polite },
                    color = if (state.busy) Muted else Color(0xff9e422c), fontSize = 14.sp)
            }
            if (file != null && !state.busy && !state.loading && online.isNotEmpty()) {
                Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                    Image(painterResource(R.drawable.mark), null, Modifier.size(18.dp))
                    Text("点按设备直接发送", Modifier.weight(1f).sheetTag("target_heading"),
                        fontSize = 13.sp, color = Muted)
                    Text("${online.size} 台在线", fontSize = 12.sp, color = Muted)
                }
                LazyRow(
                    modifier = Modifier.fillMaxWidth().sheetTag("target_list"),
                    contentPadding = PaddingValues(start = 9.dp, end = 9.dp, bottom = 16.dp),
                    horizontalArrangement = Arrangement.spacedBy(4.dp)
                ) {
                    items(online, key = { it.id }) { peer ->
                        Column(Modifier.width(100.dp).clip(RoundedCornerShape(16.dp))
                            .sheetTag("device_card")
                            .clickable(role = Role.Button, onClickLabel = "发送给${peer.title}") { onSend(peer.id) }
                            .padding(vertical = 4.dp),
                            horizontalAlignment = Alignment.CenterHorizontally) {
                            Box(Modifier.size(74.dp).background(CanvasBg, CircleShape),
                                contentAlignment = Alignment.Center) {
                                LaptopArt(peer.id, true, Modifier.size(63.dp, 49.dp))
                                Box(Modifier.align(Alignment.BottomEnd).padding(end = 4.dp, bottom = 4.dp)
                                    .size(15.dp).background(Color.White, CircleShape).padding(2.5.dp)
                                    .background(Color(0xff17ae78), CircleShape))
                            }
                            Text(peer.title, Modifier.padding(top = 7.dp, start = 3.dp, end = 3.dp)
                                .sheetTag("target_name"), fontSize = 14.sp,
                                fontWeight = FontWeight.Medium, lineHeight = 18.sp,
                                textAlign = TextAlign.Center, maxLines = 2, overflow = TextOverflow.Ellipsis)
                        }
                    }
                }
            } else if (state.notice.isEmpty()) {
                ShareHint(state)
            }
        }
    }
}

@Composable
private fun ShareHint(state: UiState) {
    val searching = state.loading || state.devices.any { it.status == "连接中" }
    val hint = when {
        state.loading -> "正在准备文件…"
        searching -> "正在查找在线设备…"
        state.devices.isEmpty() -> "请先在「局域互传」中配对电脑。"
        state.devices.all { it.expired } -> "设备授权已失效，请重新配对。"
        else -> "暂无在线设备，请确认电脑已打开「局域互传」并连接同一局域网。"
    }
    Row(Modifier.fillMaxWidth().sheetTag("target_empty").heightIn(min = 116.dp).padding(20.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically) {
        if (searching) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp, color = Brand)
        SheetNote(hint)
    }
}
