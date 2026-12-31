package dev.lanp2p.app

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay

private val SpringOut = CubicBezierEasing(0.22f, 0.9f, 0.32f, 1f)

@Composable
private fun SearchGlyph(tint: Color, modifier: Modifier = Modifier.size(17.dp)) {
    Canvas(modifier) {
        val s = size.width / 24f
        drawCircle(tint, 7f * s, Offset(10.5f * s, 10.5f * s), style = Stroke(width = 2.1f * s))
        drawLine(tint, Offset(15.8f * s, 15.8f * s), Offset(20.5f * s, 20.5f * s), 2.1f * s, StrokeCap.Round)
    }
}

/**
 * Centered 52dp Vault header. The search pill sits right beside ⋯ and expands
 * right-to-left into a full search field; title and ⋯ fade out, 取消 slides in.
 */
@Composable
internal fun VaultTopBar(
    searching: Boolean,
    query: String,
    onQueryChange: (String) -> Unit,
    onOpenSearch: () -> Unit,
    onCloseSearch: () -> Unit,
    sort: VaultSort,
    onSort: (VaultSort) -> Unit,
    isGrid: Boolean,
    onGrid: (Boolean) -> Unit
) {
    val colors = MaterialTheme.colorScheme
    val focus = remember { FocusRequester() }
    val focusManager = LocalFocusManager.current
    var menuOpen by remember { mutableStateOf(false) }

    LaunchedEffect(searching) {
        if (searching) {
            delay(140)
            runCatching { focus.requestFocus() }
        } else {
            focusManager.clearFocus()
        }
    }

    BoxWithConstraints(
        Modifier.fillMaxWidth().height(52.dp).padding(horizontal = 12.dp)
    ) {
        val anim = tween<androidx.compose.ui.unit.Dp>(320, easing = SpringOut)
        val pillWidth by animateDpAsState(if (searching) maxWidth - 58.dp else 38.dp, anim, label = "pillW")
        val pillEnd by animateDpAsState(if (searching) 58.dp else 42.dp, anim, label = "pillEnd")
        val chrome by animateFloatAsState(if (searching) 0f else 1f, tween(200), label = "chrome")

        Text(
            L10n.t("文件库", "Vault"),
            modifier = Modifier.align(Alignment.Center).alpha(chrome).scale(0.96f + 0.04f * chrome),
            fontSize = 17.sp,
            fontWeight = FontWeight.SemiBold,
            color = colors.onSurface,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis
        )

        // ⋯ View & Sort menu
        Box(Modifier.align(Alignment.CenterEnd).alpha(chrome).scale(0.72f + 0.28f * chrome)) {
            Box(
                modifier = Modifier
                    .size(38.dp)
                    .clip(CircleShape)
                    .clickable(enabled = !searching) { menuOpen = true }
                    .homeId("vault_more"),
                contentAlignment = Alignment.Center
            ) {
                Canvas(Modifier.size(17.dp)) {
                    val r = 1.7.dp.toPx()
                    val cy = size.height / 2f
                    drawCircle(colors.onSurface, r, Offset(size.width * 0.18f, cy))
                    drawCircle(colors.onSurface, r, Offset(size.width * 0.5f, cy))
                    drawCircle(colors.onSurface, r, Offset(size.width * 0.82f, cy))
                }
            }
            DropdownMenu(
                expanded = menuOpen,
                onDismissRequest = { menuOpen = false },
                shape = RoundedCornerShape(14.dp),
                containerColor = colors.surface,
                tonalElevation = 0.dp,
                shadowElevation = 10.dp,
                border = BorderStroke(0.5.dp, colors.outlineVariant)
            ) {
                MenuCheckRow(L10n.t("列表", "List"), !isGrid) { onGrid(false); menuOpen = false }
                MenuCheckRow(L10n.t("图标", "Icons"), isGrid) { onGrid(true); menuOpen = false }
                HorizontalDivider(
                    modifier = Modifier.padding(horizontal = 12.dp, vertical = 2.dp),
                    thickness = 0.5.dp,
                    color = colors.outlineVariant
                )
                VaultSort.entries.forEach { s ->
                    MenuCheckRow(s.label(), s == sort) { onSort(s); menuOpen = false }
                }
            }
        }

        // Expanding search pill (anchored beside ⋯)
        Row(
            modifier = Modifier
                .align(Alignment.CenterEnd)
                .padding(end = pillEnd)
                .width(pillWidth)
                .height(38.dp)
                .clip(CircleShape)
                .background(if (searching) colors.surfaceVariant else Color.Transparent)
                .clickable(enabled = !searching, onClick = onOpenSearch)
                .homeId("vault_search"),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Box(Modifier.size(38.dp), contentAlignment = Alignment.Center) {
                SearchGlyph(if (searching) colors.onSurfaceVariant else colors.onSurface)
            }
            if (pillWidth > 80.dp) {
                Box(Modifier.weight(1f), contentAlignment = Alignment.CenterStart) {
                    if (query.isEmpty()) {
                        Text(
                            L10n.t("搜索文件、文件夹或来源", "Search files, folders, sender"),
                            fontSize = 14.sp,
                            color = colors.onSurfaceVariant.copy(alpha = 0.78f),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                    BasicTextField(
                        value = query,
                        onValueChange = onQueryChange,
                        singleLine = true,
                        textStyle = TextStyle(color = colors.onSurface, fontSize = 14.sp),
                        cursorBrush = SolidColor(colors.primary),
                        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                        keyboardActions = KeyboardActions(onSearch = { focusManager.clearFocus() }),
                        modifier = Modifier.fillMaxWidth().focusRequester(focus)
                    )
                }
                if (query.isNotEmpty()) {
                    Box(
                        modifier = Modifier
                            .padding(horizontal = 8.dp)
                            .size(20.dp)
                            .clip(CircleShape)
                            .background(colors.onSurfaceVariant.copy(alpha = 0.35f))
                            .clickable { onQueryChange("") },
                        contentAlignment = Alignment.Center
                    ) {
                        Text("×", fontSize = 13.sp, lineHeight = 13.sp, color = Color.White, fontWeight = FontWeight.Bold)
                    }
                } else {
                    Spacer(Modifier.width(12.dp))
                }
            }
        }

        // 取消
        AnimatedVisibility(
            visible = searching,
            modifier = Modifier.align(Alignment.CenterEnd),
            enter = fadeIn(tween(220, delayMillis = 60)) + slideInHorizontally(tween(300, easing = SpringOut)) { it / 2 },
            exit = fadeOut(tween(140)) + slideOutHorizontally(tween(220)) { it / 2 }
        ) {
            Text(
                L10n.t("取消", "Cancel"),
                modifier = Modifier
                    .clip(RoundedCornerShape(8.dp))
                    .clickable(onClick = onCloseSearch)
                    .padding(horizontal = 6.dp, vertical = 8.dp),
                fontSize = 14.5.sp,
                fontWeight = FontWeight.SemiBold,
                color = colors.primary
            )
        }
    }
}

@Composable
private fun MenuCheckRow(label: String, selected: Boolean, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    DropdownMenuItem(
        text = {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween
            ) {
                Text(
                    label,
                    fontSize = 14.sp,
                    fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                    color = if (selected) colors.primary else colors.onSurface
                )
                if (selected) {
                    Spacer(Modifier.width(16.dp))
                    CheckIcon(colors.primary)
                }
            }
        },
        onClick = onClick
    )
}
