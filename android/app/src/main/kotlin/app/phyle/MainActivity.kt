package app.phyle

import android.content.ContentValues
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.Settings
import android.view.WindowManager
import android.webkit.MimeTypeMap
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import kotlin.concurrent.thread

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.phyle/android")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "deviceName" -> result.success(
                        Settings.Global.getString(contentResolver, Settings.Global.DEVICE_NAME)
                            ?.takeIf { it.isNotBlank() } ?: Build.MODEL,
                    )
                    "keepScreenOn" -> {
                        if (call.argument<Boolean>("on") == true) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                        result.success(null)
                    }
                    "publishDownload" -> {
                        val source = File(call.argument<String>("path")!!)
                        val name = call.argument<String>("name")!!
                        // Copying a large file must not freeze the UI.
                        thread {
                            val outcome = runCatching { publishDownload(source, name) }
                            runOnUiThread {
                                outcome.fold(
                                    { result.success(it) },
                                    { result.error("publish_failed", it.message, null) },
                                )
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /** Moves [source] to the shared Downloads/Phyle folder. Needs no permission. */
    private fun publishDownload(source: File, name: String): String {
        val downloads = MediaStore.Downloads.EXTERNAL_CONTENT_URI
        val type = MimeTypeMap.getSingleton()
            .getMimeTypeFromExtension(File(name).extension.lowercase())
        val uri = contentResolver.insert(
            downloads,
            ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, name)
                put(MediaStore.Downloads.MIME_TYPE, type ?: "application/octet-stream")
                put(MediaStore.Downloads.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/Phyle")
                put(MediaStore.Downloads.IS_PENDING, 1)
            },
        ) ?: throw IOException("Could not create the file in Downloads")
        try {
            contentResolver.openOutputStream(uri)!!.use { output ->
                source.inputStream().use { it.copyTo(output, 1 shl 20) }
            }
            contentResolver.update(
                uri,
                ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) },
                null,
                null,
            )
        } catch (e: Exception) {
            contentResolver.delete(uri, null, null)
            throw e
        }
        source.delete()
        // MediaStore renames duplicates, so ask what the file is called now.
        val saved = contentResolver.query(
            uri, arrayOf(MediaStore.Downloads.DISPLAY_NAME), null, null, null,
        )?.use { if (it.moveToFirst()) it.getString(0) else null } ?: name
        val folder = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
        return "${folder.path}/Phyle/$saved"
    }
}
