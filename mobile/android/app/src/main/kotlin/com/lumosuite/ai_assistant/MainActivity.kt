package com.lumosuite.ai_assistant

import io.flutter.embedding.android.FlutterActivity

import android.graphics.BitmapFactory
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "assistant/receipt")
            .setMethodCallHandler { call, result ->
                if (call.method != "read") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val bytes = call.arguments as ByteArray
                Thread {
                    try {
                        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
                        while (maxOf(options.outWidth, options.outHeight) / options.inSampleSize > 4096) {
                            options.inSampleSize *= 2
                        }
                        options.inJustDecodeBounds = false
                        val bitmap = requireNotNull(BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options))
                        val reader = TextRecognition.getClient(ChineseTextRecognizerOptions.Builder().build())
                        reader.process(InputImage.fromBitmap(bitmap, 0))
                            .addOnSuccessListener { result.success(it.text) }
                            .addOnFailureListener { result.error("ocr", "无法识别图片", null) }
                            .addOnCompleteListener { reader.close(); bitmap.recycle() }
                    } catch (_: Exception) {
                        runOnUiThread { result.error("ocr", "无法识别图片", null) }
                    }
                }.start()
            }
    }
}
