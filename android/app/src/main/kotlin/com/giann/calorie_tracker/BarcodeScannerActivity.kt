package com.giann.calorie_tracker

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Bundle
import android.view.Gravity
import android.view.ViewGroup
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import androidx.activity.ComponentActivity
import androidx.camera.core.CameraSelector
import androidx.camera.core.ExperimentalGetImage
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import com.google.mlkit.vision.barcode.BarcodeScanner
import com.google.mlkit.vision.barcode.BarcodeScanning
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.barcode.BarcodeScannerOptions
import com.google.mlkit.vision.common.InputImage
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

class BarcodeScannerActivity : ComponentActivity() {
    private val executor = Executors.newSingleThreadExecutor()
    private val finished = AtomicBoolean(false)
    private val processing = AtomicBoolean(false)
    private var provider: ProcessCameraProvider? = null
    private var scanner: BarcodeScanner? = null
    private var cameraStarting = false
    private var cameraGeneration = 0
    private lateinit var preview: PreviewView

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        preview = PreviewView(this)
        val root = FrameLayout(this)
        root.addView(preview, FrameLayout.LayoutParams(-1, -1))
        val controls = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setPadding(24, 24, 24, 24)
            setBackgroundColor(0xCC111111.toInt())
        }
        controls.addView(TextView(this).apply {
            text = "Align the EAN or UPC barcode within the camera view"
            setTextColor(0xFFFFFFFF.toInt())
            gravity = Gravity.CENTER
            textSize = 17f
        })
        controls.addView(Button(this).apply {
            text = "Enter barcode manually"
            setOnClickListener { finishWith("manual") }
        })
        root.addView(controls, FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM
        ))
        setContentView(root)
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(arrayOf(Manifest.permission.CAMERA), 41)
        }
    }

    override fun onStart() {
        super.onStart()
        if (!finished.get() &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) {
            startCamera()
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 41) {
            if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
                if (lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) startCamera()
            } else finishWith("denied")
        }
    }

    private fun startCamera() {
        if (cameraStarting) return
        cameraStarting = true
        val generation = cameraGeneration
        val future = ProcessCameraProvider.getInstance(this)
        future.addListener({
            if (generation != cameraGeneration || isFinishing || isDestroyed || finished.get() ||
                !lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) return@addListener
            try {
                val cameraProvider = future.get()
                provider = cameraProvider
                if (!cameraProvider.hasCamera(CameraSelector.DEFAULT_BACK_CAMERA)) {
                    finishWith("unavailable")
                    return@addListener
                }
                val options = BarcodeScannerOptions.Builder().setBarcodeFormats(
                    Barcode.FORMAT_EAN_13, Barcode.FORMAT_EAN_8,
                    Barcode.FORMAT_UPC_A, Barcode.FORMAT_UPC_E
                ).build()
                scanner = BarcodeScanning.getClient(options)
                val cameraPreview = Preview.Builder().build().also {
                    it.setSurfaceProvider(preview.surfaceProvider)
                }
                val analysis = ImageAnalysis.Builder()
                    .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST).build()
                analysis.setAnalyzer(executor) { image -> analyze(image) }
                cameraProvider.bindToLifecycle(this, CameraSelector.DEFAULT_BACK_CAMERA, cameraPreview, analysis)
            } catch (_: Exception) {
                finishWith("unavailable")
            }
        }, ContextCompat.getMainExecutor(this))
    }

    @OptIn(ExperimentalGetImage::class)
    private fun analyze(proxy: ImageProxy) {
        val image = proxy.image
        val currentScanner = scanner
        if (image == null || currentScanner == null || finished.get() || !processing.compareAndSet(false, true)) {
            proxy.close()
            return
        }
        try {
            val input = InputImage.fromMediaImage(image, proxy.imageInfo.rotationDegrees)
            currentScanner.process(input)
                .addOnSuccessListener(ContextCompat.getMainExecutor(this)) { codes ->
                    if (!lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) return@addOnSuccessListener
                    for (code in codes) {
                        val raw = code.rawValue ?: continue
                        val expanded = if (code.format == Barcode.FORMAT_UPC_E) expandUpce(raw) else raw
                        if (expanded != null && validGtin(expanded) && finished.compareAndSet(false, true)) {
                            provider?.unbindAll()
                            setResult(RESULT_OK, Intent().putExtra("status", "scanned").putExtra("code", expanded))
                            finish()
                            break
                        }
                    }
                }
                .addOnCompleteListener {
                    proxy.close()
                    processing.set(false)
                }
        } catch (_: Exception) {
            proxy.close()
            processing.set(false)
        }
    }

    private fun finishWith(status: String) {
        if (!finished.compareAndSet(false, true)) return
        provider?.unbindAll()
        setResult(RESULT_OK, Intent().putExtra("status", status))
        finish()
    }

    override fun onStop() {
        cameraGeneration++
        cameraStarting = false
        provider?.unbindAll()
        scanner?.close()
        scanner = null
        super.onStop()
    }

    override fun onDestroy() {
        finished.set(true)
        provider?.unbindAll()
        scanner?.close()
        scanner = null
        executor.shutdown()
        super.onDestroy()
    }

    companion object {
        internal fun validGtin(code: String): Boolean {
            if (code.length !in listOf(8, 12, 13) || !code.all { it in '0'..'9' }) return false
            var sum = 0
            for (i in 0 until code.length - 1) {
                val weight = if ((code.length - 2 - i) % 2 == 0) 3 else 1
                sum += (code[i] - '0') * weight
            }
            return (10 - sum % 10) % 10 == code.last() - '0'
        }

        // UPC-E contains number system, six compressed digits and a check digit.
        internal fun expandUpce(code: String): String? {
            if (code.length != 8 || code[0] !in "01" || !code.all { it in '0'..'9' }) return null
            val digits = code.substring(1, 7)
            val body = when (digits[5]) {
                '0', '1', '2' -> digits.substring(0, 2) + digits[5] + "0000" + digits.substring(2, 5)
                '3' -> digits.substring(0, 3) + "00000" + digits.substring(3, 5)
                '4' -> digits.substring(0, 4) + "00000" + digits[4]
                else -> digits.substring(0, 5) + "0000" + digits[5]
            }
            return (code[0] + body + code[7]).takeIf { validGtin(it) }
        }
    }
}
