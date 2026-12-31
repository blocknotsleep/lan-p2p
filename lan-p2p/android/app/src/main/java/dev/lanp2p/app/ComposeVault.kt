package dev.lanp2p.app

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.text.format.Formatter
import android.util.LruCache
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.AlertDialog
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
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/* -------- Crisp Vector Icon Primitives (Google Drive × iCloud Drive) -------- */

@Composable
internal fun ChevronRightIcon(tint: Color, modifier: Modifier = Modifier.size(16.dp)) {
    Canvas(modifier) {
        val s = size.width / 24f
        drawPath(
            Path().apply { moveTo(9f * s, 6f * s); lineTo(15f * s, 12f * s); lineTo(9f * s, 18f * s) },
            tint,
            style = Stroke(width = 2.1f * s, cap = StrokeCap.Round, join = StrokeJoin.Round)
        )
    }
}

@Composable
internal fun ChevronLeftIcon(tint: Color, modifier: Modifier = Modifier.size(16.dp)) {
    Canvas(modifier) {
        val s = size.width / 24f
        drawPath(
            Path().apply { moveTo(15f * s, 6f * s); lineTo(9f * s, 12f * s); lineTo(15f * s, 18f * s) },
            tint,
            style = Stroke(width = 2.2f * s, cap = StrokeCap.Round, join = StrokeJoin.Round)
        )
    }
}

@Composable
internal fun ChevronDownIcon(tint: Color, rotatedUp: Boolean = false, modifier: Modifier = Modifier.size(14.dp)) {
    Canvas(modifier) {
        val s = size.width / 24f
        val path = Path().apply {
            if (rotatedUp) {
                moveTo(6f * s, 15f * s); lineTo(12f * s, 9f * s); lineTo(18f * s, 15f * s)
            } else {
                moveTo(6f * s, 9f * s); lineTo(12f * s, 15f * s); lineTo(18f * s, 9f * s)
            }
        }
        drawPath(path, tint, style = Stroke(width = 2.2f * s, cap = StrokeCap.Round, join = StrokeJoin.Round))
    }
}

@Composable
internal fun CheckIcon(tint: Color, modifier: Modifier = Modifier.size(13.dp)) {
    Canvas(modifier) {
        val s = size.width / 24f
        drawPath(
            Path().apply { moveTo(5f * s, 12.5f * s); lineTo(10f * s, 17.5f * s); lineTo(19f * s, 7f * s) },
            tint,
            style = Stroke(width = 2.5f * s, cap = StrokeCap.Round, join = StrokeJoin.Round)
        )
    }
}

@Composable
internal fun SliderTuneIcon(tint: Color, modifier: Modifier = Modifier.size(15.dp)) {
    Canvas(modifier) {
        val s = size.width / 24f
        val sw = 1.9f * s
        drawLine(tint, Offset(4f * s, 7f * s), Offset(20f * s, 7f * s), sw, StrokeCap.Round)
        drawLine(tint, Offset(4f * s, 12f * s), Offset(20f * s, 12f * s), sw, StrokeCap.Round)
        drawLine(tint, Offset(4f * s, 17f * s), Offset(20f * s, 17f * s), sw, StrokeCap.Round)
        drawCircle(tint, 2.2f * s, Offset(9f * s, 7f * s))
        drawCircle(tint, 2.2f * s, Offset(16f * s, 12f * s))
        drawCircle(tint, 2.2f * s, Offset(11f * s, 17f * s))
    }
}

@Composable
internal fun ViewToggleIcon(isGrid: Boolean, tint: Color, modifier: Modifier = Modifier.size(17.dp)) {
    Canvas(modifier) {
        val s = size.width / 24f
        val st = Stroke(width = 1.9f * s, cap = StrokeCap.Round, join = StrokeJoin.Round)
        if (isGrid) {
            // Switch to list icon
            listOf(7f, 12f, 17f).forEach { y ->
                drawCircle(tint, 1.15f * s, Offset(5.2f * s, y * s))
                drawLine(tint, Offset(9.5f * s, y * s), Offset(19.5f * s, y * s), 1.9f * s, StrokeCap.Round)
            }
        } else {
            // Switch to grid icon
            drawRoundRect(tint, Offset(4f * s, 4f * s), Size(6.8f * s, 6.8f * s), CornerRadius(1.6f * s), style = st)
            drawRoundRect(tint, Offset(13.2f * s, 4f * s), Size(6.8f * s, 6.8f * s), CornerRadius(1.6f * s), style = st)
            drawRoundRect(tint, Offset(4f * s, 13.2f * s), Size(6.8f * s, 6.8f * s), CornerRadius(1.6f * s), style = st)
            drawRoundRect(tint, Offset(13.2f * s, 13.2f * s), Size(6.8f * s, 6.8f * s), CornerRadius(1.6f * s), style = st)
        }
    }
}

@Composable
internal fun MenuItemIcon(kind: String, tint: Color, modifier: Modifier = Modifier.size(16.dp)) {
    Canvas(modifier) {
        val s = size.width / 24f
        val st = Stroke(width = 1.9f * s, cap = StrokeCap.Round, join = StrokeJoin.Round)
        when (kind) {
            "preview" -> {
                drawPath(Path().apply {
                    moveTo(14f * s, 4f * s); lineTo(20f * s, 4f * s); lineTo(20f * s, 10f * s)
                }, tint, style = st)
                drawLine(tint, Offset(10.5f * s, 13.5f * s), Offset(19.5f * s, 4.5f * s), 1.9f * s, StrokeCap.Round)
                drawPath(Path().apply {
                    moveTo(11f * s, 6f * s); lineTo(6f * s, 6f * s)
                    cubicTo(4.8f * s, 6f * s, 4f * s, 6.8f * s, 4f * s, 8f * s)
                    lineTo(4f * s, 18f * s)
                    cubicTo(4f * s, 19.2f * s, 4.8f * s, 20f * s, 6f * s, 20f * s)
                    lineTo(16f * s, 20f * s)
                    cubicTo(17.2f * s, 20f * s, 18f * s, 19.2f * s, 18f * s, 18f * s)
                    lineTo(18f * s, 13f * s)
                }, tint, style = st)
            }
            "export" -> {
                drawLine(tint, Offset(12f * s, 4f * s), Offset(12f * s, 15f * s), 1.9f * s, StrokeCap.Round)
                drawPath(Path().apply { moveTo(8f * s, 11f * s); lineTo(12f * s, 15f * s); lineTo(16f * s, 11f * s) }, tint, style = st)
                drawPath(Path().apply {
                    moveTo(4f * s, 16f * s); lineTo(4f * s, 19.5f * s); lineTo(20f * s, 19.5f * s); lineTo(20f * s, 16f * s)
                }, tint, style = st)
            }
            "rename" -> {
                drawPath(Path().apply {
                    moveTo(4f * s, 20f * s); lineTo(8.5f * s, 19f * s); lineTo(19f * s, 8.5f * s)
                    lineTo(15.5f * s, 5f * s); lineTo(5f * s, 15.5f * s); close()
                }, tint, style = st)
            }
            "delete" -> {
                drawLine(tint, Offset(4f * s, 7f * s), Offset(20f * s, 7f * s), 1.9f * s, StrokeCap.Round)
                drawPath(Path().apply {
                    moveTo(6.5f * s, 7f * s); lineTo(7.5f * s, 20f * s); lineTo(16.5f * s, 20f * s); lineTo(17.5f * s, 7f * s)
                }, tint, style = st)
                drawPath(Path().apply { moveTo(9.5f * s, 7f * s); lineTo(9.5f * s, 4.5f * s); lineTo(14.5f * s, 4.5f * s); lineTo(14.5f * s, 7f * s) }, tint, style = st)
            }
        }
    }
}

@Composable
internal fun CategoryVectorIcon(category: FileCategory, tint: Color, modifier: Modifier = Modifier.size(20.dp)) {
    Canvas(modifier) {
        val s = size.width / 24f
        val st = Stroke(width = 1.9f * s, cap = StrokeCap.Round, join = StrokeJoin.Round)
        when (category) {
            FileCategory.FOLDER, FileCategory.ALL -> {
                // Classic filled rounded iCloud Drive folder silhouette
                val body = Path().apply {
                    moveTo(2.5f * s, 7.5f * s)
                    cubicTo(2.5f * s, 5.8f * s, 3.8f * s, 4.8f * s, 5.4f * s, 4.8f * s)
                    lineTo(9.2f * s, 4.8f * s)
                    lineTo(11.3f * s, 7.2f * s)
                    lineTo(18.8f * s, 7.2f * s)
                    cubicTo(20.3f * s, 7.2f * s, 21.5f * s, 8.4f * s, 21.5f * s, 9.9f * s)
                    lineTo(21.5f * s, 17.5f * s)
                    cubicTo(21.5f * s, 19f * s, 20.3f * s, 20f * s, 18.8f * s, 20f * s)
                    lineTo(5.2f * s, 20f * s)
                    cubicTo(3.7f * s, 20f * s, 2.5f * s, 18.8f * s, 2.5f * s, 17.3f * s)
                    close()
                }
                drawPath(body, tint)
                drawLine(Color.White.copy(alpha = 0.28f), Offset(4.5f * s, 9.2f * s), Offset(19.5f * s, 9.2f * s), 1.1f * s, StrokeCap.Round)
            }
            FileCategory.IMAGE -> {
                drawRoundRect(tint, Offset(3f * s, 4.5f * s), Size(18f * s, 15f * s), CornerRadius(3f * s), style = st)
                drawCircle(tint, 1.8f * s, Offset(8.5f * s, 9.8f * s))
                drawPath(Path().apply {
                    moveTo(3.5f * s, 16.5f * s); lineTo(9f * s, 11.8f * s); lineTo(13.5f * s, 15.6f * s)
                    lineTo(16.8f * s, 13f * s); lineTo(20.5f * s, 16.5f * s)
                }, tint, style = st)
            }
            FileCategory.VIDEO -> {
                drawRoundRect(tint, Offset(3f * s, 5f * s), Size(18f * s, 14f * s), CornerRadius(3f * s), style = st)
                drawPath(Path().apply {
                    moveTo(10f * s, 8.8f * s); lineTo(16f * s, 12f * s); lineTo(10f * s, 15.2f * s); close()
                }, tint)
            }
            FileCategory.AUDIO -> {
                val heights = listOf(4f, 10f, 14f, 8f, 12f, 5f)
                val xs = listOf(4.5f, 7.5f, 10.5f, 13.5f, 16.5f, 19.5f)
                xs.zip(heights).forEach { (x, h) ->
                    drawLine(tint, Offset(x * s, (12f - h / 2f) * s), Offset(x * s, (12f + h / 2f) * s), 2.1f * s, StrokeCap.Round)
                }
            }
            FileCategory.PDF -> {
                drawPath(Path().apply {
                    moveTo(6f * s, 3f * s); lineTo(14.5f * s, 3f * s); lineTo(19f * s, 7.5f * s)
                    lineTo(19f * s, 21f * s); lineTo(6f * s, 21f * s); close()
                    moveTo(14.5f * s, 3f * s); lineTo(14.5f * s, 7.5f * s); lineTo(19f * s, 7.5f * s)
                }, tint, style = st)
                drawRoundRect(tint, Offset(8f * s, 12.2f * s), Size(8f * s, 4.6f * s), CornerRadius(1.2f * s))
            }
            FileCategory.DOCUMENT -> {
                drawPath(Path().apply {
                    moveTo(6f * s, 3f * s); lineTo(14.5f * s, 3f * s); lineTo(19f * s, 7.5f * s)
                    lineTo(19f * s, 21f * s); lineTo(6f * s, 21f * s); close()
                }, tint, style = st)
                drawLine(tint, Offset(9f * s, 11.5f * s), Offset(16f * s, 11.5f * s), 1.8f * s, StrokeCap.Round)
                drawLine(tint, Offset(9f * s, 15.2f * s), Offset(16f * s, 15.2f * s), 1.8f * s, StrokeCap.Round)
                drawLine(tint, Offset(9f * s, 18.2f * s), Offset(13.2f * s, 18.2f * s), 1.8f * s, StrokeCap.Round)
            }
            FileCategory.SPREADSHEET -> {
                drawRoundRect(tint, Offset(3.5f * s, 4f * s), Size(17f * s, 16f * s), CornerRadius(2.6f * s), style = st)
                drawLine(tint, Offset(3.5f * s, 9.5f * s), Offset(20.5f * s, 9.5f * s), 1.6f * s)
                drawLine(tint, Offset(3.5f * s, 14.8f * s), Offset(20.5f * s, 14.8f * s), 1.6f * s)
                drawLine(tint, Offset(10f * s, 4f * s), Offset(10f * s, 20f * s), 1.6f * s)
            }
            FileCategory.PRESENTATION -> {
                drawRoundRect(tint, Offset(3f * s, 4.5f * s), Size(18f * s, 12f * s), CornerRadius(2.4f * s), style = st)
                drawLine(tint, Offset(12f * s, 16.5f * s), Offset(12f * s, 20f * s), 1.8f * s, StrokeCap.Round)
                drawLine(tint, Offset(8f * s, 20f * s), Offset(16f * s, 20f * s), 1.8f * s, StrokeCap.Round)
                drawPath(Path().apply { moveTo(7.5f * s, 12.2f * s); lineTo(10.5f * s, 9.5f * s); lineTo(13.2f * s, 11.4f * s); lineTo(16.5f * s, 8.2f * s) }, tint, style = st)
            }
            FileCategory.CODE -> {
                drawPath(Path().apply { moveTo(8.5f * s, 7.5f * s); lineTo(4f * s, 12f * s); lineTo(8.5f * s, 16.5f * s) }, tint, style = st)
                drawPath(Path().apply { moveTo(15.5f * s, 7.5f * s); lineTo(20f * s, 12f * s); lineTo(15.5f * s, 16.5f * s) }, tint, style = st)
                drawLine(tint, Offset(13.2f * s, 6f * s), Offset(10.8f * s, 18f * s), 1.8f * s, StrokeCap.Round)
            }
            FileCategory.ARCHIVE -> {
                drawRoundRect(tint, Offset(3.5f * s, 4.5f * s), Size(17f * s, 4.4f * s), CornerRadius(1.5f * s), style = st)
                drawRoundRect(tint, Offset(5f * s, 8.9f * s), Size(14f * s, 10.6f * s), CornerRadius(1.8f * s), style = st)
                drawLine(tint, Offset(9.5f * s, 13.4f * s), Offset(14.5f * s, 13.4f * s), 2f * s, StrokeCap.Round)
            }
            FileCategory.OTHER -> {
                drawPath(Path().apply {
                    moveTo(6f * s, 3f * s); lineTo(14.5f * s, 3f * s); lineTo(19f * s, 7.5f * s)
                    lineTo(19f * s, 21f * s); lineTo(6f * s, 21f * s); close()
                    moveTo(14.5f * s, 3f * s); lineTo(14.5f * s, 7.5f * s); lineTo(19f * s, 7.5f * s)
                }, tint, style = st)
            }
        }
    }
}

/* -------- Async Local Image Thumbnail Cache -------- */

private object VaultThumbCache {
    private val cache = object : LruCache<String, Bitmap>(48) {}

    fun get(key: String): Bitmap? = cache.get(key)

    fun load(filePath: String, maxDim: Int = 280): Bitmap? {
        cache.get(filePath)?.let { return it }
        return runCatching {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(filePath, bounds)
            if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
            var sample = 1
            while (bounds.outWidth / sample > maxDim * 2 || bounds.outHeight / sample > maxDim * 2) {
                sample *= 2
            }
            val opts = BitmapFactory.Options().apply { inSampleSize = sample }
            BitmapFactory.decodeFile(filePath, opts)?.also { cache.put(filePath, it) }
        }.getOrNull()
    }
}

@Composable
internal fun VaultThumbnail(
    relativePath: String,
    category: FileCategory,
    size: Dp = 42.dp,
    cornerRadius: Dp = 10.dp,
    modifier: Modifier = Modifier
) {
    val context = LocalContext.current
    val bmp by produceState<Bitmap?>(initialValue = null, relativePath, category) {
        if (category == FileCategory.IMAGE) {
            value = withContext(Dispatchers.IO) {
                val f = FileVault.fileFor(context, relativePath) ?: return@withContext null
                if (!f.isFile) null else VaultThumbCache.load(f.path, 240)
            }
        }
    }
    if (bmp != null) {
        Image(
            bitmap = bmp!!.asImageBitmap(),
            contentDescription = null,
            contentScale = ContentScale.Crop,
            modifier = modifier.size(size).clip(RoundedCornerShape(cornerRadius))
        )
    } else {
        CategoryBadge(category, modifier = modifier.size(size), cornerRadius = cornerRadius)
    }
}

@Composable
internal fun CategoryBadge(
    category: FileCategory,
    modifier: Modifier = Modifier.size(40.dp),
    cornerRadius: Dp = 10.dp
) {
    val tint = if (category == FileCategory.FOLDER) MaterialTheme.colorScheme.primary else Color(category.tintHex)
    Box(
        modifier = modifier
            .clip(RoundedCornerShape(cornerRadius))
            .background(if (category == FileCategory.FOLDER) tint.copy(alpha = 0.12f) else tint.copy(alpha = 0.11f)),
        contentAlignment = Alignment.Center
    ) {
        CategoryVectorIcon(category, tint, Modifier.size(20.dp))
    }
}

/* -------- Google Drive Pill Search Bar & Tonal Controls -------- */

@Composable
internal fun VaultSearchBar(
    value: String,
    onValueChange: (String) -> Unit,
    placeholder: String,
    modifier: Modifier = Modifier
) {
    val colors = MaterialTheme.colorScheme
    Row(
        modifier = modifier
            .height(44.dp)
            .clip(CircleShape)
            .background(colors.surfaceVariant)
            .padding(horizontal = 15.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        Canvas(Modifier.size(16.dp)) {
            val s = size.width / 24f
            drawCircle(
                color = colors.onSurfaceVariant,
                radius = 7f * s,
                center = Offset(10.5f * s, 10.5f * s),
                style = Stroke(width = 2.1f * s)
            )
            drawLine(
                color = colors.onSurfaceVariant,
                start = Offset(15.8f * s, 15.8f * s),
                end = Offset(20.5f * s, 20.5f * s),
                strokeWidth = 2.1f * s,
                cap = StrokeCap.Round
            )
        }
        Box(modifier = Modifier.weight(1f), contentAlignment = Alignment.CenterStart) {
            if (value.isEmpty()) {
                Text(
                    placeholder,
                    fontSize = 14.sp,
                    color = colors.onSurfaceVariant.copy(alpha = 0.78f),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }
            BasicTextField(
                value = value,
                onValueChange = onValueChange,
                singleLine = true,
                textStyle = TextStyle(color = colors.onSurface, fontSize = 14.sp),
                cursorBrush = SolidColor(colors.primary),
                modifier = Modifier.fillMaxWidth()
            )
        }
        if (value.isNotEmpty()) {
            Box(
                modifier = Modifier
                    .size(22.dp)
                    .clip(CircleShape)
                    .background(colors.outlineVariant)
                    .clickable { onValueChange("") },
                contentAlignment = Alignment.Center
            ) {
                Canvas(Modifier.size(8.dp)) {
                    drawLine(colors.onSurfaceVariant, Offset.Zero, Offset(size.width, size.height), 1.7.dp.toPx(), StrokeCap.Round)
                    drawLine(colors.onSurfaceVariant, Offset(size.width, 0f), Offset(0f, size.height), 1.7.dp.toPx(), StrokeCap.Round)
                }
            }
        }
    }
}

@Composable
internal fun SortPillMenu(sort: VaultSort, onSelect: (VaultSort) -> Unit) {
    val colors = MaterialTheme.colorScheme
    var expanded by remember { mutableStateOf(false) }
    Box {
        Row(
            modifier = Modifier
                .clip(CircleShape)
                .clickable { expanded = true }
                .padding(horizontal = 10.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp)
        ) {
            Text(
                sort.label(),
                fontSize = 12.5.sp,
                fontWeight = FontWeight.SemiBold,
                color = colors.onSurface
            )
            ChevronDownIcon(colors.onSurfaceVariant, modifier = Modifier.size(13.dp))
        }
        DropdownMenu(
            expanded = expanded,
            onDismissRequest = { expanded = false },
            shape = RoundedCornerShape(14.dp),
            containerColor = colors.surface,
            tonalElevation = 0.dp,
            shadowElevation = 10.dp,
            border = BorderStroke(0.5.dp, colors.outlineVariant)
        ) {
            VaultSort.entries.forEach { s ->
                val selected = s == sort
                DropdownMenuItem(
                    text = {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween
                        ) {
                            Text(
                                s.label(),
                                fontSize = 14.sp,
                                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                                color = if (selected) colors.primary else colors.onSurface
                            )
                            if (selected) {
                                Spacer(Modifier.width(12.dp))
                                CheckIcon(colors.primary)
                            }
                        }
                    },
                    onClick = { onSelect(s); expanded = false }
                )
            }
        }
    }
}

@Composable
internal fun MoreDotsButton(onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Box(
        modifier = Modifier
            .size(32.dp)
            .clip(CircleShape)
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center
    ) {
        Canvas(Modifier.size(16.dp)) {
            val r = 1.6.dp.toPx()
            val cy = size.height / 2f
            drawCircle(colors.onSurfaceVariant, r, Offset(size.width * 0.2f, cy))
            drawCircle(colors.onSurfaceVariant, r, Offset(size.width * 0.5f, cy))
            drawCircle(colors.onSurfaceVariant, r, Offset(size.width * 0.8f, cy))
        }
    }
}

@Composable
internal fun TonalFilterChip(
    label: String,
    selected: Boolean,
    onClick: () -> Unit
) {
    val colors = MaterialTheme.colorScheme
    Surface(
        onClick = onClick,
        shape = CircleShape,
        color = if (selected) colors.primaryContainer else colors.surface,
        border = if (selected) null else BorderStroke(0.75.dp, colors.outlineVariant)
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 12.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp)
        ) {
            if (selected) {
                CheckIcon(colors.onPrimaryContainer, Modifier.size(11.dp))
            }
            Text(
                label,
                fontSize = 12.5.sp,
                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                color = if (selected) colors.onPrimaryContainer else colors.onSurfaceVariant
            )
        }
    }
}

/* -------- Vault Screen (Google Drive × iCloud Drive) -------- */

@Composable
internal fun VaultScreen(
    state: UiState,
    sort: VaultSort = VaultSort.NEWEST,
    isGrid: Boolean = false,
    query: String = "",
    onQueryChange: (String) -> Unit = {},
    onAction: (Act) -> Unit
) {
    val colors = MaterialTheme.colorScheme
    val context = LocalContext.current
    var category by remember { mutableStateOf(FileCategory.ALL) }
    var folderPath by remember { mutableStateOf<List<String>>(emptyList()) }
    var renaming by remember { mutableStateOf<VaultEntry?>(null) }
    var renameBase by remember { mutableStateOf("") }
    var renameExt by remember { mutableStateOf("") }
    var menuFor by remember { mutableStateOf<String?>(null) }

    val entries = remember(state.vault, folderPath, query, category, sort) {
        FileVault.entries(state.vault, folderPath, query, category, sort)
    }

    Column(Modifier.fillMaxWidth()) {
        // Crisp hairline category filter strip (search lives in VaultTopBar)
        Row(
            modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(top = 4.dp),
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

        // Breadcrumbs only when inside a subfolder
        if (query.isBlank() && folderPath.isNotEmpty()) {
            Row(
                modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState())
                    .padding(horizontal = 16.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(3.dp)
            ) {
                Text(
                    L10n.t("文件库", "Vault"),
                    fontSize = 12.5.sp,
                    color = colors.primary,
                    fontWeight = FontWeight.Medium,
                    modifier = Modifier.clickable { folderPath = emptyList() }.padding(vertical = 2.dp)
                )
                folderPath.forEachIndexed { idx, seg ->
                    ChevronRightIcon(colors.onSurfaceVariant, Modifier.size(12.dp))
                    val isLast = idx == folderPath.lastIndex
                    Text(
                        seg,
                        fontSize = 12.5.sp,
                        fontWeight = if (isLast) FontWeight.SemiBold else FontWeight.Medium,
                        color = if (isLast) colors.onSurface else colors.primary,
                        modifier = if (isLast) Modifier else Modifier.clickable { folderPath = folderPath.take(idx + 1) }
                    )
                }
            }
        } else {
            Spacer(Modifier.height(10.dp))
        }

        HorizontalDivider(thickness = 0.5.dp, color = colors.outlineVariant)

        // Empty state / Grid / Edge-to-edge List
        if (entries.isEmpty()) {
            VaultEmptyState(
                title = if (query.isBlank() && category == FileCategory.ALL) L10n.t("暂无文件", "No files")
                else L10n.t("无匹配文件", "No matching files")
            )
        } else if (isGrid) {
            // 2-Column Google Drive × iCloud Drive Grid
            val folders = entries.filter { it.isDirectory }
            val files = entries.filter { !it.isDirectory }
            Column(
                Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 14.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                if (folders.isNotEmpty()) {
                    folders.chunked(2).forEach { pair ->
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            pair.forEach { folder ->
                                VaultFolderGridCard(
                                    item = folder,
                                    count = FileVault.childCount(state.vault, folder),
                                    modifier = Modifier.weight(1f),
                                    onOpen = { onQueryChange(""); folderPath = folder.pathComponents }
                                )
                            }
                            if (pair.size == 1) Spacer(Modifier.weight(1f))
                        }
                    }
                }
                if (files.isNotEmpty()) {
                    files.chunked(2).forEach { pair ->
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            pair.forEach { item ->
                                VaultFileGridCard(
                                    item = item,
                                    sizeStr = Formatter.formatShortFileSize(context, item.size),
                                    menuExpanded = menuFor == item.relativePath,
                                    onMenuOpen = { menuFor = item.relativePath },
                                    onMenuDismiss = { menuFor = null },
                                    onPreview = { onAction(Act.VaultPreview(item.relativePath, item.name)) },
                                    onExport = { menuFor = null; onAction(Act.VaultExport(item.relativePath, item.name)) },
                                    onRename = {
                                        menuFor = null
                                        val parts = FileVault.splitExtension(item.name)
                                        renameBase = parts.first
                                        renameExt = parts.second
                                        renaming = item
                                    },
                                    onDelete = { menuFor = null; onAction(Act.VaultDelete(item.relativePath)) },
                                    modifier = Modifier.weight(1f)
                                )
                            }
                            if (pair.size == 1) Spacer(Modifier.weight(1f))
                        }
                    }
                }
            }
        } else {
            // Edge-to-edge Google Drive / Apple Files list (no floating outer box)
            Column(Modifier.fillMaxWidth()) {
                entries.forEachIndexed { idx, item ->
                    if (idx > 0) {
                        HorizontalDivider(
                            modifier = Modifier.padding(start = 68.dp),
                            thickness = 0.5.dp,
                            color = colors.outlineVariant
                        )
                    }
                    val sizeStr = Formatter.formatShortFileSize(context, item.size)
                    val meta = if (item.isDirectory) {
                        "${FileVault.childCount(state.vault, item)} " + L10n.t("项", "items") + " · $sizeStr"
                    } else {
                        buildList {
                            add(sizeStr)
                            if (item.sender.isNotBlank()) add(item.sender)
                            if (query.isNotBlank() && item.parentComponents.isNotEmpty()) {
                                add(item.parentComponents.joinToString("/"))
                            }
                        }.joinToString(" · ")
                    }
                    Row(
                        modifier = Modifier.fillMaxWidth()
                            .clickable {
                                if (item.isDirectory) {
                                    onQueryChange("")
                                    folderPath = item.pathComponents
                                } else {
                                    onAction(Act.VaultPreview(item.relativePath, item.name))
                                }
                            }
                            .padding(start = 16.dp, end = 8.dp, top = 12.dp, bottom = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp)
                    ) {
                        if (item.isDirectory) {
                            Box(Modifier.size(40.dp), contentAlignment = Alignment.Center) {
                                CategoryVectorIcon(FileCategory.FOLDER, Color(0xFF389EFA), Modifier.size(32.dp))
                            }
                        } else {
                            VaultThumbnail(item.relativePath, item.category, size = 40.dp, cornerRadius = 8.dp)
                        }
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(
                                item.name,
                                fontSize = 15.sp,
                                fontWeight = FontWeight.Normal,
                                color = colors.onSurface,
                                maxLines = 1,
                                overflow = TextOverflow.MiddleEllipsis
                            )
                            Text(
                                meta,
                                fontSize = 12.sp,
                                color = colors.onSurfaceVariant,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                        }
                        if (item.isDirectory) {
                            Box(Modifier.padding(end = 10.dp)) {
                                ChevronRightIcon(colors.onSurfaceVariant.copy(alpha = 0.5f), Modifier.size(15.dp))
                            }
                        } else {
                            Box {
                                MoreDotsButton { menuFor = item.relativePath }
                                VaultFileContextMenu(
                                    expanded = menuFor == item.relativePath,
                                    onDismiss = { menuFor = null },
                                    onPreview = { menuFor = null; onAction(Act.VaultPreview(item.relativePath, item.name)) },
                                    onExport = { menuFor = null; onAction(Act.VaultExport(item.relativePath, item.name)) },
                                    onRename = {
                                        menuFor = null
                                        val parts = FileVault.splitExtension(item.name)
                                        renameBase = parts.first
                                        renameExt = parts.second
                                        renaming = item
                                    },
                                    onDelete = { menuFor = null; onAction(Act.VaultDelete(item.relativePath)) }
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    renaming?.let { item ->
        val valid = renameBase.trim().isNotEmpty() && FileVault.validComponent(renameBase.trim() + renameExt)
        AlertDialog(
            onDismissRequest = { renaming = null },
            containerColor = colors.surface,
            title = { Text(L10n.t("重命名", "Rename")) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    OutlinedTextField(
                        value = renameBase,
                        onValueChange = { renameBase = it },
                        singleLine = true,
                        suffix = if (renameExt.isNotEmpty()) { { Text(renameExt) } } else null,
                        isError = !valid
                    )
                    if (!valid) {
                        Text(
                            L10n.t("名称不合法，请勿包含路径符号或以句点开头", "Invalid name"),
                            color = WarningRed, fontSize = 11.5.sp
                        )
                    }
                }
            },
            confirmButton = {
                Button(enabled = valid, onClick = {
                    onAction(Act.VaultRename(item.relativePath, renameBase.trim() + renameExt))
                    renaming = null
                }) { Text(L10n.t("保存", "Save")) }
            },
            dismissButton = {
                TextButton(onClick = { renaming = null }) { Text(L10n.t("取消", "Cancel")) }
            }
        )
    }
}

@Composable
private fun VaultFolderGridCard(
    item: VaultEntry,
    count: Int,
    modifier: Modifier = Modifier,
    onOpen: () -> Unit
) {
    val colors = MaterialTheme.colorScheme
    Surface(
        onClick = onOpen,
        modifier = modifier,
        shape = RoundedCornerShape(14.dp),
        color = colors.surface,
        border = BorderStroke(0.5.dp, colors.outlineVariant)
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 12.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            CategoryVectorIcon(FileCategory.FOLDER, colors.primary, Modifier.size(22.dp))
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                Text(
                    item.name,
                    fontSize = 13.5.sp,
                    fontWeight = FontWeight.Medium,
                    color = colors.onSurface,
                    maxLines = 1,
                    overflow = TextOverflow.MiddleEllipsis
                )
                Text(
                    "$count " + L10n.t("项", "items"),
                    fontSize = 11.sp,
                    color = colors.onSurfaceVariant
                )
            }
        }
    }
}

@Composable
private fun VaultFileGridCard(
    item: VaultEntry,
    sizeStr: String,
    menuExpanded: Boolean,
    onMenuOpen: () -> Unit,
    onMenuDismiss: () -> Unit,
    onPreview: () -> Unit,
    onExport: () -> Unit,
    onRename: () -> Unit,
    onDelete: () -> Unit,
    modifier: Modifier = Modifier
) {
    val colors = MaterialTheme.colorScheme
    val context = LocalContext.current
    val bmp by produceState<Bitmap?>(initialValue = null, item.relativePath, item.category) {
        if (item.category == FileCategory.IMAGE) {
            value = withContext(Dispatchers.IO) {
                val f = FileVault.fileFor(context, item.relativePath) ?: return@withContext null
                if (!f.isFile) null else VaultThumbCache.load(f.path, 360)
            }
        }
    }
    val tint = Color(item.category.tintHex)
    Surface(
        onClick = onPreview,
        modifier = modifier,
        shape = RoundedCornerShape(16.dp),
        color = colors.surface,
        border = BorderStroke(0.5.dp, colors.outlineVariant)
    ) {
        Column {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(112.dp)
                    .background(tint.copy(alpha = 0.09f)),
                contentAlignment = Alignment.Center
            ) {
                if (bmp != null) {
                    Image(
                        bitmap = bmp!!.asImageBitmap(),
                        contentDescription = null,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier.fillMaxSize()
                    )
                } else {
                    CategoryVectorIcon(item.category, tint, Modifier.size(34.dp))
                }
            }
            Row(
                modifier = Modifier.fillMaxWidth().padding(start = 11.dp, end = 2.dp, top = 8.dp, bottom = 8.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(
                        item.name,
                        fontSize = 13.sp,
                        fontWeight = FontWeight.Medium,
                        color = colors.onSurface,
                        maxLines = 1,
                        overflow = TextOverflow.MiddleEllipsis
                    )
                    Text(
                        sizeStr,
                        fontSize = 11.sp,
                        color = colors.onSurfaceVariant,
                        maxLines = 1
                    )
                }
                Box {
                    MoreDotsButton(onClick = onMenuOpen)
                    VaultFileContextMenu(
                        expanded = menuExpanded,
                        onDismiss = onMenuDismiss,
                        onPreview = { onMenuDismiss(); onPreview() },
                        onExport = onExport,
                        onRename = onRename,
                        onDelete = onDelete
                    )
                }
            }
        }
    }
}

@Composable
private fun VaultFileContextMenu(
    expanded: Boolean,
    onDismiss: () -> Unit,
    onPreview: () -> Unit,
    onExport: () -> Unit,
    onRename: () -> Unit,
    onDelete: () -> Unit
) {
    val colors = MaterialTheme.colorScheme
    DropdownMenu(
        expanded = expanded,
        onDismissRequest = onDismiss,
        shape = RoundedCornerShape(14.dp),
        containerColor = colors.surface,
        tonalElevation = 0.dp,
        shadowElevation = 10.dp,
        border = BorderStroke(0.5.dp, colors.outlineVariant)
    ) {
        DropdownMenuItem(
            leadingIcon = { MenuItemIcon("preview", colors.onSurfaceVariant) },
            text = { Text(L10n.t("用其他应用打开", "Open in…"), fontSize = 14.sp, color = colors.onSurface) },
            onClick = onPreview
        )
        DropdownMenuItem(
            leadingIcon = { MenuItemIcon("export", colors.onSurfaceVariant) },
            text = { Text(L10n.t("导出到…", "Export to…"), fontSize = 14.sp, color = colors.onSurface) },
            onClick = onExport
        )
        DropdownMenuItem(
            leadingIcon = { MenuItemIcon("rename", colors.onSurfaceVariant) },
            text = { Text(L10n.t("重命名", "Rename"), fontSize = 14.sp, color = colors.onSurface) },
            onClick = onRename
        )
        HorizontalDivider(
            modifier = Modifier.padding(horizontal = 12.dp, vertical = 2.dp),
            thickness = 0.5.dp,
            color = colors.outlineVariant
        )
        DropdownMenuItem(
            leadingIcon = { MenuItemIcon("delete", WarningRed) },
            text = { Text(L10n.t("移除", "Remove"), fontSize = 14.sp, color = WarningRed) },
            onClick = onDelete
        )
    }
}

@Composable
private fun VaultEmptyState(title: String) {
    val colors = MaterialTheme.colorScheme
    Column(
        modifier = Modifier.fillMaxWidth().padding(vertical = 56.dp, horizontal = 24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        Box(
            modifier = Modifier.size(64.dp),
            contentAlignment = Alignment.Center
        ) {
            CategoryVectorIcon(FileCategory.FOLDER, Color(0xFF389EFA).copy(alpha = 0.72f), Modifier.size(52.dp))
        }
        Text(title, fontSize = 15.5.sp, fontWeight = FontWeight.Medium, color = colors.onSurfaceVariant)
    }
}

/* -------- Vault Picker Sheet -------- */

@Composable
internal fun VaultPickerSheet(state: UiState, onAction: (Act) -> Unit) {
    val colors = MaterialTheme.colorScheme
    val context = LocalContext.current
    var query by remember { mutableStateOf("") }
    var category by remember { mutableStateOf(FileCategory.ALL) }
    var folderPath by remember { mutableStateOf<List<String>>(emptyList()) }
    var selected by remember { mutableStateOf<Set<String>>(emptySet()) }

    val entries = remember(state.vault, folderPath, query, category) {
        FileVault.entries(state.vault, folderPath, query, category, VaultSort.NEWEST)
    }
    val chosen = remember(state.vault, selected) {
        state.vault.filter { !it.isDirectory && it.relativePath in selected }
    }

    Column(verticalArrangement = Arrangement.spacedBy(11.dp)) {
        VaultSearchBar(
            value = query,
            onValueChange = { query = it },
            placeholder = L10n.t("搜索沙盒文件库", "Search vault"),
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
            Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(
                    L10n.t("文件库", "Vault"),
                    fontSize = 12.5.sp, color = colors.primary, fontWeight = FontWeight.Medium,
                    modifier = Modifier.clickable { folderPath = emptyList() }
                )
                folderPath.forEachIndexed { idx, seg ->
                    ChevronRightIcon(colors.onSurfaceVariant, Modifier.size(12.dp))
                    Text(
                        seg, fontSize = 12.5.sp,
                        fontWeight = if (idx == folderPath.lastIndex) FontWeight.SemiBold else FontWeight.Medium,
                        color = if (idx == folderPath.lastIndex) colors.onSurface else colors.primary,
                        modifier = if (idx == folderPath.lastIndex) Modifier else Modifier.clickable { folderPath = folderPath.take(idx + 1) }
                    )
                }
            }
        }
        Surface(
            modifier = Modifier.fillMaxWidth(),
            color = colors.surface,
            shape = RoundedCornerShape(16.dp),
            border = BorderStroke(0.5.dp, colors.outlineVariant)
        ) {
            Column {
                if (entries.isEmpty()) {
                    Text(
                        L10n.t("暂无可选文件", "No files available"),
                        Modifier.padding(20.dp), color = colors.onSurfaceVariant, fontSize = 13.sp
                    )
                } else {
                    entries.forEachIndexed { idx, item ->
                        if (idx > 0) {
                            HorizontalDivider(
                                modifier = Modifier.padding(start = 60.dp),
                                thickness = 0.5.dp,
                                color = colors.outlineVariant
                            )
                        }
                        val checked = item.relativePath in selected
                        Row(
                            Modifier.fillMaxWidth()
                                .clickable {
                                    if (item.isDirectory) {
                                        query = ""
                                        folderPath = item.pathComponents
                                    } else {
                                        selected = if (checked) selected - item.relativePath else selected + item.relativePath
                                    }
                                }
                                .padding(horizontal = 12.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp)
                        ) {
                            if (!item.isDirectory) {
                                Box(
                                    Modifier.size(22.dp)
                                        .clip(CircleShape)
                                        .background(if (checked) colors.primary else colors.surfaceVariant),
                                    contentAlignment = Alignment.Center
                                ) {
                                    if (checked) CheckIcon(Color.White, Modifier.size(13.dp))
                                }
                            }
                            if (item.isDirectory) {
                                CategoryBadge(FileCategory.FOLDER, Modifier.size(36.dp), cornerRadius = 9.dp)
                            } else {
                                VaultThumbnail(item.relativePath, item.category, size = 36.dp, cornerRadius = 9.dp)
                            }
                            Column(Modifier.weight(1f)) {
                                Text(item.name, fontSize = 13.5.sp, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
                                Text(Formatter.formatShortFileSize(context, item.size), fontSize = 11.5.sp, color = colors.onSurfaceVariant)
                            }
                            if (item.isDirectory) ChevronRightIcon(colors.onSurfaceVariant.copy(alpha = 0.6f), Modifier.size(14.dp))
                        }
                    }
                }
            }
        }
        Spacer(Modifier.height(2.dp))
        Actions(
            left = L10n.t("取消", "Cancel"),
            cancel = { onAction(Act.Dismiss) },
            right = if (chosen.isEmpty()) L10n.t("请选择文件", "Select")
            else L10n.t("发送 (${chosen.size})", "Send (${chosen.size})"),
            confirm = { onAction(Act.VaultPickConfirm(chosen.map { it.relativePath })) },
            enabled = chosen.isNotEmpty()
        )
    }
}
