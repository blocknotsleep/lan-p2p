package dev.lanp2p.app

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.graphics.ImageFormat
import android.hardware.camera2.CameraAccessException
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.media.Image
import android.media.ImageReader
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.SystemClock
import android.util.Size
import android.view.Surface
import android.view.SurfaceHolder
import com.google.zxing.BinaryBitmap
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.ReaderException
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.QRCodeReader
import kotlin.math.abs

internal data class CameraSpec(val id: String, val size: Size, val displayRatio: Float) {
    companion object {
        @Suppress("DEPRECATION")
        fun choose(host: Activity): CameraSpec? = try {
            val manager = checkNotNull(host.getSystemService(CameraManager::class.java))
            val cameras = manager.cameraIdList.map { it to manager.getCameraCharacteristics(it) }
            val rotation = host.windowManager.defaultDisplay.rotation * 90
            cameras.sortedBy { (_, info) ->
                info[CameraCharacteristics.LENS_FACING] != CameraCharacteristics.LENS_FACING_BACK
            }.firstNotNullOfOrNull { (id, info) ->
                val map = info[CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP]
                    ?: return@firstNotNullOfOrNull null
                val analysis = map.getOutputSizes(ImageFormat.YUV_420_888)?.toSet().orEmpty()
                val size = map.getOutputSizes(SurfaceHolder::class.java)?.filter { it in analysis }
                    ?.minByOrNull { abs(it.width - 1280) + abs(it.height - 720) }
                    ?: return@firstNotNullOfOrNull null
                val sensor = info[CameraCharacteristics.SENSOR_ORIENTATION] ?: 0
                val ratio = size.width.toFloat() / size.height
                CameraSpec(id, size, if ((sensor - rotation) % 180 == 0) ratio else 1f / ratio)
            }
        } catch (_: CameraAccessException) {
            null
        } catch (_: RuntimeException) {
            null
        }
    }
}

/** Camera state stays on the main looper. Only luminance decoding runs on a worker. */
internal class CameraInput(
    private val spec: CameraSpec,
    private val onFailure: () -> Unit,
    private val onCode: (String) -> Unit,
) : AutoCloseable {
    private val main = Handler(Looper.getMainLooper())
    private val worker = HandlerThread("lan-qr").apply { start() }
    private val background = Handler(worker.looper)
    private var device: CameraDevice? = null
    private var reader: ImageReader? = null
    private var session: CameraCaptureSession? = null
    private var lastFrame = 0L
    @Volatile private var closed = false

    private val capture = object : CameraCaptureSession.StateCallback() {
        override fun onConfigured(configured: CameraCaptureSession) {
            val camera = device
            if (closed || camera == null) {
                configured.close()
                return
            }
            session = configured
            cameraOperation {
                val preview = camera.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW)
                preview.addTarget(previewSurface)
                preview.addTarget(checkNotNull(reader).surface)
                configured.setRepeatingRequest(preview.build(), null, main)
            }
        }

        override fun onConfigureFailed(failed: CameraCaptureSession) {
            failed.close()
            if (!closed) onFailure()
        }
    }

    private lateinit var previewSurface: Surface
    private val connection = object : CameraDevice.StateCallback() {
        @Suppress("DEPRECATION")
        override fun onOpened(camera: CameraDevice) {
            if (closed) {
                camera.close()
                return
            }
            device = camera
            cameraOperation {
                val source = checkNotNull(reader)
                camera.createCaptureSession(listOf(previewSurface, source.surface), capture, main)
            }
        }

        override fun onDisconnected(camera: CameraDevice) {
            camera.close()
            if (!closed) onFailure()
        }

        override fun onError(camera: CameraDevice, error: Int) = onDisconnected(camera)
    }

    fun open(host: Activity, surface: Surface) {
        previewSurface = surface
        cameraOperation {
            if (host.checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
                onFailure()
                return
            }
            val output = ImageReader.newInstance(spec.size.width, spec.size.height, ImageFormat.YUV_420_888, 2)
            reader = output
            output.setOnImageAvailableListener(::frame, background)
            checkNotNull(host.getSystemService(CameraManager::class.java)).openCamera(spec.id, connection, main)
        }
    }

    private inline fun cameraOperation(block: () -> Unit) {
        try {
            block()
        } catch (_: CameraAccessException) {
            onFailure()
        } catch (_: RuntimeException) {
            onFailure()
        }
    }

    override fun close() {
        if (closed) return
        closed = true
        session?.close()
        device?.close()
        val source = reader
        source?.setOnImageAvailableListener(null, null)
        background.post {
            source?.close()
            worker.quitSafely()
        }
    }

    private val qr = QRCodeReader()
    private var luminance = ByteArray(0)

    private fun frame(source: ImageReader) {
        if (closed) return
        val text = try {
            source.acquireLatestImage()?.use { image ->
                val now = SystemClock.elapsedRealtime()
                if (now - lastFrame < 120) return
                lastFrame = now
                decode(image)
            }
        } catch (_: ReaderException) {
            null
        } catch (_: RuntimeException) {
            null
        }
        if (text != null) main.post { if (!closed) onCode(text) }
    }

    private fun decode(image: Image): String {
        // YUV_420_888 guarantees pixel stride 1 in Y. Rows may be padded.
        val y = image.planes[0]
        val buffer = y.buffer
        val width = image.width
        val height = image.height
        if (luminance.size != width * height) luminance = ByteArray(width * height)
        for (row in 0 until height) {
            buffer.position(row * y.rowStride)
            buffer.get(luminance, row * width, width)
        }
        val luma = PlanarYUVLuminanceSource(luminance, width, height, 0, 0, width, height, false)
        return qr.decode(BinaryBitmap(HybridBinarizer(luma))).text
    }
}
