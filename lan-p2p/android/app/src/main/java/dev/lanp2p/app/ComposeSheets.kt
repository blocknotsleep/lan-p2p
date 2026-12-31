package dev.lanp2p.app

import android.os.Build
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.ModalBottomSheetProperties
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SheetValue
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.SecureFlagPolicy

internal val WarningRed = Color(0xffb33232)
internal fun Modifier.sheetTag(id: String) = testTag("dev.lanp2p.app:id/$id")

/** Forms live only for this sheet. A new task or device must not reuse another one's state. */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalComposeUiApi::class)
@Composable
internal fun ComposeSheets(state: UiState, onAction: (Act) -> Unit) {
    val sheet = state.sheet ?: return
    val peer = state.target
    val approval = sheet == Sheet.INCOMING
    val sensitive = sheet == Sheet.CODE || sheet == Sheet.PASTE
    val close = { onAction(Act.Dismiss) }
    key(sheet, peer?.id, state.incoming?.id) {
        val modal = rememberModalBottomSheetState(
            skipPartiallyExpanded = true,
            confirmValueChange = { !approval || it != SheetValue.Hidden }
        )
        ModalBottomSheet(
            onDismissRequest = { if (!approval) close() },
            sheetState = modal,
            sheetMaxWidth = 500.dp,
            properties = ModalBottomSheetProperties(
                securePolicy = if (sensitive) SecureFlagPolicy.SecureOn else SecureFlagPolicy.Inherit,
                shouldDismissOnBackPress = !approval
            ),
            containerColor = MaterialTheme.colorScheme.surface,
            contentColor = MaterialTheme.colorScheme.onSurface,
            shape = RoundedCornerShape(topStart = 24.dp, topEnd = 24.dp),
            scrimColor = Color(0x52000000),
            dragHandle = {
                if (!approval) Spacer(
                    Modifier.padding(vertical = 11.dp).size(36.dp, 4.dp)
                        .background(MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.35f), CircleShape)
                )
            },
        ) {
            Column(
                Modifier.fillMaxWidth().semantics { testTagsAsResourceId = true }
                    .verticalScroll(rememberScrollState()).padding(horizontal = 22.dp)
                    .padding(top = if (approval) 18.dp else 0.dp, bottom = 24.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp)
            ) {
                val title = when (sheet) {
                    Sheet.ADD -> "添加设备"
                    Sheet.CODE -> "输入配对码"
                    Sheet.PASTE -> "粘贴完整邀请"
                    Sheet.DEVICE -> ""
                    Sheet.DETAILS -> "设备详情"
                    Sheet.ADDRESS -> "更改地址"
                    Sheet.REVOKE -> "解除配对？"
                    Sheet.CONFIRM -> "发送文件？"
                    Sheet.INCOMING -> "收到文件"
                    Sheet.TASKS -> "传输列表"
                    Sheet.HISTORY -> "传输记录"
                    Sheet.SELF -> "本机信息"
                    Sheet.VAULT_PICK -> L10n.t("从文件库选择", "Select from Vault")
                }
                if (sheet != Sheet.DEVICE) {
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Text(title, Modifier.weight(1f).semantics { heading() }, fontSize = 21.sp,
                            fontWeight = FontWeight.SemiBold)
                        if (!approval) CloseButton(close)
                    }
                }
                when (sheet) {
                    Sheet.ADD -> {
                        SheetNote("在电脑上打开「局域互传」，点「添加设备」。")
                        SheetButton("扫码配对", Modifier.fillMaxWidth().sheetTag("scan")) {
                            onAction(Act.Scan)
                        }
                        SheetButton("输入配对码", Modifier.fillMaxWidth().sheetTag("code"), false) {
                            onAction(Act.Show(Sheet.CODE))
                        }
                        TextButton(onClick = { onAction(Act.Show(Sheet.PASTE)) },
                            modifier = Modifier.fillMaxWidth().sheetTag("paste")) { Text("粘贴完整邀请") }
                    }
                    Sheet.CODE, Sheet.PASTE, Sheet.ADDRESS ->
                        PairForm(sheet, peer?.address.orEmpty(), onAction)
                    Sheet.DEVICE -> if (peer != null) SendPanel(peer, state.busy, onAction)
                    Sheet.DETAILS -> if (peer != null) DetailsPanel(peer, state.busy, onAction)
                    Sheet.REVOKE -> if (peer != null) {
                        Text("将解除与「${peer.title}」的配对。", fontSize = 16.sp)
                        SheetNote("已经收到的文件会保留。再次传输需要重新配对。")
                        Actions("取消", close, "解除配对", { onAction(Act.Revoke) },
                            enabled = !state.busy, destructive = true)
                    }
                    Sheet.CONFIRM, Sheet.INCOMING -> {
                        val file = state.file
                        if (peer != null && file != null && (!approval || state.incoming != null)) {
                            ConfirmPanel(peer, file, if (approval) state.incoming else null,
                                state.busy, onAction)
                        } else {
                            SheetNote("这份请求已失效。")
                            SheetButton("关闭", Modifier.fillMaxWidth(), click = close)
                        }
                    }
                    Sheet.TASKS -> TransferList(state, onAction)
                    Sheet.HISTORY -> HistoryList(state.history, onAction)
                    Sheet.VAULT_PICK -> VaultPickerSheet(state, onAction)
                    Sheet.SELF -> {
                        val context = LocalContext.current
                        val colors = MaterialTheme.colorScheme
                        var selfNameDraft by remember(state.localName) { mutableStateOf(state.localName) }
                        Text(L10n.t("本机名称（心跳同步给已配对电脑）", "This Device Name (synced on heartbeat)"),
                            fontWeight = FontWeight.Medium, fontSize = 13.sp, color = colors.onSurfaceVariant)
                        Row(
                            Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp)
                        ) {
                            OutlinedTextField(
                                value = selfNameDraft,
                                onValueChange = { if (it.length <= 32) selfNameDraft = it },
                                modifier = Modifier.weight(1f),
                                singleLine = true,
                                shape = RoundedCornerShape(12.dp),
                                placeholder = { Text(android.os.Build.MODEL) }
                            )
                            SheetButton(
                                L10n.t("保存", "Save"),
                                enabled = selfNameDraft.trim().isNotEmpty()
                            ) {
                                onAction(Act.RenameSelf(selfNameDraft.trim()))
                            }
                        }
                        SelectionContainer {
                            Text(L10n.t("本机 ID  ${state.localId}", "Device ID  ${state.localId}"), color = colors.onSurfaceVariant, fontFamily = FontFamily.Monospace,
                                modifier = Modifier.sheetTag("identity"), fontSize = 13.sp)
                        }
                        HorizontalDivider(color = colors.outlineVariant)
                        Text(L10n.t("显示语言", "Language"), fontWeight = FontWeight.Medium, fontSize = 14.sp)
                        Row(
                            Modifier.fillMaxWidth().background(colors.surfaceVariant, RoundedCornerShape(10.dp)).padding(3.dp),
                            horizontalArrangement = Arrangement.spacedBy(3.dp)
                        ) {
                            AppLanguage.entries.forEach { lang ->
                                val selected = L10n.language == lang
                                Text(
                                    lang.shortLabel(),
                                    modifier = Modifier.weight(1f)
                                        .clip(RoundedCornerShape(8.dp))
                                        .background(if (selected) colors.surface else Color.Transparent)
                                        .selectable(selected = selected, role = Role.RadioButton) {
                                            L10n.select(context, lang)
                                        }
                                        .padding(vertical = 8.dp),
                                    textAlign = TextAlign.Center,
                                    fontSize = 13.sp,
                                    fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                                    color = if (selected) colors.primary else colors.onSurfaceVariant
                                )
                            }
                        }
                        HorizontalDivider(color = colors.outlineVariant)
                        Text(L10n.t("已配对 ${state.devices.size} 台设备", "Paired: ${state.devices.size}"), fontWeight = FontWeight.Medium)
                        SheetNote(L10n.t("接收文件统一存入应用文件库，需要时可导出到系统任意位置（不占双份空间）。",
                            "Received files stay in the app Vault. Export anytime without duplicate storage."))
                        SheetButton(L10n.t("打开文件库", "Open Vault"), Modifier.fillMaxWidth(), false) {
                            onAction(Act.Dismiss)
                            onAction(Act.SwitchTab(AppTab.VAULT))
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun CloseButton(close: () -> Unit) {
    IconButton(onClick = close, modifier = Modifier.sheetTag("sheet_close")
        .semantics { contentDescription = "关闭" }) {
        Canvas(Modifier.size(29.dp).background(CanvasBg, CircleShape).padding(9.dp)) {
            drawLine(Muted, Offset.Zero, Offset(size.width, size.height), 1.65.dp.toPx(), StrokeCap.Round)
            drawLine(Muted, Offset(size.width, 0f), Offset(0f, size.height), 1.65.dp.toPx(), StrokeCap.Round)
        }
    }
}

@Composable
internal fun SheetNote(value: String, modifier: Modifier = Modifier) {
    Text(value, modifier, fontSize = 13.sp, lineHeight = 20.sp, color = Muted)
}

@Composable
internal fun SheetButton(
    label: String, modifier: Modifier = Modifier, primary: Boolean = true,
    enabled: Boolean = true, destructive: Boolean = false, click: () -> Unit
) {
    val colors = MaterialTheme.colorScheme
    Button(onClick = click, modifier = modifier.heightIn(min = 46.dp), enabled = enabled,
        shape = RoundedCornerShape(12.dp), colors = ButtonDefaults.buttonColors(
            containerColor = if (destructive) WarningRed else if (primary) colors.primary else colors.surfaceVariant,
            contentColor = if (primary || destructive) Color.White else colors.onSurface)
    ) {
        Text(label, fontWeight = FontWeight.SemiBold, fontSize = 15.sp, textAlign = TextAlign.Center)
    }
}

@Composable
internal fun Actions(
    left: String, cancel: () -> Unit, right: String, confirm: () -> Unit,
    enabled: Boolean = true, destructive: Boolean = false, tag: String = "button1"
) {
    Row(Modifier.fillMaxWidth().padding(top = 4.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        SheetButton(left, Modifier.weight(1f).sheetTag("button2"), false, click = cancel)
        SheetButton(right, Modifier.weight(1.4f).sheetTag(tag), enabled = enabled,
            destructive = destructive, click = confirm)
    }
}

@Composable
private fun SendPanel(peer: DeviceUi, busy: Boolean, onAction: (Act) -> Unit) {
    Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
            CloseButton { onAction(Act.Dismiss) }
        }
        LaptopArt(peer.id, peer.online, Modifier.size(118.dp, 88.dp))
        Text(peer.title, Modifier.padding(top = 8.dp), fontSize = 21.sp,
            fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
        Text(when {
            peer.expired -> "授权已失效，请重新配对"
            peer.online -> "已配对 · 在线"
            else -> "设备离线，请在电脑上打开「局域互传」"
        }, Modifier.padding(top = 4.dp, bottom = 20.dp), color = if (peer.online) Brand else Muted,
            fontSize = 14.sp, textAlign = TextAlign.Center)
        if (peer.online && !peer.expired) {
            Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                SheetButton(L10n.t("从系统选择文件", "System Files"), Modifier.sheetTag("send").fillMaxWidth(), enabled = !busy) {
                    onAction(Act.Pick)
                }
                SheetButton(L10n.t("从已接收文件库选择", "From Vault"), Modifier.sheetTag("send_vault").fillMaxWidth(), false, enabled = !busy) {
                    onAction(Act.Show(Sheet.VAULT_PICK, peer.id))
                }
            }
        } else {
            SheetButton("知道了", Modifier.fillMaxWidth(), false) { onAction(Act.Dismiss) }
        }
    }
}

@Composable
private fun PeerSummary(peer: DeviceUi, note: String) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        LaptopArt(peer.id, peer.online, Modifier.size(72.dp, 55.dp))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(peer.title, Modifier.sheetTag("confirm_name"), fontWeight = FontWeight.SemiBold,
                fontSize = 17.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Text(note, Modifier.sheetTag("confirm_address"), color = if (peer.online) Brand else Muted,
                fontSize = 13.sp)
        }
    }
}

@Composable
private fun ConfirmPanel(peer: DeviceUi, file: FileUi, incoming: TaskUi?, busy: Boolean, onAction: (Act) -> Unit) {
    PeerSummary(peer, if (incoming != null) "发送设备 · ${peer.status}" else "接收设备 · ${peer.status}")
    val colors = MaterialTheme.colorScheme
    if (incoming != null) {
        Row(Modifier.fillMaxWidth().background(colors.surfaceVariant, RoundedCornerShape(14.dp)).padding(14.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            FileArt(file.name, Modifier.size(44.dp))
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(file.name, Modifier.sheetTag("confirm_file_name"),
                    fontWeight = FontWeight.SemiBold, fontSize = 15.sp, maxLines = 5, overflow = TextOverflow.Ellipsis)
                Text(file.size, Modifier.sheetTag("confirm_file_size"), color = Muted, fontSize = 13.sp)
            }
        }
        SheetNote(L10n.t("接受后保存到应用文件库，不会自动打开。", "Saved to app Vault without auto-opening."))
        Actions("拒绝", { onAction(Act.Task(incoming.id, "decline")) },
            "接受", { onAction(Act.Task(incoming.id, "accept")) })
    } else {
        val parts = remember(file.name) { FileVault.splitExtension(file.name) }
        var baseName by remember(file.name) { mutableStateOf(parts.first) }
        val ext = parts.second
        val trimmed = baseName.trim()
        val finalName = (trimmed.ifEmpty { parts.first }) + ext
        val valid = trimmed.isEmpty() || FileVault.validComponent(finalName)
        Column(
            Modifier.fillMaxWidth().background(colors.surfaceVariant, RoundedCornerShape(14.dp)).padding(12.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                CategoryBadge(FileCategory.classify(file.name), Modifier.size(36.dp))
                Column(Modifier.weight(1f)) {
                    Text(L10n.t("发送前可改名（锁定后缀）", "Rename before sending (ext locked)"),
                        fontSize = 12.sp, fontWeight = FontWeight.Medium, color = colors.onSurfaceVariant)
                    Text(file.size, Modifier.sheetTag("confirm_file_size"), color = Muted, fontSize = 12.sp)
                }
            }
            OutlinedTextField(
                value = baseName,
                onValueChange = { baseName = it },
                modifier = Modifier.fillMaxWidth().sheetTag("confirm_file_name"),
                singleLine = true,
                shape = RoundedCornerShape(10.dp),
                placeholder = { Text(L10n.t("输入便于检索的主文件名", "Base filename")) },
                suffix = if (ext.isNotEmpty()) { { Text(ext, fontFamily = FontFamily.Monospace, fontWeight = FontWeight.SemiBold) } } else null,
                isError = !valid
            )
            if (!valid) {
                Text(L10n.t("文件名不能包含 / \\ : * ? \" < > | 或 ..，且不能以 . 开头或结尾", "Invalid filename"),
                    color = WarningRed, fontSize = 11.5.sp)
            }
        }
        Actions(
            L10n.t("取消", "Cancel"), { onAction(Act.Dismiss) },
            L10n.t("确认发送", "Send Now"),
            { onAction(Act.ConfirmSend(if (finalName == file.name) null else finalName)) },
            enabled = !busy && peer.online && !peer.expired && valid
        )
    }
}

@Composable
private fun DetailsPanel(peer: DeviceUi, busy: Boolean, onAction: (Act) -> Unit) {
    var nickname by remember(peer.id) { mutableStateOf(peer.nickname) }
    var auto by remember(peer.id) { mutableStateOf(peer.autoAccept) }
    PeerSummary(peer, if (peer.expired) "授权已失效" else peer.status)
    OutlinedTextField(
        value = nickname, onValueChange = { if (it.length <= 26) nickname = it },
        modifier = Modifier.fillMaxWidth().sheetTag("remark"),
        label = { Text("设备备注") }, placeholder = { Text(peer.name) },
        shape = RoundedCornerShape(13.dp), singleLine = true, enabled = !peer.expired,
        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done)
    )
    val colors = MaterialTheme.colorScheme
    Column(verticalArrangement = Arrangement.spacedBy(9.dp)) {
        Text("接收权限", fontWeight = FontWeight.Medium, fontSize = 14.sp, color = colors.onSurface)
        Row(Modifier.fillMaxWidth().selectableGroup()
            .background(colors.surfaceVariant, RoundedCornerShape(12.dp)).padding(3.dp)) {
            listOf(false to "点按接受", true to "完全接受").forEach { (value, label) ->
                val selected = auto == value
                Row(
                    Modifier.weight(1f).heightIn(min = 44.dp)
                        .sheetTag(if (value) "permission_auto" else "permission_tap")
                        .clip(RoundedCornerShape(9.dp))
                        .background(if (selected) colors.surface else Color.Transparent)
                        .selectable(selected = selected, role = Role.RadioButton, enabled = !peer.expired) { auto = value }
                        .padding(horizontal = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.Center
                ) {
                    if (selected) {
                        Canvas(Modifier.padding(end = 5.dp).size(14.dp)) {
                            val bend = Offset(size.width * .38f, size.height * .76f)
                            drawLine(Brand, Offset(size.width * .08f, size.height * .48f),
                                bend, 2.dp.toPx(), StrokeCap.Round)
                            drawLine(Brand, bend, Offset(size.width * .92f, size.height * .2f),
                                2.dp.toPx(), StrokeCap.Round)
                        }
                    }
                    Text(label, fontSize = 14.sp, fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                        color = if (selected) Brand else Muted, textAlign = TextAlign.Center)
                }
            }
        }
        SheetNote(if (auto) "自动保存这台设备发来的文件，不会自动打开。" else "这台设备发来文件时，点「接受」才会开始传输。",
            Modifier.sheetTag("policy_hint"))
    }
    HorizontalDivider(color = colors.outlineVariant)
    SelectionContainer {
        Column(verticalArrangement = Arrangement.spacedBy(3.dp), modifier = Modifier.sheetTag("identity")) {
            SheetNote(peer.name + "  ·  ID " + peer.id.take(12))
            SheetNote(peer.address + "  ·  " + if (peer.expired) "授权已失效" else peer.expires)
        }
    }
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
        TextButton(onClick = { onAction(Act.Show(Sheet.ADDRESS, peer.id)) }, enabled = !busy && !peer.expired,
            modifier = Modifier.sheetTag("edit")) { Text("更改地址", color = if (peer.expired) Muted else Brand) }
        TextButton(onClick = { onAction(Act.Show(Sheet.REVOKE, peer.id)) }, enabled = !busy,
            modifier = Modifier.sheetTag("forget")) { Text("解除配对", color = WarningRed) }
    }
    if (!peer.expired) Actions("取消", { onAction(Act.Dismiss) }, "保存", {
        onAction(Act.Save(nickname.trim(), auto))
    }, enabled = !busy, tag = "permission_save")
}

@Composable
private fun PairForm(sheet: Sheet, initial: String, onAction: (Act) -> Unit) {
    // Keep pairing secrets out of saved state and off the clipboard.
    var host by remember { mutableStateOf(if (sheet == Sheet.ADDRESS) initial else "") }
    var digits by remember { mutableStateOf("") }
    var invite by remember { mutableStateOf("") }
    var attempted by remember { mutableStateOf(false) }
    val address = PairInput.address(host)
    val code = PairInput.digits(digits)
    val token = invite.trim().takeIf { it.startsWith("lanp2p://") && it.length <= 1024 }
    val confirm = {
        attempted = true
        when (sheet) {
            Sheet.PASTE -> if (token != null) onAction(Act.PairInvite(token))
            Sheet.ADDRESS -> if (address != null) onAction(Act.Address(address))
            else -> if (address != null && code != null) onAction(Act.PairCode(address, code))
        }
        Unit
    }
    if (sheet == Sheet.PASTE) {
        SheetNote("从电脑的「添加设备」复制完整邀请，粘贴到这里。")
        OutlinedTextField(invite, { if (it.length <= 1024) invite = it },
            Modifier.fillMaxWidth().sheetTag("invite"),
            label = { Text("完整邀请") }, placeholder = { Text("lanp2p://…") },
            minLines = 3, maxLines = 5, shape = RoundedCornerShape(13.dp),
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, imeAction = ImeAction.Done),
            keyboardActions = KeyboardActions(onDone = { confirm() }),
            isError = attempted && token == null)
        if (attempted && token == null) Text("请粘贴完整的配对邀请", color = WarningRed)
    } else {
        SheetNote(if (sheet == Sheet.CODE) "输入电脑「添加设备」里显示的地址和 8 位配对码。"
            else "更换网络后可填写新地址，验证成功后会记住它。")
        OutlinedTextField(host, { if (it.length <= 64) host = it }, Modifier.fillMaxWidth().sheetTag("code_host"),
            label = { Text("电脑 IP 地址") }, placeholder = { Text("192.168.1.8 或 192.168.1.8:47831") },
            singleLine = true, shape = RoundedCornerShape(13.dp), isError = attempted && address == null,
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri,
                imeAction = if (sheet == Sheet.CODE) ImeAction.Next else ImeAction.Done),
            keyboardActions = KeyboardActions(onDone = { confirm() }))
        if (attempted && address == null) Text("请输入有效的电脑地址", color = WarningRed)
        if (sheet == Sheet.CODE) {
            OutlinedTextField(digits, { if (it.length <= 32) digits = it },
                Modifier.fillMaxWidth().sheetTag("code_digits"), label = { Text("8 位配对码") },
                placeholder = { Text("0000 0000") }, singleLine = true, shape = RoundedCornerShape(13.dp),
                isError = attempted && code == null,
                textStyle = androidx.compose.ui.text.TextStyle(fontFamily = FontFamily.Monospace, fontSize = 21.sp,
                    letterSpacing = 2.sp, color = Ink),
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number, imeAction = ImeAction.Done),
                keyboardActions = KeyboardActions(onDone = { confirm() }))
            if (attempted && code == null) Text("配对码应为 8 位数字", color = WarningRed)
        }
    }
    Actions("取消", { onAction(Act.Dismiss) }, if (sheet == Sheet.ADDRESS) "确认" else "配对", confirm)
}
