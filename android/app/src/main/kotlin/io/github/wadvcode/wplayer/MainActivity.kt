package io.github.wadvcode.wplayer

import android.Manifest
import android.app.Activity
import android.content.ClipData
import android.content.ContentUris
import android.content.Intent
import android.content.pm.PackageManager
import android.media.MediaMetadataRetriever
import android.media.audiofx.BassBoost
import android.media.audiofx.Equalizer
import android.media.audiofx.PresetReverb
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.Locale
import java.util.concurrent.Executors

/**
 * wPlayer 主 Activity。
 * audio_service 要求 Activity 继承 AudioServiceActivity；同时在这里注册：
 *  - 系统媒体库 MethodChannel（io.github.wadvcode.wplayer/media_store）：运行时权限 + MediaStore.Audio 查询；
 *  - SAF 目录/文件选择与遍历通道（io.github.wadvcode.wplayer/folder）：ACTION_OPEN_DOCUMENT_TREE + persistable 权限，
 *    DocumentsContract/DocumentFile 递归扫描 + MediaMetadataRetriever 读标签；
 *  - Android AudioFx 系统均衡器 / BassBoost / PresetReverb MethodChannel（io.github.wadvcode.wplayer/equalizer）；
 *  - 文件删除与系统分享 MethodChannel（io.github.wadvcode.wplayer/files）。
 */
class MainActivity : AudioServiceActivity() {
    // SAF 选择目录（移动端 Android 6+ / minSdk 24 恒为 true，保留分支以便将来兼容）
    private val isSafSupported: Boolean
        get() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP

    private val ioExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var equalizer: Equalizer? = null
    private var bassBoost: BassBoost? = null
    private var bassStrengthValue: Short = 0
    private var presetReverb: PresetReverb? = null
    private var permissionResult: MethodChannel.Result? = null
    private var folderPickResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        registerMediaStoreChannel(flutterEngine)
        registerFolderChannel(flutterEngine)
        registerEqualizerChannel(flutterEngine)
        registerFileChannel(flutterEngine)
    }

    // ---------------------------------------------------------------- Files (delete / share)

    private fun registerFileChannel(flutterEngine: FlutterEngine) {
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "io.github.wadvcode.wplayer/files"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "deleteFile" -> {
                    val path = call.argument<String>("path")
                    if (path.isNullOrBlank()) {
                        result.success(mapOf("ok" to false, "error" to "BAD_ARGS", "message" to "缺少文件路径"))
                    } else {
                        ioExecutor.execute {
                            val res = deleteAudioFile(path)
                            mainHandler.post { result.success(res) }
                        }
                    }
                }
                "missingPaths" -> {
                    val paths = call.argument<List<String>>("paths") ?: emptyList()
                    ioExecutor.execute {
                        val missing = ArrayList<String>()
                        for (p in paths) {
                            val trimmed = p.trim()
                            if (trimmed.isNotEmpty() && !audioFileExists(trimmed)) {
                                missing.add(p)
                            }
                        }
                        mainHandler.post { result.success(missing) }
                    }
                }
                "share" -> {
                    val paths = call.argument<List<String>>("paths") ?: emptyList()
                    val text = call.argument<String>("text") ?: ""
                    shareAudio(paths, text, result)
                }
                else -> result.notImplemented()
            }
        }
    }

    /**
     * 真正删除手机上的音频文件：
     *  - `content://media/...`（MediaStore）：ContentResolver.delete；
     *  - 其它 `content://`（SAF 文档）：DocumentsContract.deleteDocument；
     *  - 本地路径：先直接删除文件；失败时再尝试通过 MediaStore 按 DATA 匹配删除（Android 11+ 分区存储）。
     * 返回 `{ok, error, message}`；无权限时 error = PERMISSION_DENIED。
     */
    private fun deleteAudioFile(rawPath: String): Map<String, Any?> {
        val path = rawPath.trim()
        return try {
            when {
                path.startsWith("content://") -> {
                    val uri = Uri.parse(path)
                    val authority = uri.authority ?: ""
                    val deleted: Int = if (authority.startsWith("media")) {
                        try {
                            contentResolver.delete(uri, null, null)
                        } catch (e: SecurityException) {
                            -2
                        }
                    } else {
                        try {
                            if (DocumentsContract.deleteDocument(contentResolver, uri)) 1 else 0
                        } catch (e: SecurityException) {
                            -2
                        }
                    }
                    when {
                        deleted > 0 -> mapOf("ok" to true)
                        deleted == -2 -> mapOf("ok" to false, "error" to "PERMISSION_DENIED", "message" to "没有删除该文件的权限")
                        else -> mapOf("ok" to false, "error" to "DELETE_FAILED", "message" to "系统未能删除该文件（可能已被移动或提供方只读）")
                    }
                }
                else -> {
                    val local = if (path.startsWith("file://")) Uri.parse(path).path ?: path else path
                    val file = java.io.File(local)
                    if (!file.exists()) {
                        mapOf("ok" to false, "error" to "NOT_FOUND", "message" to "文件不存在或已被移动")
                    } else if (file.delete()) {
                        mapOf("ok" to true)
                    } else {
                        // 分区存储下直接删文件可能失败：尝试按 DATA 匹配 MediaStore 再删。
                        val byMediaStore = deleteViaMediaStore(local)
                        if (byMediaStore) {
                            mapOf("ok" to true)
                        } else {
                            mapOf("ok" to false, "error" to "PERMISSION_DENIED", "message" to "没有删除该文件的权限")
                        }
                    }
                }
            }
        } catch (e: SecurityException) {
            mapOf("ok" to false, "error" to "PERMISSION_DENIED", "message" to (e.message ?: "没有删除该文件的权限"))
        } catch (e: Exception) {
            mapOf("ok" to false, "error" to "DELETE_FAILED", "message" to (e.message ?: "删除失败"))
        }
    }

    /**
     * 启动校验用：判断音频文件是否仍然存在。
     *  - `content://`：尝试以只读方式打开；FileNotFoundException 视为不存在，
     *    权限/提供方异常时保守返回 true（避免误删）；
     *  - 本地路径 / `file://`：无读取权限时保守返回 true，否则用 File.exists()。
     */
    private fun audioFileExists(rawPath: String): Boolean {
        val path = rawPath.trim()
        if (path.isEmpty()) return false
        return try {
            if (path.startsWith("content://")) {
                val uri = Uri.parse(path)
                try {
                    val afd = contentResolver.openAssetFileDescriptor(uri, "r")
                    if (afd == null) false else {
                        try {
                            afd.close()
                        } catch (_: Exception) {}
                        true
                    }
                } catch (e: java.io.FileNotFoundException) {
                    false
                } catch (e: SecurityException) {
                    true
                } catch (e: Exception) {
                    true
                }
            } else {
                if (!hasAudioPermission()) return true
                val local = if (path.startsWith("file://")) Uri.parse(path).path ?: path else path
                java.io.File(local).exists()
            }
        } catch (e: SecurityException) {
            true
        } catch (e: Exception) {
            true
        }
    }

    private fun deleteViaMediaStore(path: String): Boolean {
        return try {
            var deleted = false
            contentResolver.query(
                MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
                arrayOf(MediaStore.Audio.Media._ID),
                "${MediaStore.Audio.Media.DATA} = ?",
                arrayOf(path),
                null
            )?.use { c ->
                if (c.moveToFirst()) {
                    val id = c.getLong(0)
                    val uri = ContentUris.withAppendedId(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, id)
                    deleted = contentResolver.delete(uri, null, null) > 0
                }
            }
            deleted || !java.io.File(path).exists()
        } catch (e: Exception) {
            false
        }
    }

    /**
     * 调起系统分享面板：优先分享音频文件本身（本地路径经 FileProvider 授权，content:// 直接授权读），
     * 没有任何可分享文件时回退为分享文本（标题 - 歌手）。
     */
    private fun shareAudio(paths: List<String>, text: String, result: MethodChannel.Result) {
        fun buildTextIntent(): Intent = Intent(Intent.ACTION_SEND).apply {
            type = "text/plain"
            putExtra(Intent.EXTRA_TEXT, text)
        }
        try {
            val uris = ArrayList<Uri>()
            val mimeTypes = LinkedHashSet<String>()
            for (raw in paths) {
                val path = raw.trim()
                if (path.isEmpty()) continue
                val uri: Uri? = try {
                    when {
                        path.startsWith("content://") -> Uri.parse(path)
                        path.startsWith("file://") -> {
                            val f = java.io.File(Uri.parse(path).path ?: "")
                            if (f.isFile) FileProvider.getUriForFile(this, "$packageName.fileprovider", f) else null
                        }
                        else -> {
                            val f = java.io.File(path)
                            if (f.isFile) FileProvider.getUriForFile(this, "$packageName.fileprovider", f) else null
                        }
                    }
                } catch (e: Exception) {
                    null
                }
                if (uri != null) {
                    uris.add(uri)
                    mimeTypes.add(contentResolver.getType(uri) ?: guessAudioMime(path))
                }
            }
            val send: Intent
            val usedFiles: Boolean
            if (uris.isNotEmpty()) {
                usedFiles = true
                val mime = if (mimeTypes.size == 1) mimeTypes.first() else "audio/*"
                send = if (uris.size == 1) {
                    Intent(Intent.ACTION_SEND).apply {
                        type = mime
                        putExtra(Intent.EXTRA_STREAM, uris[0])
                    }
                } else {
                    Intent(Intent.ACTION_SEND_MULTIPLE).apply {
                        type = mime
                        putParcelableArrayListExtra(Intent.EXTRA_STREAM, uris)
                    }
                }
                send.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                send.clipData = ClipData.newUri(contentResolver, "audio", uris[0]).apply {
                    for (i in 1 until uris.size) addItem(ClipData.Item(uris[i]))
                }
            } else {
                usedFiles = false
                send = buildTextIntent()
            }
            val chooser = Intent.createChooser(send, "分享").apply {
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(chooser)
            result.success(mapOf("shared" to true, "usedFiles" to usedFiles))
        } catch (e: Exception) {
            try {
                startActivity(Intent.createChooser(buildTextIntent(), "分享"))
                result.success(mapOf("shared" to true, "usedFiles" to false))
            } catch (e2: Exception) {
                result.success(
                    mapOf(
                        "shared" to false,
                        "usedFiles" to false,
                        "message" to (e2.message ?: "无法调起系统分享")
                    )
                )
            }
        }
    }

    private fun guessAudioMime(path: String): String {
        val ext = path.substringAfterLast('?').substringAfterLast('.', "").lowercase(Locale.ROOT)
        return when (ext) {
            "mp3" -> "audio/mpeg"
            "flac" -> "audio/flac"
            "m4a" -> "audio/mp4"
            "aac" -> "audio/aac"
            "ogg" -> "audio/ogg"
            "opus" -> "audio/opus"
            "wav" -> "audio/wav"
            "wma" -> "audio/x-ms-wma"
            "ape" -> "audio/x-ape"
            else -> "audio/*"
        }
    }

    // ---------------------------------------------------------------- MediaStore

    private fun registerMediaStoreChannel(flutterEngine: FlutterEngine) {
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "io.github.wadvcode.wplayer/media_store"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "permissionsStatus" -> result.success(hasAudioPermission())
                "permissionsRequest" -> requestAudioPermission(result)
                "permissionsPermanentlyDenied" -> result.success(isPermanentlyDenied())
                "openAppSettings" -> result.success(openAppSettings())
                "querySongs" -> querySongs(result)
                "readArtwork" -> readArtwork(call.argument<String>("uri"), result)
                else -> result.notImplemented()
            }
        }
    }

    private fun audioReadPermission(): String =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            Manifest.permission.READ_MEDIA_AUDIO
        } else {
            Manifest.permission.READ_EXTERNAL_STORAGE
        }

    private fun hasAudioPermission(): Boolean =
        ContextCompat.checkSelfPermission(this, audioReadPermission()) ==
                PackageManager.PERMISSION_GRANTED

    private fun isPermanentlyDenied(): Boolean {
        if (hasAudioPermission()) return false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            return !ActivityCompat.shouldShowRequestPermissionRationale(this, audioReadPermission())
        }
        return false
    }

    private fun openAppSettings(): Boolean {
        return try {
            val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                data = Uri.fromParts("package", packageName, null)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            true
        } catch (e: Exception) {
            false
        }
    }

    private fun requestAudioPermission(result: MethodChannel.Result) {
        if (hasAudioPermission()) {
            result.success(true)
            return
        }
        val pending = permissionResult
        if (pending != null) {
            // 上一次请求还在等待用户应答（例如旋转屏幕后再次调用），先回绝旧的。
            pending.success(false)
        }
        permissionResult = result
        ActivityCompat.requestPermissions(this, arrayOf(audioReadPermission()), REQ_AUDIO_PERMISSION)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_AUDIO_PERMISSION) {
            val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            val callback = permissionResult
            permissionResult = null
            callback?.success(granted)
        }
    }

    /**
     * 查询 MediaStore.Audio.Media（外部存储），按标题升序。
     * 返回字段：id / title / artist / album / albumId / duration(ms) / data(绝对路径) / track / artworkUri。
     */
    private fun querySongs(result: MethodChannel.Result) {
        if (!hasAudioPermission()) {
            result.success(emptyList<Map<String, Any?>>())
            return
        }
        try {
            val collection: Uri = MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
            // 低版本 MediaStore 不提供部分标签列（ALBUM_ARTIST / GENRE / COMPOSER 等自 API 30 才有，
            // SAMPLERATE 更晚），按系统版本渐进拼投影，读取时再用 getColumnIndex 容错。
            val projection = mutableListOf(
                MediaStore.Audio.Media._ID,
                MediaStore.Audio.Media.TITLE,
                MediaStore.Audio.Media.ARTIST,
                MediaStore.Audio.Media.ALBUM,
                MediaStore.Audio.Media.ALBUM_ID,
                MediaStore.Audio.Media.DURATION,
                MediaStore.Audio.Media.DATA,
                MediaStore.Audio.Media.TRACK,
                MediaStore.Audio.Media.YEAR
            )
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                projection.add(MediaStore.Audio.Media.ALBUM_ARTIST)
                projection.add(MediaStore.Audio.Media.GENRE)
                projection.add(MediaStore.Audio.Media.COMPOSER)
                projection.add(MediaStore.Audio.Media.DISC_NUMBER)
                projection.add(MediaStore.Audio.Media.BITRATE)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.BAKLAVA) {
                projection.add(MediaStore.Audio.AudioColumns.SAMPLERATE)
            }
            val selection = "${MediaStore.Audio.Media.IS_MUSIC} != 0"
            val sortOrder = "${MediaStore.Audio.Media.TITLE} COLLATE NOCASE ASC"
            val songs = ArrayList<Map<String, Any?>>()
            contentResolver.query(collection, projection.toTypedArray(), selection, null, sortOrder)?.use { cursor ->
                val idCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media._ID)
                val titleCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.TITLE)
                val artistCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ARTIST)
                val albumCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ALBUM)
                val albumIdCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ALBUM_ID)
                val durationCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DURATION)
                val dataCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DATA)
                val trackCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.TRACK)
                val yearCol = cursor.getColumnIndex(MediaStore.Audio.Media.YEAR)
                val albumArtistCol = cursor.getColumnIndex(MediaStore.Audio.Media.ALBUM_ARTIST)
                val genreCol = cursor.getColumnIndex(MediaStore.Audio.Media.GENRE)
                val composerCol = cursor.getColumnIndex(MediaStore.Audio.Media.COMPOSER)
                val discCol = cursor.getColumnIndex(MediaStore.Audio.Media.DISC_NUMBER)
                val bitrateCol = cursor.getColumnIndex(MediaStore.Audio.Media.BITRATE)
                val sampleRateCol = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.BAKLAVA)
                    cursor.getColumnIndex(MediaStore.Audio.AudioColumns.SAMPLERATE) else -1
                fun textAt(index: Int): String? =
                    if (index >= 0 && !cursor.isNull(index)) {
                        cursor.getString(index)?.trim()?.takeIf { it.isNotEmpty() }
                    } else null
                fun intAt(index: Int): Int? =
                    if (index >= 0 && !cursor.isNull(index)) cursor.getInt(index).takeIf { it > 0 } else null
                while (cursor.moveToNext()) {
                    val id = cursor.getLong(idCol)
                    val albumId = cursor.getLong(albumIdCol)
                    val artworkUri = ContentUris.withAppendedId(
                        ARTWORK_URI,
                        albumId
                    ).toString()
                    songs.add(
                        hashMapOf(
                            "id" to id,
                            "title" to cursor.getString(titleCol),
                            "artist" to cursor.getString(artistCol),
                            "album" to cursor.getString(albumCol),
                            "albumId" to albumId,
                            "duration" to cursor.getLong(durationCol),
                            "data" to cursor.getString(dataCol),
                            "track" to cursor.getInt(trackCol),
                            "artworkUri" to artworkUri,
                            "albumArtist" to textAt(albumArtistCol),
                            "genre" to textAt(genreCol),
                            "year" to intAt(yearCol),
                            "discNumber" to intAt(discCol),
                            "composer" to textAt(composerCol),
                            "bitrate" to intAt(bitrateCol),
                            "sampleRate" to intAt(sampleRateCol)
                        )
                    )
                    if (songs.size >= MAX_SONGS) break
                }
            }
            result.success(songs)
        } catch (e: Exception) {
            result.error("MEDIA_STORE_ERROR", e.message, null)
        }
    }

    /**
     * 读取 `content://` 封面（MediaStore 专辑封面 / 外部 ContentProvider）或本地封面文件字节，
     * 供 Dart 侧 `ArtworkImageProvider` 解码展示。读不到返回 null（UI 回退占位图）。
     */
    private fun readArtwork(uriString: String?, result: MethodChannel.Result) {
        if (uriString.isNullOrBlank()) {
            result.success(null)
            return
        }
        ioExecutor.execute {
            try {
                val bytes: ByteArray? = if (uriString.startsWith("content://")) {
                    contentResolver.openInputStream(Uri.parse(uriString))?.use { it.readBytes() }
                } else {
                    val f = java.io.File(if (uriString.startsWith("file://")) Uri.parse(uriString).path ?: "" else uriString)
                    if (f.isFile) f.readBytes() else null
                }
                mainHandler.post {
                    if (bytes != null && bytes.isNotEmpty()) result.success(bytes) else result.success(null)
                }
            } catch (e: Exception) {
                mainHandler.post { result.success(null) }
            }
        }
    }

    // ---------------------------------------------------------------- SAF folder / files

    private fun registerFolderChannel(flutterEngine: FlutterEngine) {
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "io.github.wadvcode.wplayer/folder"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "pickAndScanTree" -> pickAndScanTree(result)
                "pickAudioDocuments" -> pickAudioDocuments(result)
                "scanTree" -> {
                    val uri = call.argument<String>("uri")
                    if (uri.isNullOrBlank()) {
                        result.error("BAD_ARGS", "缺少目录 URI", null)
                    } else {
                        scanTreeUriAsync(Uri.parse(uri), result)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun pickAndScanTree(result: MethodChannel.Result) {
        if (!isSafSupported) {
            result.error("UNSUPPORTED", "当前系统不支持选择文件夹", null)
            return
        }
        val pending = folderPickResult
        if (pending != null) pending.error("CANCELED", "新的选择请求已开始", null)
        folderPickResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                        Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
            )
        }
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, REQ_PICK_TREE)
        } catch (e: Exception) {
            folderPickResult = null
            result.error("UNAVAILABLE", e.message, null)
        }
    }

    private fun pickAudioDocuments(result: MethodChannel.Result) {
        val pending = folderPickResult
        if (pending != null) pending.error("CANCELED", "新的选择请求已开始", null)
        folderPickResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "audio/*"
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                        Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
            )
        }
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, REQ_PICK_DOCUMENTS)
        } catch (e: Exception) {
            folderPickResult = null
            result.error("UNAVAILABLE", e.message, null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQ_PICK_TREE && requestCode != REQ_PICK_DOCUMENTS) return
        val callback = folderPickResult ?: return
        folderPickResult = null
        if (resultCode != Activity.RESULT_OK || data == null) {
            callback.success(null)
            return
        }
        if (requestCode == REQ_PICK_TREE) {
            val treeUri = data.data
            if (treeUri == null) {
                callback.success(null)
                return
            }
            try {
                val flags = data.flags and
                        (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                contentResolver.takePersistableUriPermission(
                    treeUri,
                    flags and Intent.FLAG_GRANT_READ_URI_PERMISSION
                )
            } catch (e: SecurityException) {
                // 有些提供方不支持持久化；本次会话内仍可读取，继续扫描。
            }
            scanTreeAsync(treeUri, callback)
        } else {
            val uris = ArrayList<Uri>()
            val clip = data.clipData
            if (clip != null) {
                for (i in 0 until clip.itemCount) uris.add(clip.getItemAt(i).uri)
            } else {
                data.data?.let { uris.add(it) }
            }
            if (uris.isEmpty()) {
                // 用户在 system picker 设了类型过滤但未选中任何文档。
                callback.success(null)
                return
            }
            scanDocumentsAsync(uris, callback)
        }
    }

    private fun scanTreeAsync(treeUri: Uri, callback: MethodChannel.Result) {
        scanTreeUriAsync(treeUri, callback)
    }

    /**
     * 重新遍历一个已获持久读权限的 tree URI（不弹系统选择器），返回与 pickAndScanTree 相同格式。
     * 目录不可读 / 权限被撤销时返回 null，由 Dart 侧从“已保存目录”中移除。
     */
    private fun scanTreeUriAsync(treeUri: Uri, callback: MethodChannel.Result) {
        ioExecutor.execute {
            try {
                val rootDocId = DocumentsContract.getTreeDocumentId(treeUri)
                val rootUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, rootDocId)
                val entries = ArrayList<Map<String, Any?>>()
                val visited = HashSet<String>()
                walkDocumentTree(treeUri, rootDocId, rootUri, "$rootDocId/", visited, entries)
                val payload = hashMapOf<String, Any?>(
                    "uri" to treeUri.toString(),
                    "entries" to entries
                )
                mainHandler.post { callback.success(payload) }
            } catch (e: SecurityException) {
                mainHandler.post {
                    if (e.message?.contains("Permission", ignoreCase = true) == true) {
                        callback.success(null)
                    } else {
                        callback.error("PERMISSION_DENIED", e.message, null)
                    }
                }
            } catch (e: Exception) {
                mainHandler.post { callback.error("SCAN_FAILED", e.message, null) }
            }
        }
    }

    private fun scanDocumentsAsync(uris: List<Uri>, callback: MethodChannel.Result) {
        ioExecutor.execute {
            try {
                val entries = ArrayList<Map<String, Any?>>()
                for (uri in uris) {
                    try {
                        contentResolver.takePersistableUriPermission(
                            uri, Intent.FLAG_GRANT_READ_URI_PERMISSION
                        )
                    } catch (e: SecurityException) {
                        // 不支持持久化权限时忽略，当前会话内仍可读取。
                    }
                    if (!isAudioDocument(uri)) continue
                    entries.add(readAudioEntry(uri, uri, ""))
                }
                val payload = hashMapOf<String, Any?>(
                    "uri" to null,
                    "entries" to entries
                )
                mainHandler.post { callback.success(payload) }
            } catch (e: Exception) {
                mainHandler.post { callback.error("READ_FAILED", e.message, null) }
            }
        }
    }

    /** 判断文档是否为受支持的音频（按文件名扩展名；空则看 MIME 是否 audio 类型）。 */
    private fun isAudioDocument(uri: Uri): Boolean {
        val name = displayName(uri) ?: ""
        val ext = name.substringAfterLast('.', "").lowercase(Locale.ROOT)
        if (ext.isNotEmpty()) return ext in SUPPORTED_AUDIO_EXTENSIONS
        return contentResolver.getType(uri)?.startsWith("audio/") == true
    }

    /**
     * 用 DocumentsContract 递归遍历选中的 tree URI（不依赖 java.io.File.listFiles，
     * Android 13+ 上 U 盘 / 部分目录可直接读取），跳过隐藏目录与空/循环目录。
     */
    private fun walkDocumentTree(
        treeUri: Uri,
        docId: String,
        docUri: Uri,
        relativePrefix: String,
        visited: MutableSet<String>,
        out: MutableList<Map<String, Any?>>
    ) {
        if (out.size >= MAX_SAF_ENTRIES || !visited.add(docId)) return
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, docId)
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE
        )
        try {
            contentResolver.query(childrenUri, projection, null, null, null)?.use { cursor ->
                if (!cursor.moveToFirst()) return
                val idCol = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
                val nameCol = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
                val mimeCol = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
                do {
                    if (out.size >= MAX_SAF_ENTRIES) break
                    val childId = cursor.getString(idCol) ?: continue
                    val name = cursor.getString(nameCol) ?: ""
                    val mime = cursor.getString(mimeCol) ?: ""
                    if (name.startsWith(".")) continue
                    val childUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, childId)
                    if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                        if (relativePrefix.count { it == '/' } >= MAX_SAF_DIR_DEPTH) continue
                        walkDocumentTree(
                            treeUri,
                            childId,
                            childUri,
                            "$relativePrefix$name/",
                            visited,
                            out
                        )
                    } else {
                        val ext = name.substringAfterLast('.', "").lowercase(Locale.ROOT)
                        if (ext in SUPPORTED_AUDIO_EXTENSIONS) {
                            out.add(readAudioEntry(treeUri, childUri, "$relativePrefix$name"))
                        }
                    }
                } while (cursor.moveToNext())
            }
        } catch (e: Exception) {
            // 单个子目录查询失败不影响其它目录。
        }
    }

    /**
     * 读取一个文档的元数据。先尝试映射真实文件路径（MediaStore 能索引、可播放），
     * 否则使用 content URI。标签优先 MediaMetadataRetriever，失败时标题回退为文件名。
     */
    private fun readAudioEntry(treeUri: Uri, docUri: Uri, relativePath: String): Map<String, Any?> {
        val name = displayName(docUri)?.takeIf { it.isNotEmpty() }
            ?: relativePath.substringAfterLast('/')
        val titleFromFile = name.substringBeforeLast('.', name)
        val realPath = runCatching { toRealPath(treeUri, docUri) }.getOrNull()
        val path = realPath ?: docUri.toString()
        val entry = hashMapOf<String, Any?>(
            "path" to path,
            "title" to titleFromFile,
            "duration" to null,
            "artist" to null,
            "album" to null,
            "track" to null
        )
        val retriever = MediaMetadataRetriever()
        try {
            if (realPath != null) retriever.setDataSource(realPath) else retriever.setDataSource(this, docUri)
            entry["title"] = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_TITLE)
                ?.takeIf { it.isNotBlank() } ?: titleFromFile
            entry["artist"] = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ARTIST)
                ?.takeIf { it.isNotBlank() }
            entry["album"] = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ALBUM)
                ?.takeIf { it.isNotBlank() }
            fun meta(key: Int): String? = runCatching {
                retriever.extractMetadata(key)?.trim()?.takeIf { it.isNotEmpty() }
            }.getOrNull()
            val trackRaw = meta(MediaMetadataRetriever.METADATA_KEY_CD_TRACK_NUMBER)
            entry["track"] = trackRaw?.substringBefore('/')?.trim()?.toIntOrNull()
            entry["trackTotal"] = meta(MediaMetadataRetriever.METADATA_KEY_NUM_TRACKS)?.toIntOrNull()
                ?: trackRaw?.substringAfter('/', "")?.trim()?.toIntOrNull()
            entry["duration"] = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                ?.toLongOrNull()
            entry["albumArtist"] = meta(MediaMetadataRetriever.METADATA_KEY_ALBUMARTIST)
            entry["genre"] = meta(MediaMetadataRetriever.METADATA_KEY_GENRE)
            entry["year"] = meta(MediaMetadataRetriever.METADATA_KEY_YEAR)
                ?.let { Regex("(\\d{4})").find(it)?.groupValues?.getOrNull(1)?.toIntOrNull() }
            entry["discNumber"] = meta(MediaMetadataRetriever.METADATA_KEY_DISC_NUMBER)
                ?.substringBefore('/')?.trim()?.toIntOrNull()
            entry["composer"] = meta(MediaMetadataRetriever.METADATA_KEY_COMPOSER)
                ?: meta(MediaMetadataRetriever.METADATA_KEY_WRITER)
            entry["bitrate"] = meta(MediaMetadataRetriever.METADATA_KEY_BITRATE)?.toIntOrNull()
            entry["sampleRate"] = meta(MediaMetadataRetriever.METADATA_KEY_SAMPLERATE)?.toIntOrNull()

            // 内嵌封面：写入 cacheDir/artwork/<path hash>.<ext>，避免每次扫描重复解码。
            val picture = runCatching { retriever.embeddedPicture }.getOrNull()
            if (picture != null && picture.isNotEmpty()) {
                val ext = when {
                    picture.size > 8 && picture[0] == 0x89.toByte() && picture[1] == 0x50.toByte() -> "png"
                    picture.size > 12 && picture[0] == 0x52.toByte() && picture[1] == 0x49.toByte() &&
                            picture[8] == 0x57.toByte() -> "webp"
                    else -> "jpg"
                }
                val artDir = java.io.File(cacheDir, "artwork")
                if (artDir.isDirectory || artDir.mkdirs()) {
                    val out = java.io.File(artDir, "${Integer.toHexString(path.hashCode())}.$ext")
                    out.writeBytes(picture)
                    entry["artworkUri"] = out.absolutePath
                }
            }
        } catch (e: Exception) {
            // 无标签/格式不识别的文件仍以文件名入库。
        } finally {
            runCatching { retriever.release() }
        }
        return entry
    }

    private fun displayName(uri: Uri): String? {
        return try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) c.getString(0) else null
            }
        } catch (e: Exception) {
            null
        }
    }

    /**
     * 把 SAF 文档映射为公共存储上的真实路径：DocumentsProvider 的 documentId 形如
     * `primary:Music/xxx` 或 `1234-5678:xxx`；只有 externalstorage 提供方且映射后的
     * 文件确实存在时才返回，否则返回 null（由调用方使用 content URI）。
     */
    private fun toRealPath(treeUri: Uri, docUri: Uri): String? {
        val treeDocId: String? = try {
            DocumentsContract.getTreeDocumentId(treeUri)
        } catch (e: Exception) {
            null
        }
        val treeAuthority = treeUri.authority ?: return null
        if (treeAuthority != "com.android.externalstorage.documents") return null
        val docId = try {
            DocumentsContract.getDocumentId(docUri)
        } catch (e: Exception) {
            return null
        }
        val volumeAndPath = docId.substringAfter(':', "")
        val treeVolume = treeDocId?.substringBefore(':') ?: return null
        val volumeRoot = when {
            treeVolume.equals("primary", ignoreCase = true) ->
                "/storage/emulated/0"
            treeVolume.equals("home", ignoreCase = true) ->
                "/storage/emulated/0/Documents"
            else ->
                "/storage/$treeVolume"
        }
        val candidate = if (volumeAndPath.isEmpty()) volumeRoot else "$volumeRoot/$volumeAndPath"
        return if (java.io.File(candidate).isFile) candidate else null
    }

    // ---------------------------------------------------------------- Equalizer

    private fun registerEqualizerChannel(flutterEngine: FlutterEngine) {
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "io.github.wadvcode.wplayer/equalizer"
        ).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    // ---- B 档增强：BassBoost / PresetReverb（设备不支持时返回默认值） ----
                    "bassStrength" -> result.success(if (ensureBassBoost() == null) 0 else bassStrengthValue.toInt())
                    "setBassStrength" -> {
                        val bb = ensureBassBoost()
                        if (bb == null) {
                            result.success(false)
                        } else {
                            val strength = (call.argument<Int>("strength") ?: 0).coerceIn(0, 1000)
                            bb.setStrength(strength.toShort())
                            bassStrengthValue = strength.toShort()
                            result.success(true)
                        }
                    }
                    "bassEnabled" -> result.success(ensureBassBoost()?.enabled ?: false)
                    "setBassEnabled" -> {
                        val bb = ensureBassBoost()
                        if (bb == null) {
                            result.success(false)
                        } else {
                            bb.enabled = call.argument<Boolean>("enabled") ?: false
                            result.success(true)
                        }
                    }
                    "reverbPreset" -> {
                        val rv = ensurePresetReverb()
                        if (rv == null || !rv.enabled) {
                            result.success(-1)
                        } else {
                            result.success(rv.preset.toInt())
                        }
                    }
                    "setReverbPreset" -> {
                        val rv = ensurePresetReverb()
                        if (rv == null) {
                            result.success(false)
                        } else {
                            val preset = call.argument<Int>("preset") ?: -1
                            if (preset < 0) {
                                rv.enabled = false
                            } else {
                                rv.preset = preset.coerceIn(0, 5).toShort()
                                rv.enabled = true
                            }
                            result.success(true)
                        }
                    }
                    else -> {
                        val eq = ensureEqualizer()
                        when (call.method) {
                            "bandCount" -> result.success(eq.numberOfBands.toInt())
                            "bandLevel" -> {
                                val band = call.argument<Int>("band") ?: 0
                                result.success(eq.getBandLevel(band.toShort()).toInt())
                            }
                            "setBandLevel" -> {
                                val band = (call.argument<Int>("band") ?: 0).coerceIn(0, eq.numberOfBands.toInt() - 1)
                                val level = (call.argument<Int>("level") ?: 0)
                                    .coerceIn(eq.bandLevelRange[0].toInt(), eq.bandLevelRange[1].toInt())
                                eq.setBandLevel(band.toShort(), level.toShort())
                                result.success(true)
                            }
                            "enabled" -> result.success(eq.enabled)
                            "setEnabled" -> {
                                eq.enabled = call.argument<Boolean>("enabled") ?: false
                                result.success(true)
                            }
                            "bandLevelRange" -> {
                                val range = eq.bandLevelRange
                                result.success(listOf(range[0].toInt(), range[1].toInt()))
                            }
                            "centerFreqs" -> {
                                // 返回各频段中心频率（Hz）。
                                val lowerBounds = eq.numberOfBands.toInt()
                                val freqs = (0 until lowerBounds).map { eq.getCenterFreq(it.toShort()) / 1000 }
                                result.success(freqs)
                            }
                            else -> result.notImplemented()
                        }
                    }
                }
            } catch (e: Exception) {
                result.error("EQUALIZER_ERROR", e.message, null)
            }
        }
    }

    /**
     * 懒创建系统均衡器：不再强制 `enabled = true`，开关完全由 Dart 状态控制
     * （App 内均衡器页的启用开关 / 用户离开页面后的保留状态）。
     */
    private fun ensureEqualizer(): Equalizer {
        equalizer?.let { return it }
        val eq = Equalizer(0, 0)
        equalizer = eq
        return eq
    }

    private fun ensureBassBoost(): BassBoost? {
        bassBoost?.let { return it }
        return try {
            val bb = BassBoost(0, 0)
            bassBoost = bb
            bb
        } catch (e: Exception) {
            null
        }
    }

    private fun ensurePresetReverb(): PresetReverb? {
        presetReverb?.let { return it }
        return try {
            val rv = PresetReverb(0, 0)
            presetReverb = rv
            rv
        } catch (e: Exception) {
            null
        }
    }

    override fun onDestroy() {
        val pending = permissionResult
        permissionResult = null
        pending?.success(false)
        folderPickResult?.error("CANCELED", "Activity 已销毁", null)
        folderPickResult = null
        ioExecutor.shutdownNow()
        try { equalizer?.release() } catch (_: Exception) {}
        equalizer = null
        try { bassBoost?.release() } catch (_: Exception) {}
        bassBoost = null
        bassStrengthValue = 0
        try { presetReverb?.release() } catch (_: Exception) {}
        presetReverb = null
        super.onDestroy()
    }

    companion object {
        private const val REQ_AUDIO_PERMISSION = 4201
        private const val REQ_PICK_TREE = 4202
        private const val REQ_PICK_DOCUMENTS = 4203
        private const val MAX_SONGS = 20000
        private const val MAX_SAF_ENTRIES = 5000
        private const val MAX_SAF_DIR_DEPTH = 12

        private val SUPPORTED_AUDIO_EXTENSIONS = setOf(
            "mp3", "flac", "m4a", "aac", "ogg", "opus", "wav", "wma", "ape"
        )

        private val ARTWORK_URI: Uri = Uri.parse("content://media/external/audio/albumart")
    }
}
