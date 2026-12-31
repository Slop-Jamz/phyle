package app.phyle

import android.Manifest
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.OpenableColumns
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
private const val ASK_NOTIFICATIONS = 7202

class MainActivity : FlutterActivity() {
    private var folderResult: MethodChannel.Result? = null
    private var channel: MethodChannel? = null
    private var dartReady = false
    private val shared = mutableListOf<Map<String, Any?>>()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Reopened from the recent apps, the old intent comes along again.
        val old = intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        if (savedInstanceState == null && !old) takeShared(intent)
    }

    override fun onStart() {
        super.onStart()
        TransferService.refused = false
    }

    /** The app's work ends with its screen, so nothing may claim otherwise. */
    override fun onDestroy() {
        TransferService.onAction = null
        TransferService.hide()
        TransferService.alert(this, null)
        super.onDestroy()
    }

    /** Before Android 12, Back would close the app and end a transfer. */
    override fun popSystemNavigator(): Boolean = moveTaskToBack(true)

    private fun askForNotifications() {
        if (Build.VERSION.SDK_INT < 33) return
        val permission = Manifest.permission.POST_NOTIFICATIONS
        val asked = getSharedPreferences("android", MODE_PRIVATE)
        if (checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED) return
        if (asked.getBoolean("notifications", false)) return
        asked.edit().putBoolean("notifications", true).apply()
        requestPermissions(arrayOf(permission), ASK_NOTIFICATIONS)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        takeShared(intent)
    }

    /** Copies what another app shares: our access to it is only borrowed. */
    private fun takeShared(intent: Intent) {
        intent.action?.takeIf { it.startsWith(ACTION_PREFIX) }?.let {
            shared += mapOf("open" to it.removePrefix(ACTION_PREFIX))
            passOnShared()
            return
        }
        val uris = when (intent.action) {
            Intent.ACTION_SEND ->
                listOfNotNull(intent.getParcelableExtraCompat(Intent.EXTRA_STREAM))
            Intent.ACTION_SEND_MULTIPLE ->
                intent.getParcelableListCompat(Intent.EXTRA_STREAM)
            else -> return
        }.filter { it.scheme == "content" } // never a path into our own files
        val text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
            ?.takeIf { uris.isEmpty() }
        thread {
            val folder = File(cacheDir, "shared/${System.nanoTime()}")
            val paths = uris.mapIndexedNotNull { index, uri ->
                runCatching {
                    val name = File(displayName(uri) ?: "file").name.ifEmpty { "file" }
                    val copy = File(folder, "$index/$name")
                    copy.parentFile!!.mkdirs()
                    contentResolver.openInputStream(uri)!!.use { input ->
                        copy.outputStream().use { input.copyTo(it, 1 shl 20) }
                    }
                    copy.path
                }.getOrNull()
            }
            runOnUiThread {
                if (paths.isNotEmpty() || text != null) {
                    shared += mapOf("paths" to paths, "text" to text)
                    passOnShared()
                }
            }
        }
    }

    private fun passOnShared() {
        if (!dartReady) return
        shared.forEach { channel?.invokeMethod("shared", it) }
        shared.clear()
    }

    private fun displayName(uri: Uri): String? = contentResolver.query(
        uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null,
    )?.use { if (it.moveToFirst()) it.getString(0) else null }

    @Suppress("DEPRECATION")
    private fun Intent.getParcelableExtraCompat(key: String): Uri? =
        getParcelableExtra(key) as? Uri

    @Suppress("DEPRECATION")
    private fun Intent.getParcelableListCompat(key: String): List<Uri> =
        getParcelableArrayListExtra<Uri>(key).orEmpty().filterNotNull()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        dartReady = false
        // Copies made for earlier transfers.
        val old = File(cacheDir, "shared").listFiles().orEmpty()
        thread { old.forEach { it.deleteRecursively() } }
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.phyle/android")
        TransferService.onAction = { name, id ->
            channel?.invokeMethod("action", mapOf("name" to name, "id" to id))
        }
        channel!!.setMethodCallHandler { call, result ->
                when (call.method) {
                    "ready" -> {
                        dartReady = true
                        result.success(null)
                        passOnShared()
                    }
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
                    "running" -> {
                        val status = call.arguments as Map<*, *>?
                        if (status == null) TransferService.hide()
                        else TransferService.show(this, status)
                        result.success(null)
                    }
                    "alert" -> {
                        TransferService.alert(this, call.arguments as Map<*, *>?)
                        result.success(null)
                    }
                    "askForNotifications" -> {
                        askForNotifications()
                        result.success(null)
                    }
                    "openNotificationSettings" -> {
                        startActivity(
                            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                                .putExtra(Settings.EXTRA_APP_PACKAGE, packageName),
                        )
                        result.success(null)
                    }
                    "publishDownload" -> {
                        val source = File(call.argument<String>("path")!!)
                        val name = call.argument<String>("name")!!
                        val folder = call.argument<String>("folder")
                        val sub = call.argument<String>("subfolder")
                        // Copying a large file must not freeze the UI.
                        thread {
                            val outcome = runCatching {
                                if (folder == null) publishDownload(source, name, sub)
                                else publishTo(Uri.parse(folder), source, name, sub)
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
                    "addWidget" -> {
                        val widget = if (call.arguments == "receive") {
                            ReceiveWidget::class.java
                        } else {
                            AllWidget::class.java
                        }
                        // Android asks the user before placing it.
                        result.success(
                            AppWidgetManager.getInstance(this)
                                .requestPinAppWidget(ComponentName(this, widget), null, null),
                        )
                    }
                    "playSound" -> {
                        playSound(call.arguments as String)
                        result.success(true)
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

    /** The folder called [name] in [parent], made if needed. */
    private fun folderIn(tree: Uri, parent: Uri, name: String): Uri {
        contentResolver.query(
            DocumentsContract.buildChildDocumentsUriUsingTree(
                tree, DocumentsContract.getDocumentId(parent),
            ),
            arrayOf(
                DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                DocumentsContract.Document.COLUMN_MIME_TYPE,
            ),
            null, null, null,
        )?.use {
            while (it.moveToNext()) {
                if (it.getString(1) == name &&
                    it.getString(2) == DocumentsContract.Document.MIME_TYPE_DIR
                ) {
                    return DocumentsContract.buildDocumentUriUsingTree(tree, it.getString(0))
                }
            }
        }
        return DocumentsContract.createDocument(
            contentResolver, parent, DocumentsContract.Document.MIME_TYPE_DIR, name,
        ) ?: throw IOException("Could not create $name in the chosen folder")
    }

    /** Moves [source] into a folder the user chose. */
    private fun publishTo(tree: Uri, source: File, name: String, sub: String?): String {
        val type = MimeTypeMap.getSingleton()
            .getMimeTypeFromExtension(File(name).extension.lowercase())
        val parent = sub.orEmpty().split('/').filter { it.isNotEmpty() }.fold(
            DocumentsContract.buildDocumentUriUsingTree(
                tree, DocumentsContract.getTreeDocumentId(tree),
            ),
        ) { at, part -> folderIn(tree, at, part) }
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
        return listOfNotNull(labelOf(tree), sub, saved).joinToString("/")
    }

    /** Moves [source] to the shared Downloads/Phyle folder. Needs no permission. */
    private fun publishDownload(source: File, name: String, sub: String?): String {
        val into = if (sub == null) "Phyle" else "Phyle/$sub"
        val downloads = MediaStore.Downloads.EXTERNAL_CONTENT_URI
        val type = MimeTypeMap.getSingleton()
            .getMimeTypeFromExtension(File(name).extension.lowercase())
        val uri = contentResolver.insert(
            downloads,
            ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, name)
                put(MediaStore.Downloads.MIME_TYPE, type ?: "application/octet-stream")
                put(MediaStore.Downloads.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/$into")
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
        return "${folder.path}/$into/$saved"
    }
}
