package com.twoeighthertz.align_notes

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Intent
import android.provider.MediaStore
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class AlignCameraFileProvider : FileProvider()

class MainActivity : FlutterActivity() {
    private var pendingCapture: Pair<File, MethodChannel.Result>? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "align_notes/emoji")
            .setMethodCallHandler { call, result ->
                if (call.method != "emojiGlyphs") {
                    result.notImplemented()
                } else {
                    val candidates = call.arguments as? List<*>
                    if (candidates == null || candidates.size > 5000) {
                        result.error("INVALID_GLYPHS", "Invalid emoji list", null)
                    } else {
                        val paint = android.graphics.Paint()
                        result.success(candidates.filterIsInstance<String>().filter {
                            it.length <= 64 && paint.hasGlyph(it)
                        })
                    }
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "align_notes/camera")
            .setMethodCallHandler { call, result ->
                if (call.method == "capture") capture(result) else result.notImplemented()
            }
    }

    private fun capture(result: MethodChannel.Result) {
        if (pendingCapture != null) {
            result.error("CAPTURE_BUSY", "A capture is already in progress.", null)
            return
        }
        var photo: File? = null
        try {
            val directory = File(cacheDir, "align_camera").apply { mkdirs() }
            val output = File.createTempFile("capture-", ".jpg", directory)
            photo = output
            val uri = FileProvider.getUriForFile(this, "$packageName.align_camera", output)
            val intent = Intent(MediaStore.ACTION_IMAGE_CAPTURE).apply {
                putExtra(MediaStore.EXTRA_OUTPUT, uri)
                clipData = ClipData.newRawUri("Align Notes", uri)
                addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            pendingCapture = Pair(output, result)
            startActivityForResult(intent, CAMERA_REQUEST)
        } catch (error: Exception) {
            pendingCapture = null
            photo?.delete()
            val code = if (error is ActivityNotFoundException) "NO_CAMERA" else "CAPTURE_FAILED"
            result.error(code, error.localizedMessage, null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != CAMERA_REQUEST) return
        val (photo, result) = pendingCapture ?: return
        pendingCapture = null
        if (resultCode != Activity.RESULT_OK) {
            photo.delete()
            result.success(null)
            return
        }
        Thread {
            try {
                if (photo.length() !in 1L..MAX_CAPTURE_BYTES) {
                    runOnUiThread { result.error("CAPTURE_SIZE", "Unsupported image size.", null) }
                } else {
                    val bytes = photo.readBytes()
                    runOnUiThread { result.success(bytes) }
                }
            } catch (error: Exception) {
                runOnUiThread { result.error("CAPTURE_FAILED", error.localizedMessage, null) }
            } finally {
                photo.delete()
            }
        }.start()
    }

    private companion object {
        const val CAMERA_REQUEST = 2820
        const val MAX_CAPTURE_BYTES = 32L * 1024 * 1024
    }
}
