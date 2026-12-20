package com.lumosuite.ai_assistant

import io.flutter.embedding.android.FlutterFragmentActivity

import android.graphics.BitmapFactory
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions
import com.google.mlkit.vision.text.japanese.JapaneseTextRecognizerOptions
import com.google.mlkit.vision.text.korean.KoreanTextRecognizerOptions
import com.google.mlkit.nl.translate.Translation
import com.google.mlkit.nl.translate.TranslatorOptions
import com.google.mlkit.nl.translate.TranslateLanguage
import com.google.mlkit.nl.translate.TranslateRemoteModel
import com.google.mlkit.common.model.RemoteModelManager

class MainActivity : FlutterFragmentActivity() {
    private val office = OfficeCalendar(this)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "assistant/notifications")
            .setMethodCallHandler { call, result ->
                if (call.method != "openSettings") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val details = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))
                val opened = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && runCatching {
                    startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                        .putExtra(Settings.EXTRA_APP_PACKAGE, packageName))
                }.isSuccess
                result.success(opened || runCatching { startActivity(details) }.isSuccess)
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "assistant/office")
            .setMethodCallHandler(office)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "assistant/translation")
            .setMethodCallHandler { call, result ->
                if (call.method !in setOf("translate", "availability", "prepare")) {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val source = TranslateLanguage.fromLanguageTag(call.argument<String>("source") ?: "")
                val target = TranslateLanguage.fromLanguageTag(call.argument<String>("target") ?: "")
                val lines = call.argument<List<String>>("lines").orEmpty()
                if (source == null || target == null || source == target ||
                    (call.method == "translate" && (lines.size !in 1..60 || lines.sumOf { it.length } > 4000))) {
                    result.error("languages", "请核对语种和原文", null)
                    return@setMethodCallHandler
                }
                if (call.method == "availability") {
                    RemoteModelManager.getInstance().getDownloadedModels(TranslateRemoteModel::class.java)
                        .addOnSuccessListener { models ->
                            val installed = models.map { it.language }.toSet() + TranslateLanguage.ENGLISH
                            result.success(if (source in installed && target in installed) "installed" else "download")
                        }
                        .addOnFailureListener { result.error("model", "无法读取本机语言包", null) }
                    return@setMethodCallHandler
                }
                val translator = Translation.getClient(TranslatorOptions.Builder()
                    .setSourceLanguage(source).setTargetLanguage(target).build())
                val translated = mutableListOf<String>()
                fun finishError() {
                    translator.close()
                    result.error("model", "翻译失败，请检查网络及语言包", null)
                }
                fun next() {
                    if (translated.size == lines.size) {
                        translator.close()
                        result.success(translated)
                        return
                    }
                    translator.translate(lines[translated.size])
                        .addOnSuccessListener { translated.add(it); next() }
                        .addOnFailureListener { finishError() }
                }
                translator.downloadModelIfNeeded()
                    .addOnSuccessListener {
                        if (call.method == "prepare") {
                            translator.close()
                            result.success(true)
                        } else next()
                    }
                    .addOnFailureListener { finishError() }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "assistant/receipt")
            .setMethodCallHandler { call, result ->
                val lab = call.method == "lab"
                if (call.method != "read" && call.method != "travel" && !lab) {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val travel = call.method == "travel"
                val bytes = if (travel) requireNotNull(call.argument<ByteArray>("bytes")) else call.arguments as ByteArray
                val language = if (travel) call.argument<String>("language") else null
                Thread {
                    try {
                        val options = BitmapFactory.Options().apply {
                            inJustDecodeBounds = true
                            inSampleSize = 1
                        }
                        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
                        require(options.outWidth > 0 && options.outHeight > 0)
                        while (maxOf(options.outWidth, options.outHeight) / options.inSampleSize > 4096) {
                            options.inSampleSize *= 2
                        }
                        options.inJustDecodeBounds = false
                        val bitmap = requireNotNull(BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options))
                        val reader = when (language) {
                            "ja" -> TextRecognition.getClient(JapaneseTextRecognizerOptions.Builder().build())
                            "ko" -> TextRecognition.getClient(KoreanTextRecognizerOptions.Builder().build())
                            else -> TextRecognition.getClient(ChineseTextRecognizerOptions.Builder().build())
                        }
                        reader.process(InputImage.fromBitmap(bitmap, 0))
                            .addOnSuccessListener { page ->
                                if (lab) {
                                    result.success(page.textBlocks.flatMap { block ->
                                        block.lines.mapNotNull { line ->
                                            line.boundingBox?.let { box ->
                                                listOf(line.text, box.left, box.exactCenterY(), box.height())
                                            }
                                        }
                                    })
                                } else {
                                    result.success(page.text)
                                }
                            }
                            .addOnFailureListener { result.error("ocr", "无法识别图片", null) }
                            .addOnCompleteListener { reader.close(); bitmap.recycle() }
                    } catch (_: Exception) {
                        runOnUiThread { result.error("ocr", "无法识别图片", null) }
                    }
                }.start()
            }
    }
}
