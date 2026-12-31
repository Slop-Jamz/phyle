package app.phyle

import android.content.ContentValues
import android.content.Intent
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.Settings
import android.view.WindowManager
import android.webkit.MimeTypeMap
import io.flutter.FlutterInjector
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import kotlin.concurrent.thread

private const val CHOOSE_FOLDER = 7201

class MainActivity : FlutterActivity() {
    private var folderResult: MethodChannel.Result? = null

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
                        val folder = call.argument<String>("folder")
                        // Copying a large file must not freeze the UI.
                        thread {
                            val outcome = runCatching {
                                if (folder == null) publishDownload(source, name)
                                else publishTo(Uri.parse(folder), source, name)
                            }
                            runOnUiThread {
                                outcome.fold(
                                    { result.success(it) },
                                    { result.error("publish_failed", it.message, null) },
                                )
                            }
                        }
                    }
                    "chooseFolder" -> {
                        folderResult?.success(null)
                        folderResult = result
                        try {
                            @Suppress("DEPRECATION")
                            startActivityForResult(
                                Intent(Intent.ACTION_OPEN_DOCUMENT_TREE), CHOOSE_FOLDER,
                            )
                        } catch (e: Exception) { // no file manager
                            folderResult = null
                            result.error("choose_failed", e.message, null)
                        }
                    }
                    "playSound" -> {
                        playSound(call.arguments as String)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    @Deprecated("The replacement needs another activity class")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != CHOOSE_FOLDER) {
            @Suppress("DEPRECATION")
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val result = folderResult
        folderResult = null
        val tree = data?.data?.takeIf { resultCode == RESULT_OK }
        if (tree == null) {
            result?.success(null)
            return
        }
        // Keeps working after a restart.
        contentResolver.takePersistableUriPermission(
            tree,
            Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
        )
        result?.success(mapOf("uri" to tree.toString(), "label" to labelOf(tree)))
    }

    /** "primary:Music/Phone" is shown as "Music/Phone". */
    private fun labelOf(tree: Uri): String =
        DocumentsContract.getTreeDocumentId(tree).substringAfter(':')
            .ifEmpty { "The chosen folder" }

    /** As a notification, so silent mode is respected. */
    private fun playSound(asset: String) {
        val key = FlutterInjector.instance().flutterLoader().getLookupKeyForAsset(asset)
        val player = MediaPlayer()
        try {
            assets.openFd(key).use { player.setDataSource(it) }
            player.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_NOTIFICATION_EVENT)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build(),
            )
            player.setOnCompletionListener { it.release() }
            player.prepare()
            player.start()
        } catch (e: Exception) {
            player.release()
            throw e
        }
    }

    /** Moves [source] into a folder the user chose. */
    private fun publishTo(tree: Uri, source: File, name: String): String {
        val type = MimeTypeMap.getSingleton()
            .getMimeTypeFromExtension(File(name).extension.lowercase())
        val parent = DocumentsContract.buildDocumentUriUsingTree(
            tree, DocumentsContract.getTreeDocumentId(tree),
        )
        val file = DocumentsContract.createDocument(
            contentResolver, parent, type ?: "application/octet-stream", name,
        ) ?: throw IOException("Could not create the file in the chosen folder")
        try {
            contentResolver.openOutputStream(file)!!.use { output ->
                source.inputStream().use { it.copyTo(output, 1 shl 20) }
            }
        } catch (e: Exception) {
            runCatching { DocumentsContract.deleteDocument(contentResolver, file) }
            throw e
        }
        source.delete()
        // Duplicates are renamed, so ask what the file is called now.
        val saved = contentResolver.query(
            file, arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME), null, null, null,
        )?.use { if (it.moveToFirst()) it.getString(0) else null } ?: name
        return "${labelOf(tree)}/$saved"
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
