package dev.lanp2p.app

import android.content.Intent
import android.os.Bundle
import android.view.Surface
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.AndroidExternalSurface
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

class ScanActivity : ComponentActivity() {
    private var input: CameraInput? = null
    private var resumed = false
    private var surface: Surface? = null
    private var unavailable by mutableStateOf(false)
    private var invalidCode by mutableStateOf(false)
    private val camera by lazy { CameraSpec.choose(this) }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge(SystemBarStyle.dark(0), SystemBarStyle.dark(0))
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE or WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        setContent {
            MaterialTheme(colorScheme = darkColorScheme(primary = Color(0xffb5f6d6))) {
                val spec = camera
                if (spec == null || unavailable) {
                    Column(
                        Modifier.fillMaxSize().background(Color(0xff102521)).safeDrawingPadding().padding(28.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.Center,
                    ) {
                        Text("暂时无法使用相机", fontSize = 22.sp, color = Color.White)
                        Text("返回后可输入电脑上的 8 位配对码。", Modifier.padding(vertical = 20.dp),
                            color = Color(0xffc2dad3), textAlign = TextAlign.Center)
                        Button(onClick = { finish() }) { Text("返回配对") }
                    }
                } else {
                    BoxWithConstraints(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                        // The camera pipeline handles sensor rotation on a display-backed surface.
                        // Center-crop to the rotated aspect ratio instead of stretching the preview.
                        val ratio = spec.displayRatio
                        val w = maxOf(maxWidth, maxHeight * ratio)
                        AndroidExternalSurface(
                            modifier = Modifier.requiredSize(w, w / ratio),
                            surfaceSize = IntSize(spec.size.width, spec.size.height),
                            isSecure = true,
                        ) {
                            onSurface { target, _, _ ->
                                surface = target
                                target.onDestroyed {
                                    if (surface === target) {
                                        surface = null
                                        this@ScanActivity.release()
                                    }
                                }
                                connect()
                            }
                        }
                        ScanOverlay(invalidCode) { finish() }
                    }
                }
            }
        }
    }

    override fun onResume() {
        super.onResume()
        resumed = true
        connect()
    }

    override fun onPause() {
        resumed = false
        release()
        super.onPause()
    }

    private fun release() {
        input?.close()
        input = null
    }

    private fun connect() {
        val target = surface ?: return
        val spec = camera ?: return
        if (!resumed || input != null || unavailable || isFinishing) return
        val stream = CameraInput(spec, onFailure = {
            release()
            unavailable = true
        }, onCode = { text ->
            if (text.startsWith("lanp2p://") && text.length <= 512) {
                release()
                setResult(RESULT_OK, Intent().putExtra("invite", text))
                finish()
            } else {
                invalidCode = true
            }
        })
        input = stream
        stream.open(this, target)
    }
}

@Composable
private fun ScanOverlay(invalid: Boolean, back: () -> Unit) {
    Box(Modifier.fillMaxSize()) {
        Canvas(Modifier.fillMaxSize()) {
            val side = minOf(size.width * .76f, size.height * .52f, 338.dp.toPx())
            val bounds = Rect(center, side / 2)
            val mask = Path().apply {
                fillType = PathFillType.EvenOdd
                addRect(Rect(Offset.Zero, size))
                addRoundRect(RoundRect(bounds, CornerRadius(18.dp.toPx())))
            }
            drawPath(mask, Color(0x99081514))
            val green = Color(0xffa8f7cb)
            val stroke = 3.dp.toPx()
            val radius = 18.dp.toPx()
            val corner = bounds.topLeft
            repeat(4) { turn ->
                rotate(turn * 90f) {
                    drawLine(green, corner + Offset(radius * 2, 0f), corner + Offset(radius, 0f),
                        stroke, StrokeCap.Round)
                    drawLine(green, corner + Offset(0f, radius * 2), corner + Offset(0f, radius),
                        stroke, StrokeCap.Round)
                    drawArc(green, 180f, 90f, false, corner,
                        Size(radius * 2, radius * 2), style = Stroke(stroke))
                }
            }
        }
        Box(Modifier.fillMaxSize().safeDrawingPadding().padding(horizontal = 18.dp, vertical = 12.dp)) {
            IconButton(
                onClick = back,
                modifier = Modifier.align(Alignment.TopStart).background(Color(0x55000000), CircleShape)
                    .semantics { contentDescription = "返回" }
            ) {
                Canvas(Modifier.size(24.dp)) {
                    val stroke = 2.dp.toPx()
                    drawLine(Color.White, Offset(size.width * .18f, center.y), Offset(size.width * .84f, center.y), stroke, StrokeCap.Round)
                    for (y in listOf(.21f, .79f)) {
                        drawLine(Color.White, Offset(size.width * .18f, center.y), Offset(center.x, size.height * y), stroke, StrokeCap.Round)
                    }
                }
            }
            Text("扫码配对", Modifier.align(Alignment.TopCenter).padding(top = 11.dp),
                fontSize = 18.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
            Text(
                if (invalid) "请使用「局域互传」的配对二维码" else "将电脑上的配对二维码对准取景框",
                modifier = Modifier.align(Alignment.BottomCenter)
                    .background(Color(0xb3142521), RoundedCornerShape(16.dp))
                    .padding(horizontal = 18.dp, vertical = 13.dp),
                color = Color.White, fontSize = 15.sp, textAlign = TextAlign.Center
            )
        }
    }
}
