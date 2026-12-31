package dev.lanp2p.app

import androidx.compose.foundation.layout.Spacer
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.graphics.vector.PathParser
import kotlin.math.min

private val AmberTone = Color(0xFFFF9500)

private fun vector(data: String) = PathParser().parsePathString(data).toPath()

private inline fun DrawScope.fitted(w: Float, h: Float, draw: DrawScope.() -> Unit) {
    val ratio = min(size.width / w, size.height / h)
    withTransform({
        translate((size.width - w * ratio) / 2, (size.height - h * ratio) / 2)
        scale(ratio, ratio, Offset.Zero)
    }, draw)
}

/** Minimalist linear hardware glyph matching the v4 prototype (zero rainbow wallpaper). */
@Composable
internal fun LaptopArt(id: String, online: Boolean, modifier: Modifier = Modifier) {
    val tint = if (online) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant
    Spacer(modifier.alpha(if (online) 1f else 0.72f).drawWithCache {
        val stroke = Stroke(width = 1.9f, cap = StrokeCap.Round, join = StrokeJoin.Round)
        val baseLine = vector("M2 19.5H22")
        onDrawBehind {
            fitted(24f, 24f) {
                drawRoundRect(
                    color = tint,
                    topLeft = Offset(3f, 4.5f),
                    size = Size(18f, 12f),
                    cornerRadius = CornerRadius(2.2f, 2.2f),
                    style = stroke
                )
                drawPath(baseLine, color = tint, style = stroke)
            }
        }
    })
}

/** Clean tinted squircle + minimal linear icon matching the v4 prototype. */
@Composable
internal fun FileArt(name: String, modifier: Modifier = Modifier) {
    val extension = name.substringAfterLast('.', "").lowercase()
    val colors = MaterialTheme.colorScheme
    val video = extension in setOf("mov", "mp4", "m4v", "mkv", "webm")
    val image = extension in setOf("png", "jpeg", "jpg", "heic", "webp", "gif")
    val archive = extension in setOf("zip", "rar", "7z", "gz")
    val app = extension in setOf("apk", "aab", "ipa")

    val bg = when {
        image -> OnlineGreen.copy(alpha = 0.14f)
        archive || app -> AmberTone.copy(alpha = 0.14f)
        else -> colors.primaryContainer
    }
    val fg = when {
        image -> OnlineGreen
        archive || app -> AmberTone
        else -> colors.primary
    }

    Spacer(modifier.drawWithCache {
        val stroke = Stroke(width = 1.8f, cap = StrokeCap.Round, join = StrokeJoin.Round)
        val playPath = vector("M9 6.5L18.5 12L9 17.5Z")
        val mountainPath = vector("M21 16L16 11L6 20")
        val boxPath = vector("M4 7H20V11H4ZM5 11V19H19V11M10 14.5H14")
        val docPath = vector("M7 4H14L19 9V20H7ZM14 4V9H19M10 13.5H16M10 17H14")
        onDrawBehind {
            fitted(24f, 24f) {
                drawRoundRect(
                    color = bg,
                    topLeft = Offset.Zero,
                    size = Size(24f, 24f),
                    cornerRadius = CornerRadius(6.5f, 6.5f)
                )
                withTransform({
                    translate(4.8f, 4.8f)
                    scale(0.6f, 0.6f, Offset.Zero)
                }) {
                    when {
                        video -> drawPath(playPath, color = fg)
                        image -> {
                            drawRoundRect(fg, Offset(3f, 5f), Size(18f, 14f), CornerRadius(2f, 2f), style = stroke)
                            drawCircle(fg, radius = 1.5f, center = Offset(8.5f, 10f))
                            drawPath(mountainPath, color = fg, style = stroke)
                        }
                        archive || app -> drawPath(boxPath, color = fg, style = stroke)
                        else -> drawPath(docPath, color = fg, style = stroke)
                    }
                }
            }
        }
    })
}
