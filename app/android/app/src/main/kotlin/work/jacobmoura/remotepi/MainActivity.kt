package work.jacobmoura.remotepi

import android.content.ClipData
import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream

// Plan/73 — grava o arquivo baixado do Mac em Downloads e abre depois.
// minSdk 34 ⇒ MediaStore.Downloads não exige permissão de storage.
class MainActivity : FlutterActivity() {
    private val channelName = "remote_pi/downloads"
    private val main = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "save" -> {
                        val name = call.argument<String>("name")
                        val mime = call.argument<String>("mime")
                        val path = call.argument<String>("path")
                        if (name == null || mime == null || path == null) {
                            result.error("bad_args", "name/mime/path required", null)
                            return@setMethodCallHandler
                        }
                        // Cópia de um APK de 100 MB fora da main thread.
                        Thread {
                            try {
                                val uri = saveToDownloads(name, mime, path)
                                main.post { result.success(uri.toString()) }
                            } catch (e: Exception) {
                                main.post { result.error("save_failed", e.message, null) }
                            }
                        }.start()
                    }
                    "open" -> {
                        val uri = call.argument<String>("uri")
                        val mime = call.argument<String>("mime") ?: "*/*"
                        if (uri == null) {
                            result.error("bad_args", "uri required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val parsed = Uri.parse(uri)
                            val intent = Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(parsed, mime)
                                clipData = ClipData.newRawUri("", parsed)
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("open_failed", e.message ?: "no app can open this file", null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun saveToDownloads(name: String, mime: String, path: String): Uri {
        val resolver = applicationContext.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, name)
            put(MediaStore.Downloads.MIME_TYPE, mime)
            put(MediaStore.Downloads.IS_PENDING, 1)
        }
        val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
            ?: throw IllegalStateException("MediaStore insert returned null")
        try {
            resolver.openOutputStream(uri)?.use { out ->
                FileInputStream(File(path)).use { input -> input.copyTo(out, 64 * 1024) }
            } ?: throw IllegalStateException("openOutputStream returned null")
        } catch (e: Exception) {
            resolver.delete(uri, null, null)
            throw e
        }
        val done = ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }
        resolver.update(uri, done, null, null)
        return uri
    }
}
