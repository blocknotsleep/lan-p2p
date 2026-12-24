package dev.lanp2p.app

import androidx.compose.foundation.layout.Spacer
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.graphics.vector.PathParser
import kotlin.math.min

private val wallpapers = listOf(
    listOf(0xffecffc6, 0xff7fe1b8, 0xff00a58b, 0xff034739),
    listOf(0xffe1eaff, 0xff89b9ff, 0xff5151d6, 0xff231657),
    listOf(0xffffe8ce, 0xffffba72, 0xfffc626a, 0xff972442),
    listOf(0xffffecaa, 0xffffa27f, 0xffe94791, 0xff4b2595),
    listOf(0xffe2f3fd, 0xff98c6e5, 0xff387594, 0xff102f5b),
    listOf(0xffe7defd, 0xffbb9ee8, 0xff7657b6, 0xff382a63)
).map { colors -> colors.map { Color(it) } }

private fun vector(data: String) = PathParser().parsePathString(data).toPath()

private inline fun DrawScope.fitted(w: Float, h: Float, draw: DrawScope.() -> Unit) {
    val ratio = min(size.width / w, size.height / h)
    withTransform({
        translate((size.width - w * ratio) / 2, (size.height - h * ratio) / 2)
        scale(ratio, ratio, Offset.Zero)
    }, draw)
}

/** Stable colors per peer. Drawing paths stay cached during heartbeat updates. */
@Composable
internal fun LaptopArt(id: String, online: Boolean, modifier: Modifier = Modifier) {
    val tone = Math.floorMod(id.hashCode(), wallpapers.size)
    Spacer(modifier.alpha(if (online) 1f else .62f).drawWithCache {
        val colors = if (online) wallpapers[tone] else listOf(
            Color(0xfff5f9f8), Color(0xffcdd8d9), Color(0xff92a3ac), Color(0xff4d5d6a)
        )
        val base = Brush.linearGradient(colors.take(3), Offset.Zero, Offset(100f, 80f))
        val wave = Brush.linearGradient(
            listOf(colors[0], colors[2], colors[3]), Offset(13f, 0f), Offset(75f, 100f)
        )
        val metal = Brush.horizontalGradient(
            0f to Color(0xff757b86), .12f to Color(0xffe1e4e7),
            .5f to Color(0xffb3bbc3), .88f to Color(0xffe3e6e7),
            1f to Color(0xff7f8b99), startX = 2f, endX = 126f
        )
        val shadow = Brush.radialGradient(
            listOf(Color(0x40102528), Color.Transparent), Offset(64f, 85f), 63f
        )
        val rim = Color(0xff202329)
        val screen = Path().apply { addRoundRect(RoundRect(15.5f, 14.5f, 112.5f, 73.5f, 2f, 2f)) }
        val crest = vector("M-4 77Q18 9 105 3C40 35 114 63 100 103H0Z")
        val ridge = vector("M-4 81C40 62 41 18 105 4Q54 31 105 100H-1Z")
        val curl = vector("M-5 101C19 55 83 70 105 14V106H-5Z")
        val valley = vector("M-4 104C31 78 111 96 104 39V107H-4Z")
        val peak = vector("M25 105C91 71 89 99 108 58V108H25Z")
        val deck = vector("M2 77H126Q125 83 118 83H10Q2 82 2 77Z")
        val slot = vector("M51 77H77L74 79H54Z")
        onDrawBehind {
            fitted(128f, 98f) {
                scale(1f, .078f, Offset(64f, 85f)) { drawCircle(shadow, 63f, Offset(64f, 85f)) }
                drawRoundRect(metal, Offset(11f, 10f), Size(106f, 68f), CornerRadius(6f))
                drawRoundRect(rim, Offset(12f, 11f), Size(104f, 66f), CornerRadius(5f))
                clipPath(screen) {
                    withTransform({
                        translate(if (tone % 2 == 0) 12f else 116f, 11f)
                        scale(if (tone % 2 == 0) 1.04f else -1.04f, .66f, Offset.Zero)
                    }) {
                        drawRect(base, size = Size(100f, 100f))
                        drawPath(crest, wave)
                        drawPath(ridge, base)
                        drawPath(curl, wave)
                        drawPath(valley, base, alpha = .84f)
                        drawPath(peak, colors[3], alpha = .75f)
                    }
                }
                drawRoundRect(rim, Offset(57f, 13f), Size(14f, 4.5f), CornerRadius(1.5f))
                drawPath(deck, metal)
                drawPath(slot, Color(0xff6e7582))
            }
        }
    })
}

@Composable
internal fun FileArt(name: String, modifier: Modifier = Modifier) {
    val extension = name.substringAfterLast('.', "").lowercase()
    Spacer(modifier.drawWithCache {
        val video = extension in setOf("mov", "mp4", "m4v", "mkv", "webm")
        val image = extension in setOf("png", "jpeg", "jpg", "heic", "webp")
        val archive = extension in setOf("zip", "rar", "7z", "gz")
        val app = extension in setOf("apk", "aab", "ipa")
        val corners = CornerRadius(10f)
        val box = Size(40f, 40f)
        val stroke = Stroke(1.8f, cap = StrokeCap.Round)
        val icon = when {
            archive -> vector("M10 11H30V17H10ZM12 17V29H28V17M17 21H23")
            video -> vector("M17 14L26 20L17 26Z")
            else -> vector("M13 10H22L28 16V30H13ZM22 10V16H28M17 21H24M17 25H22")
        }
        onDrawBehind {
            fitted(40f, 40f) {
                when {
                    image || video -> clipPath(Path().apply {
                        addRoundRect(RoundRect(0f, 0f, 40f, 40f, 10f, 10f))
                    }) {
                        drawRect(Brush.verticalGradient(
                            listOf(Color(0xff77bdcf), Color(0xfff3f7d0)), endY = 25f
                        ), size = box)
                        drawCircle(Color(0xfffffed1), 3f, Offset(30f, 9f))
                        drawPath(vector("M-2 27L12 11L30 28L41 30V41H-2Z"), Color(0xff38847c))
                        drawPath(vector("M-2 37L31 14L42 23V41H-2Z"), Color(0xff74af8e))
                        drawPath(vector("M-1 23Q20 21 42 39V42H-2Z"), Color(0xff184b47))
                        if (video) {
                            drawCircle(Color(0x6b102e2d), 10f, Offset(20f, 20f))
                            drawPath(icon, Color.White)
                        }
                    }
                    app -> {
                        drawRoundRect(Mist, size = box, cornerRadius = corners)
                        for (x in listOf(11f, 21.5f)) for (y in listOf(11f, 21.5f)) {
                            drawRoundRect(Brand, Offset(x, y), Size(7.5f, 7.5f), CornerRadius(2f))
                        }
                    }
                    else -> {
                        val background = if (archive) Color(0xfffff0d4) else Color(0xffe6eeff)
                        val ink = if (archive) Color(0xffa2670d) else Color(0xff4965ba)
                        drawRoundRect(background, size = box, cornerRadius = corners)
                        drawPath(icon, ink, style = stroke)
                    }
                }
            }
        }
    })
}
