package dev.lanp2p.app

import android.content.ClipData
import android.content.Intent
import android.os.Bundle
import android.text.format.Formatter
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * External `ACTION_GET_CONTENT` picker allowing WeChat and other apps to pick files
 * directly from the LAN P2P Vault without duplicating files into public Downloads.
 */
class VaultPickerActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        L10n.init(this)
        enableEdgeToEdge()
        val allowMultiple = intent?.getBooleanExtra(Intent.EXTRA_ALLOW_MULTIPLE, false) == true
        val initialCategory = initialCategoryForMime(intent?.type)

        setContent {
            MaterialTheme(colorScheme = appColorScheme()) {
                var items by remember { mutableStateOf<List<VaultEntry>>(emptyList()) }
                LaunchedEffect(Unit) {
                    items = withContext(Dispatchers.IO) { FileVault.reconcile(this@VaultPickerActivity) }
                }
                ExternalVaultPickerScreen(
                    context = this,
                    allItems = items,
                    allowMultiple = allowMultiple,
                    initialCategory = initialCategory,
                    onCancel = {
                        setResult(RESULT_CANCELED)
                        finish()
                    },
                    onConfirm = { selected ->
                        deliver(selected)
                    }
                )
            }
        }
    }

    private fun initialCategoryForMime(mime: String?): FileCategory {
        val t = mime?.lowercase()?.trim().orEmpty()
        return when {
            t.startsWith("image/") -> FileCategory.IMAGE
            t.startsWith("video/") -> FileCategory.VIDEO
            t.startsWith("audio/") -> FileCategory.AUDIO
            t == "application/pdf" -> FileCategory.PDF
            else -> FileCategory.ALL
        }
    }

    private fun deliver(selected: List<VaultEntry>) {
        val files = selected.mapNotNull { FileVault.fileFor(this, it.relativePath) }.filter { it.isFile }
        if (files.isEmpty()) {
            setResult(RESULT_CANCELED)
            finish()
            return
        }
        val uris = files.map { FileVault.contentUri(this, it) }
        val result = Intent().addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        if (uris.size == 1) {
            result.data = uris[0]
        } else {
            val clip = ClipData.newRawUri("LAN P2P", uris[0])
            for (i in 1 until uris.size) clip.addItem(ClipData.Item(uris[i]))
            result.clipData = clip
        }
        setResult(RESULT_OK, result)
        finish()
    }
}

@Composable
private fun ExternalVaultPickerScreen(
    context: ComponentActivity,
    allItems: List<VaultEntry>,
    allowMultiple: Boolean,
    initialCategory: FileCategory,
    onCancel: () -> Unit,
    onConfirm: (List<VaultEntry>) -> Unit
) {
    val colors = MaterialTheme.colorScheme
    var query by remember { mutableStateOf("") }
    var category by remember { mutableStateOf(initialCategory) }
    var sort by remember { mutableStateOf(VaultSort.NEWEST) }
    var folderPath by remember { mutableStateOf<List<String>>(emptyList()) }
    var selected by remember { mutableStateOf<Set<String>>(emptySet()) }

    val entries = remember(allItems, folderPath, query, category, sort) {
        FileVault.entries(allItems, folderPath, query, category, sort)
    }
    val chosen = remember(allItems, selected) {
        allItems.filter { !it.isDirectory && it.relativePath in selected }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.background)
            .windowInsetsPadding(WindowInsets.safeDrawing)
    ) {
        // Header bar
        Row(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            TextButton(onClick = onCancel) {
                Text(L10n.t("取消", "Cancel"), color = colors.primary)
            }
            Text(
                L10n.t("从局域互传选择", "Pick from LAN P2P"),
                modifier = Modifier.weight(1f),
                fontSize = 17.sp,
                fontWeight = FontWeight.SemiBold,
                color = colors.onBackground
            )
            SortPillMenu(sort = sort, onSelect = { sort = it })
        }

        Column(
            modifier = Modifier
                .weight(1f)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            VaultSearchBar(
                value = query,
                onValueChange = { query = it },
                placeholder = L10n.t("搜索文件名、文件夹或来源设备…", "Search files, folders, sender…"),
                modifier = Modifier.fillMaxWidth()
            )

            Row(
                modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(7.dp)
            ) {
                FileCategory.entries.forEach { cat ->
                    TonalFilterChip(
                        label = cat.label(),
                        selected = category == cat,
                        onClick = { category = cat }
                    )
                }
            }

            if (query.isBlank() && folderPath.isNotEmpty()) {
                Row(
                    modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(3.dp)
                ) {
                    Text(
                        L10n.t("全部文件", "All Files"),
                        fontSize = 12.5.sp,
                        color = colors.primary,
                        fontWeight = FontWeight.Medium,
                        modifier = Modifier.clickable { folderPath = emptyList() }
                    )
                    folderPath.forEachIndexed { idx, seg ->
                        ChevronRightIcon(colors.onSurfaceVariant, Modifier.size(12.dp))
                        val isLast = idx == folderPath.lastIndex
                        Text(
                            seg,
                            fontSize = 12.5.sp,
                            color = if (isLast) colors.onSurface else colors.primary,
                            fontWeight = if (isLast) FontWeight.SemiBold else FontWeight.Medium,
                            modifier = if (isLast) Modifier else Modifier.clickable { folderPath = folderPath.take(idx + 1) }
                        )
                    }
                }
            }

            Surface(
                modifier = Modifier.fillMaxWidth(),
                color = colors.surface,
                shape = CardCorner,
                border = BorderStroke(0.5.dp, colors.outlineVariant)
            ) {
                if (entries.isEmpty()) {
                    Text(
                        L10n.t("没有找到匹配的文件", "No matching files"),
                        modifier = Modifier.fillMaxWidth().padding(24.dp),
                        color = colors.onSurfaceVariant,
                        fontSize = 13.sp
                    )
                } else {
                    Column {
                        entries.forEachIndexed { idx, item ->
                            if (idx > 0) {
                                HorizontalDivider(
                                    modifier = Modifier.padding(start = 58.dp),
                                    thickness = 0.5.dp,
                                    color = colors.outlineVariant
                                )
                            }
                            val checked = item.relativePath in selected
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable {
                                        if (item.isDirectory) {
                                            query = ""
                                            folderPath = item.pathComponents
                                        } else if (!allowMultiple) {
                                            onConfirm(listOf(item))
                                        } else {
                                            selected = if (checked) selected - item.relativePath else selected + item.relativePath
                                        }
                                    }
                                    .padding(horizontal = 12.dp, vertical = 10.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp)
                            ) {
                                if (!item.isDirectory && allowMultiple) {
                                    Box(
                                        modifier = Modifier
                                            .size(22.dp)
                                            .clip(CircleShape)
                                            .background(if (checked) colors.primary else colors.surfaceVariant),
                                        contentAlignment = Alignment.Center
                                    ) {
                                        if (checked) {
                                            CheckIcon(Color.White, Modifier.size(13.dp))
                                        }
                                    }
                                }
                                if (item.isDirectory) {
                                    CategoryBadge(FileCategory.FOLDER, Modifier.size(40.dp), cornerRadius = 10.dp)
                                } else {
                                    VaultThumbnail(item.relativePath, item.category, size = 40.dp, cornerRadius = 10.dp)
                                }
                                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                    Text(
                                        item.name,
                                        fontSize = 13.5.sp,
                                        fontWeight = FontWeight.Medium,
                                        color = colors.onSurface,
                                        maxLines = 1,
                                        overflow = TextOverflow.MiddleEllipsis
                                    )
                                    val sizeStr = Formatter.formatShortFileSize(context, item.size)
                                    val meta = if (item.isDirectory) {
                                        "${FileVault.childCount(allItems, item)} " + L10n.t("项", "items") + " · $sizeStr"
                                    } else {
                                        buildList {
                                            add(sizeStr)
                                            if (item.sender.isNotBlank()) add(item.sender)
                                            if (query.isNotBlank() && item.parentComponents.isNotEmpty()) {
                                                add(item.parentComponents.joinToString("/"))
                                            }
                                        }.joinToString(" · ")
                                    }
                                    Text(meta, fontSize = 11.5.sp, color = colors.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                }
                                if (item.isDirectory) {
                                    ChevronRightIcon(colors.onSurfaceVariant.copy(alpha = 0.6f), Modifier.size(15.dp))
                                }
                            }
                        }
                    }
                }
            }
            Spacer(Modifier.size(12.dp))
        }

        if (allowMultiple) {
            HorizontalDivider(thickness = 0.5.dp, color = colors.outlineVariant)
            Row(
                modifier = Modifier.fillMaxWidth().background(colors.surface).padding(horizontal = 16.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween
            ) {
                Text(
                    if (chosen.isEmpty()) L10n.t("轻点文件可多选", "Tap files to select")
                    else L10n.t("已选 ${chosen.size} 项", "${chosen.size} selected"),
                    fontSize = 13.sp,
                    color = colors.onSurfaceVariant
                )
                Button(
                    enabled = chosen.isNotEmpty(),
                    onClick = { onConfirm(chosen) }
                ) {
                    Text(L10n.t("确定", "Select"))
                }
            }
        }
    }
}
