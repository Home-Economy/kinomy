package com.jiayangchen.kinomy

import android.Manifest
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.CameraSelector
import androidx.camera.core.ExperimentalGetImage
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.google.mlkit.vision.barcode.BarcodeScannerOptions
import com.google.mlkit.vision.barcode.BarcodeScanning
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.common.InputImage
import com.google.zxing.BarcodeFormat
import com.google.zxing.qrcode.QRCodeWriter
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

sealed interface KinomyLink {
    val value: String

    data class Invite(override val value: String) : KinomyLink
    data class KidLogin(override val value: String) : KinomyLink
    /** A kid's register pay code. Only the register reads it; it isn't an app link. */
    data class PayCode(override val value: String) : KinomyLink

    companion object {
        private val code = Regex("[A-Za-z0-9_-]{16,64}")
        fun isCode(raw: String) = code.matches(raw.trim())

        fun parse(raw: String): KinomyLink? {
            val uri = Uri.parse(raw.trim())
            if (!uri.isHierarchical) return null
            val endpoint = when (uri.scheme) {
                "kinomy" -> uri.host
                "https" -> uri.path?.trim('/')
                else -> null
            }
            return when (endpoint) {
                "join" -> uri.getQueryParameter("token")?.takeIf(::isCode)?.let(::Invite)
                "kid-login" -> uri.getQueryParameter("code")?.takeIf(::isCode)?.let(::KidLogin)
                "pay" -> uri.getQueryParameter("code")?.takeIf(::isCode)?.let(::PayCode)
                else -> null
            }
        }
    }
}

@Composable
fun QrImage(value: String, modifier: Modifier = Modifier) {
    // Encode at native QR module size (~37x37 instead of 512x512) off the main thread;
    // FilterQuality.None scales it razor-sharp with ~200x less CPU and memory.
    val bitmap by produceState<ImageBitmap?>(initialValue = null, key1 = value) {
        this.value = withContext(Dispatchers.Default) {
            val code = QRCodeWriter().encode(value, BarcodeFormat.QR_CODE, 0, 0)
            val width = code.width
            val height = code.height
            val pixels = IntArray(width * height)
            var idx = 0
            for (y in 0 until height) {
                for (x in 0 until width) {
                    pixels[idx++] = if (code[x, y]) android.graphics.Color.BLACK else android.graphics.Color.WHITE
                }
            }
            Bitmap.createBitmap(pixels, width, height, Bitmap.Config.ARGB_8888).asImageBitmap()
        }
    }
    Box(modifier.background(Color.White, RoundedCornerShape(20.dp)).padding(12.dp)) {
        val img = bitmap
        if (img != null) {
            Image(img, "QR code", Modifier.size(226.dp), filterQuality = FilterQuality.None)
        } else {
            Box(Modifier.size(226.dp))
        }
    }
}

@Composable
fun ScannerScreen(onResult: (String) -> Unit, onClose: () -> Unit) {
    val context = LocalContext.current
    var permission by remember {
        mutableStateOf(ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED)
    }
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { permission = it }
    LaunchedEffect(Unit) { if (!permission) launcher.launch(Manifest.permission.CAMERA) }

    FeaturePage("Scan QR code", back = onClose) {
        if (permission) {
            ScannerPreview(onResult)
            Text("Hold your parent's code inside the camera view.", color = Cobalt.Muted)
        } else {
            Text("Allow camera access to scan, or go back to paste a code.", color = Cobalt.Muted)
            Pill("Allow camera access", { launcher.launch(Manifest.permission.CAMERA) })
        }
    }
}

@OptIn(ExperimentalGetImage::class)
@Composable
private fun ScannerPreview(onResult: (String) -> Unit) {
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current
    val result by rememberUpdatedState(onResult)
    val view = remember(context) { PreviewView(context) }
    var cameraError by remember { mutableStateOf<String?>(null) }
    AndroidView(
        factory = { view },
        modifier = Modifier.fillMaxWidth().height(350.dp).clip(RoundedCornerShape(28.dp)),
    )
    ErrorText(cameraError)
    DisposableEffect(owner, view) {
        val mainExecutor = ContextCompat.getMainExecutor(context)
        val analysisExecutor = Executors.newSingleThreadExecutor()
        val camera = ProcessCameraProvider.getInstance(context)
        val scanner = BarcodeScanning.getClient(
            BarcodeScannerOptions.Builder().setBarcodeFormats(Barcode.FORMAT_QR_CODE).build(),
        )
        val delivered = AtomicBoolean(false)
        val disposed = AtomicBoolean(false)
        val preview = Preview.Builder().build().also { it.surfaceProvider = view.surfaceProvider }
        val analysis = ImageAnalysis.Builder().setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST).build()
        analysis.setAnalyzer(analysisExecutor) { image ->
            val frame = image.image
            if (frame == null || delivered.get() || disposed.get()) {
                image.close()
            } else {
                scanner.process(InputImage.fromMediaImage(frame, image.imageInfo.rotationDegrees))
                    .addOnSuccessListener { barcodes ->
                        val raw = barcodes.firstNotNullOfOrNull { it.rawValue }
                        if (raw != null && !disposed.get() && delivered.compareAndSet(false, true)) {
                            mainExecutor.execute { if (!disposed.get()) result(raw) }
                        }
                    }
                    .addOnCompleteListener { image.close() }
            }
        }
        camera.addListener({
            if (!disposed.get()) {
                try {
                    camera.get().bindToLifecycle(owner, CameraSelector.DEFAULT_BACK_CAMERA, preview, analysis)
                } catch (_: Exception) {
                    cameraError = "The camera is unavailable. Go back to paste a code."
                }
            }
        }, mainExecutor)
        onDispose {
            disposed.set(true)
            analysis.clearAnalyzer()
            if (camera.isDone) runCatching { camera.get().unbind(preview, analysis) }
            scanner.close()
            analysisExecutor.shutdown()
        }
    }
}
