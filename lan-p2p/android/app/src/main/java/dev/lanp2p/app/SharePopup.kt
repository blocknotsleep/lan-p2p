package dev.lanp2p.app

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/** v7 Two-Step Push Share Popup: Step 1 ultra-minimal device strip -> Push Step 2 optional switches (all OFF by default). */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalComposeUiApi::class)
@Composable
internal fun SharePopup(
    state: UiState,
    onClose: () -> Unit,
    onSend: (peerId: String, singleName: String?, groupFolder: String?, batchPrefix: String?) -> Unit
) {
    val colors = MaterialTheme.colorScheme
    val online = state.devices.filter { it.online && !it.expired }
    val file = state.shared
    val isBatch = state.sharedCount > 1
    val singleParts = remember(file?.name, isBatch) {
        if (!isBatch && file != null) FileVault.splitExtension(file.name) else "" to ""
    }

    var selectedPeerId by remember(file?.name) { mutableStateOf<String?>(null) }
    val selectedPeer = selectedPeerId?.let { id -> online.firstOrNull { it.id == id } }

    var showOptions by remember(file?.name) { mutableStateOf(false) }
    var groupFolder by remember(file?.name) { mutableStateOf("") }
    var batchPrefix by remember(file?.name) { mutableStateOf("") }
    var singleBase by remember(file?.name) { mutableStateOf(singleParts.first) }

    val cleanFolder = groupFolder.trim()
    val cleanSingleBase = singleBase.trim()
    val cleanPrefix = batchPrefix.trim()

    val folderError: String? = if (cleanFolder.isNotEmpty() && !FileVault.validComponent(cleanFolder)) {
        L10n.t("名称不能包含 / \\ : * ? \" < > | 或 ..，且不能以 . 开头或结尾", "Invalid folder name")
    } else null
    val singleError: String? = if (!isBatch && cleanSingleBase.isNotEmpty() && !FileVault.validComponent(cleanSingleBase + singleParts.second)) {
        L10n.t("名称不能包含 / \\ : * ? \" < > | 或 ..，且不能以 . 开头或结尾", "Invalid filename")
    } else null
    val batchError: String? = if (isBatch && cleanPrefix.isNotEmpty() && !FileVault.validComponent(cleanPrefix)) {
        L10n.t("名称不能包含 / \\ : * ? \" < > | 或 ..，且不能以 . 开头或结尾", "Invalid prefix")
    } else null
    val namingError = folderError ?: singleError ?: batchError
    val namingValid = namingError == null
    val customizedSummary = buildList {
        if (cleanFolder.isNotEmpty()) add(L10n.t("分组「$cleanFolder」", "Folder: $cleanFolder"))
        if (isBatch) {
            if (cleanPrefix.isNotEmpty()) add(L10n.t("前缀「$cleanPrefix」", "Prefix: $cleanPrefix"))
        } else if (cleanSingleBase.isNotEmpty() && cleanSingleBase != singleParts.first) {
            add(L10n.t("改名「$cleanSingleBase${singleParts.second}」", "Rename: $cleanSingleBase${singleParts.second}"))
        }
    }.joinToString(" · ")

    ModalBottomSheet(
        onDismissRequest = onClose,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        sheetMaxWidth = 540.dp,
        shape = RoundedCornerShape(topStart = 24.dp, topEnd = 24.dp),
        containerColor = colors.surface,
        contentColor = colors.onSurface,
        scrimColor = Color(0x47000000),
        dragHandle = {
            Spacer(
                Modifier.padding(top = 10.dp).size(34.dp, 4.dp)
                    .background(colors.onSurfaceVariant.copy(alpha = 0.35f), CircleShape)
            )
        }
    ) {
        Box(
            Modifier.fillMaxWidth().sheetTag("share_popup")
                .semantics { testTagsAsResourceId = true }
                .verticalScroll(rememberScrollState())
                .padding(bottom = 18.dp)
        ) {
            AnimatedContent(
                targetState = selectedPeer,
                transitionSpec = {
                    val push = targetState != null
                    if (push) {
                        (slideInHorizontally(tween(260)) { it / 2 } + fadeIn(tween(200))) togetherWith
                            (slideOutHorizontally(tween(240)) { -it / 3 } + fadeOut(tween(180)))
                    } else {
                        (slideInHorizontally(tween(260)) { -it / 3 } + fadeIn(tween(200))) togetherWith
                            (slideOutHorizontally(tween(240)) { it / 2 } + fadeOut(tween(180)))
                    }
                },
                label = "share_push"
            ) { peer ->
                if (peer == null) {
                    // Step 1: Ultra-minimal file summary + online devices (ZERO inputs, ZERO switches)
                    Column(Modifier.fillMaxWidth()) {
                        Row(
                            Modifier.fillMaxWidth().padding(start = 20.dp, end = 10.dp, top = 6.dp, bottom = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp)
                        ) {
                            if (file == null) Image(painterResource(R.drawable.mark), null, Modifier.size(40.dp))
                            else FileArt(file.name, Modifier.size(42.dp))
                            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(
                                    file?.name ?: "局域互传",
                                    Modifier.sheetTag("target_file_name"),
                                    fontWeight = FontWeight.SemiBold,
                                    fontSize = 16.sp,
                                    maxLines = 1,
                                    overflow = TextOverflow.MiddleEllipsis,
                                    color = colors.onSurface
                                )
                                if (file != null) {
                                    Text(
                                        file.size,
                                        Modifier.sheetTag("target_file_size"),
                                        color = colors.onSurfaceVariant,
                                        fontSize = 12.5.sp
                                    )
                                }
                            }
                            IconButton(onClick = onClose, modifier = Modifier.sheetTag("target_close")) {
                                Image(
                                    painterResource(R.drawable.target_close_icon),
                                    "取消分享",
                                    Modifier.size(30.dp).background(colors.surfaceVariant, CircleShape).padding(7.dp)
                                )
                            }
                        }

                        if (state.notice.isNotBlank()) {
                            Text(
                                listOf(state.notice, state.noticeDetail).filter(String::isNotBlank).joinToString(" · "),
                                Modifier.sheetTag("target_status").padding(horizontal = 18.dp, vertical = 14.dp)
                                    .semantics { liveRegion = LiveRegionMode.Polite },
                                color = if (state.busy) colors.onSurfaceVariant else WarningRed,
                                fontSize = 13.sp
                            )
                        }

                        if (file != null && !state.busy && !state.loading && online.isNotEmpty()) {
                            HorizontalDivider(Modifier.padding(horizontal = 18.dp, vertical = 4.dp), color = colors.outlineVariant)
                            Row(
                                Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 4.dp),
                                horizontalArrangement = Arrangement.SpaceBetween
                            ) {
                                Text(L10n.t("在线电脑", "Online"), fontSize = 11.5.sp, color = colors.onSurfaceVariant)
                                Text("${online.size}", fontSize = 11.5.sp, color = colors.onSurfaceVariant)
                            }
                            LazyRow(
                                modifier = Modifier.fillMaxWidth().sheetTag("target_list"),
                                contentPadding = PaddingValues(horizontal = 14.dp, vertical = 6.dp),
                                horizontalArrangement = Arrangement.spacedBy(12.dp)
                            ) {
                                items(online, key = { it.id }) { target ->
                                    Column(
                                        Modifier.width(82.dp).clip(RoundedCornerShape(16.dp))
                                            .sheetTag("device_card")
                                            .clickable(
                                                role = Role.Button,
                                                onClickLabel = "选择${target.title}"
                                            ) { selectedPeerId = target.id }
                                            .padding(vertical = 4.dp),
                                        horizontalAlignment = Alignment.CenterHorizontally
                                    ) {
                                        Surface(
                                            modifier = Modifier.size(60.dp),
                                            shape = RoundedCornerShape(20.dp),
                                            color = colors.surfaceVariant,
                                            border = BorderStroke(0.5.dp, colors.outlineVariant)
                                        ) {
                                            Box(contentAlignment = Alignment.Center) {
                                                LaptopArt(target.id, true, Modifier.size(24.dp))
                                                Box(
                                                    Modifier.align(Alignment.BottomEnd).padding(5.dp)
                                                        .size(9.dp).background(colors.surface, CircleShape)
                                                        .padding(1.5.dp).background(OnlineGreen, CircleShape)
                                                )
                                            }
                                        }
                                        Text(
                                            target.title,
                                            Modifier.padding(top = 6.dp).sheetTag("target_name"),
                                            fontSize = 11.5.sp,
                                            fontWeight = FontWeight.Medium,
                                            lineHeight = 15.sp,
                                            color = colors.onSurface,
                                            textAlign = TextAlign.Center,
                                            maxLines = 2,
                                            overflow = TextOverflow.Ellipsis
                                        )
                                    }
                                }
                            }
                        } else if (state.notice.isEmpty()) {
                            ShareHint(state)
                        }
                    }
                } else {
                    // Step 2: iCloud / Google Drive polished Push Confirm
                    Column(
                        Modifier.fillMaxWidth().padding(horizontal = 20.dp),
                        verticalArrangement = Arrangement.spacedBy(14.dp)
                    ) {
                        Row(
                            Modifier.fillMaxWidth().padding(top = 2.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Row(
                                modifier = Modifier
                                    .clip(RoundedCornerShape(8.dp))
                                    .clickable { selectedPeerId = null }
                                    .padding(end = 8.dp, top = 6.dp, bottom = 6.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(2.dp)
                            ) {
                                ChevronLeftIcon(colors.primary, Modifier.size(16.dp))
                                Text(
                                    L10n.t("返回", "Back"),
                                    color = colors.primary,
                                    fontSize = 14.5.sp,
                                    fontWeight = FontWeight.Medium
                                )
                            }
                            Text(
                                L10n.t("发给 ${peer.title}", "Send to ${peer.title}"),
                                modifier = Modifier.weight(1f).padding(horizontal = 6.dp),
                                textAlign = TextAlign.Center,
                                fontWeight = FontWeight.SemiBold,
                                fontSize = 15.5.sp,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                            IconButton(onClick = onClose, modifier = Modifier.size(34.dp).sheetTag("target_close")) {
                                Image(
                                    painterResource(R.drawable.target_close_icon),
                                    "取消分享",
                                    Modifier.size(28.dp).background(colors.surfaceVariant, CircleShape).padding(6.dp)
                                )
                            }
                        }

                        if (file != null) {
                            Row(
                                Modifier.fillMaxWidth()
                                    .background(colors.surfaceVariant.copy(alpha = 0.72f), RoundedCornerShape(14.dp))
                                    .padding(horizontal = 13.dp, vertical = 11.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(11.dp)
                            ) {
                                FileArt(file.name, Modifier.size(36.dp))
                                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                    Text(file.name, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.MiddleEllipsis, color = colors.onSurface)
                                    Text(file.size, fontSize = 12.sp, color = colors.onSurfaceVariant)
                                }
                            }
                        }

                        // Whisper-light neutral disclosure row
                        Surface(
                            onClick = { showOptions = !showOptions },
                            modifier = Modifier.fillMaxWidth(),
                            shape = RoundedCornerShape(12.dp),
                            color = colors.surfaceVariant.copy(alpha = 0.55f),
                            border = BorderStroke(0.5.dp, colors.outlineVariant)
                        ) {
                            Row(
                                modifier = Modifier.fillMaxWidth().height(40.dp).padding(horizontal = 12.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp)
                            ) {
                                SliderTuneIcon(colors.onSurfaceVariant, Modifier.size(15.dp))
                                Text(
                                    if (showOptions) L10n.t("收起重命名与分组", "Hide rename & folder")
                                    else L10n.t("重命名或分组存入", "Rename or group into folder"),
                                    color = colors.onSurface,
                                    fontSize = 13.sp,
                                    fontWeight = FontWeight.Medium
                                )
                                Spacer(Modifier.weight(1f))
                                if (!showOptions && customizedSummary.isNotEmpty()) {
                                    Text(
                                        customizedSummary,
                                        color = colors.onPrimaryContainer,
                                        fontSize = 11.sp,
                                        fontWeight = FontWeight.Medium,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                        modifier = Modifier
                                            .background(colors.primaryContainer, CircleShape)
                                            .padding(horizontal = 8.dp, vertical = 2.dp)
                                    )
                                }
                                ChevronDownIcon(colors.onSurfaceVariant, rotatedUp = showOptions, modifier = Modifier.size(14.dp))
                            }
                        }

                        AnimatedVisibility(visible = showOptions) {
                            val today = FileVault.today()
                            Surface(
                                modifier = Modifier.fillMaxWidth(),
                                shape = RoundedCornerShape(14.dp),
                                color = colors.surfaceVariant.copy(alpha = 0.6f),
                                border = BorderStroke(0.5.dp, colors.outlineVariant)
                            ) {
                                Column(
                                    Modifier.fillMaxWidth().padding(13.dp),
                                    verticalArrangement = Arrangement.spacedBy(11.dp)
                                ) {
                                    if (!isBatch) {
                                        Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
                                            Text(L10n.t("主文件名", "Filename"), fontSize = 11.5.sp, fontWeight = FontWeight.Medium, color = colors.onSurfaceVariant)
                                            ShareInputField(
                                                value = singleBase,
                                                onValueChange = { singleBase = it },
                                                placeholder = L10n.t("留空保持原名", "Keep original"),
                                                suffix = singleParts.second,
                                                isError = singleError != null
                                            )
                                            if (cleanSingleBase.isNotEmpty() && cleanSingleBase != singleParts.first) {
                                                Text(
                                                    L10n.t("发送名称：$cleanSingleBase${singleParts.second}", "Filename: $cleanSingleBase${singleParts.second}"),
                                                    fontSize = 11.sp,
                                                    color = colors.onSurfaceVariant,
                                                    maxLines = 1,
                                                    overflow = TextOverflow.Ellipsis
                                                )
                                            }
                                        }
                                        Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
                                            Text(L10n.t("分组文件夹（可选）", "Group folder (optional)"), fontSize = 11.5.sp, fontWeight = FontWeight.Medium, color = colors.onSurfaceVariant)
                                            ShareInputField(
                                                value = groupFolder,
                                                onValueChange = { groupFolder = it },
                                                placeholder = L10n.t("留空存入 $today/", "Leave empty for $today/"),
                                                isError = folderError != null
                                            )
                                            if (cleanFolder.isNotEmpty()) {
                                                Text(
                                                    L10n.t("保存至：$today / $cleanFolder/", "Path: $today / $cleanFolder/"),
                                                    fontSize = 11.sp,
                                                    color = colors.onSurfaceVariant,
                                                    maxLines = 1,
                                                    overflow = TextOverflow.Ellipsis
                                                )
                                            }
                                        }
                                    } else {
                                        Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
                                            Text(L10n.t("分组文件夹（可选）", "Group folder (optional)"), fontSize = 11.5.sp, fontWeight = FontWeight.Medium, color = colors.onSurfaceVariant)
                                            ShareInputField(
                                                value = groupFolder,
                                                onValueChange = { groupFolder = it },
                                                placeholder = L10n.t("在 $today/ 下新建子文件夹", "Subfolder under $today/"),
                                                isError = folderError != null
                                            )
                                            if (cleanFolder.isNotEmpty()) {
                                                Text(
                                                    L10n.t("保存至：$today / $cleanFolder/", "Path: $today / $cleanFolder/"),
                                                    fontSize = 11.sp,
                                                    color = colors.onSurfaceVariant,
                                                    maxLines = 1,
                                                    overflow = TextOverflow.Ellipsis
                                                )
                                            }
                                        }
                                        Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
                                            Text(L10n.t("统一命名前缀（可选）", "Batch prefix (optional)"), fontSize = 11.5.sp, fontWeight = FontWeight.Medium, color = colors.onSurfaceVariant)
                                            ShareInputField(
                                                value = batchPrefix,
                                                onValueChange = { batchPrefix = it },
                                                placeholder = L10n.t("自动追加 _01、_02 序号", "Adds _01, _02 automatically"),
                                                isError = batchError != null
                                            )
                                            if (cleanPrefix.isNotEmpty()) {
                                                Text(
                                                    L10n.t("命名预览：${cleanPrefix}_01、${cleanPrefix}_02…", "Preview: ${cleanPrefix}_01, ${cleanPrefix}_02…"),
                                                    fontSize = 11.sp,
                                                    color = colors.onSurfaceVariant,
                                                    maxLines = 1,
                                                    overflow = TextOverflow.Ellipsis
                                                )
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        if (namingError != null) {
                            Text(namingError, fontSize = 11.5.sp, color = WarningRed)
                        }

                        Button(
                            onClick = {
                                onSend(
                                    peer.id,
                                    if (!isBatch) cleanSingleBase.ifEmpty { null } else null,
                                    cleanFolder.ifEmpty { null },
                                    if (isBatch) cleanPrefix.ifEmpty { null } else null
                                )
                            },
                            enabled = namingValid && !state.busy,
                            modifier = Modifier.fillMaxWidth().height(48.dp),
                            shape = RoundedCornerShape(14.dp),
                            colors = ButtonDefaults.buttonColors(
                                containerColor = colors.primary,
                                contentColor = Color.White
                            )
                        ) {
                            Text(L10n.t("立即发送", "Send Now"), fontSize = 15.5.sp, fontWeight = FontWeight.SemiBold)
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun ShareInputField(
    value: String,
    onValueChange: (String) -> Unit,
    placeholder: String,
    suffix: String = "",
    isError: Boolean = false
) {
    val colors = MaterialTheme.colorScheme
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .height(42.dp)
            .clip(RoundedCornerShape(10.dp))
            .background(colors.surface)
            .border(
                width = if (isError) 1.dp else 0.5.dp,
                color = if (isError) WarningRed else colors.outlineVariant,
                shape = RoundedCornerShape(10.dp)
            ),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Box(
            modifier = Modifier.weight(1f).padding(horizontal = 11.dp),
            contentAlignment = Alignment.CenterStart
        ) {
            if (value.isEmpty()) {
                Text(
                    placeholder,
                    fontSize = 12.5.sp,
                    color = colors.onSurfaceVariant.copy(alpha = 0.72f),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }
            BasicTextField(
                value = value,
                onValueChange = onValueChange,
                singleLine = true,
                textStyle = TextStyle(color = colors.onSurface, fontSize = 13.sp),
                cursorBrush = SolidColor(colors.primary),
                modifier = Modifier.fillMaxWidth()
            )
        }
        if (suffix.isNotEmpty()) {
            Box(
                modifier = Modifier
                    .height(42.dp)
                    .background(colors.surfaceVariant)
                    .padding(horizontal = 11.dp),
                contentAlignment = Alignment.Center
            ) {
                Text(
                    suffix,
                    fontSize = 11.5.sp,
                    fontWeight = FontWeight.SemiBold,
                    fontFamily = FontFamily.Monospace,
                    color = colors.onSurfaceVariant
                )
            }
        }
    }
}

@Composable
private fun ShareHint(state: UiState) {
    val colors = MaterialTheme.colorScheme
    val searching = state.loading || state.devices.any { it.status == "连接中" }
    val hint = when {
        state.loading -> L10n.t("准备中…", "Preparing…")
        searching -> L10n.t("查找中…", "Searching…")
        state.devices.isEmpty() -> L10n.t("未配对电脑", "No paired computers")
        state.devices.all { it.expired } -> L10n.t("授权已失效", "Authorization expired")
        else -> L10n.t("未发现在线电脑", "No online computers")
    }
    Row(
        Modifier.fillMaxWidth().sheetTag("target_empty").heightIn(min = 96.dp).padding(18.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically
    ) {
        if (searching) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp, color = colors.primary)
        SheetNote(hint)
    }
}
