package app.showbo.showbo

import android.Manifest
import android.content.ContentUris
import android.content.Context
import android.app.ActivityManager
import android.app.RecoverableSecurityException
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.graphics.Bitmap
import android.media.AudioManager
import android.media.MediaMetadataRetriever
import android.provider.OpenableColumns
import android.provider.Settings
import android.os.Build
import android.provider.MediaStore
import android.util.Size
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

/** Device features Flutter has no built-in API for: the phone's video and music index, thumbnails and cover art, the music analyser, screen brightness, media volume, deleting on request. */
class MainActivity : FlutterActivity() {
    private val io = Executors.newFixedThreadPool(3)
    private val analyser = Executors.newSingleThreadExecutor() // own thread: never waits behind cover-art loading
    private val previewer = Executors.newSingleThreadExecutor()
    private var preview: Pair<String, MediaMetadataRetriever>? = null // kept open while scrubbing the same video
    private var channel: MethodChannel? = null
    private var opened: Map<String, Any?>? = null // a file another app asked us to open, until Flutter takes it
    private var pendingAccess: MethodChannel.Result? = null
    private var pendingKind = "video"
    private var pendingDelete: MethodChannel.Result? = null
    private var deleteUris: List<Uri> = emptyList()
    private val audio by lazy { getSystemService(Context.AUDIO_SERVICE) as AudioManager }

    /** "video" or "audio": Android 13+ asks for each separately, older versions use one storage permission. */
    private fun permissionFor(kind: String) = when {
        Build.VERSION.SDK_INT < 33 -> Manifest.permission.READ_EXTERNAL_STORAGE
        kind == "audio" -> Manifest.permission.READ_MEDIA_AUDIO
        else -> Manifest.permission.READ_MEDIA_VIDEO
    }

    private fun hasAccess(kind: String = "video") = checkSelfPermission(permissionFor(kind)) == PackageManager.PERMISSION_GRANTED

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "showbo/device").also { this.channel = it }
        opened = openedFile(intent)
        MediaService.listener = { action, pos -> runOnUiThread { channel.invokeMethod("mediaAction", mapOf("action" to action, "position" to pos)) } }
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "filesDir" -> result.success(filesDir.absolutePath) // app-private, removed on uninstall
                "takeOpened" -> {
                    result.success(opened)
                    opened = null
                }
                "frameAt" -> {
                    val uri = call.argument<String>("uri")!!
                    val ms = call.argument<Number>("ms")!!.toLong()
                    previewer.execute {
                        val b = runCatching { frameAt(uri, ms) }.getOrNull()
                        runOnUiThread { result.success(b) }
                    }
                }
                "readBytes" -> {
                    val uri = Uri.parse(call.argument<String>("uri")!!)
                    val at = call.argument<Number>("at")!!.toLong()
                    val buf = ByteArray(call.argument<Number>("length")!!.toInt())
                    io.execute {
                        val b = runCatching {
                            contentResolver.openFileDescriptor(uri, "r")!!.use { fd ->
                                java.io.FileInputStream(fd.fileDescriptor).use { s ->
                                    if (at > 0) s.channel.position(at)
                                    var n = 0
                                    while (n < buf.size) { val r = s.read(buf, n, buf.size - n); if (r < 0) break; n += r }
                                    buf.copyOf(n)
                                }
                            }
                        }.getOrNull()
                        runOnUiThread { result.success(b) }
                    }
                }
                "endPreview" -> {
                    // An open file keeps a deleted video's space in use.
                    previewer.execute { preview?.second?.release(); preview = null }
                    result.success(null)
                }
                "hasAccess" -> result.success(hasAccess(call.argument<String>("kind") ?: "video"))
                "requestAccess" -> {
                    // One permission per request (videos or music), each from its own screen.
                    // Answers "granted", "denied", or "blocked": refused twice, so Android no longer shows its prompt.
                    val kind = call.argument<String>("kind") ?: "video"
                    val perm = permissionFor(kind)
                    val prefs = getSharedPreferences("access", Context.MODE_PRIVATE)
                    when {
                        hasAccess(kind) -> result.success("granted")
                        prefs.getBoolean(perm, false) && !shouldShowRequestPermissionRationale(perm) -> result.success("blocked")
                        else -> {
                            prefs.edit().putBoolean(perm, true).apply()
                            pendingAccess?.success("denied")
                            pendingAccess = result
                            pendingKind = kind
                            requestPermissions(arrayOf(perm), REQUEST_ACCESS)
                        }
                    }
                }
                "openUrl" -> {
                    // Hands an https address to the user's browser; ShowBo itself never goes online.
                    val url = call.argument<String>("url") ?: ""
                    val ok = url.startsWith("https://") && runCatching {
                        startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    }.isSuccess
                    result.success(ok)
                }
                "savePicture" -> {
                    // Into Pictures/ShowBo through the media store: needs no permission on Android 10 and up.
                    val name = call.argument<String>("name") ?: "frame.png"
                    val mime = call.argument<String>("mime") ?: "image/png"
                    val bytes = call.argument<ByteArray>("bytes")
                    io.execute {
                        val ok = bytes != null && Build.VERSION.SDK_INT >= 29 && runCatching {
                            val values = android.content.ContentValues().apply {
                                put(MediaStore.Images.Media.DISPLAY_NAME, name)
                                put(MediaStore.Images.Media.MIME_TYPE, mime)
                                put(MediaStore.Images.Media.RELATIVE_PATH, "Pictures/ShowBo")
                                put(MediaStore.Images.Media.IS_PENDING, 1)
                            }
                            val uri = contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)!!
                            contentResolver.openOutputStream(uri)!!.use { it.write(bytes) }
                            contentResolver.update(uri, android.content.ContentValues().apply { put(MediaStore.Images.Media.IS_PENDING, 0) }, null, null)
                        }.isSuccess
                        runOnUiThread { result.success(ok) }
                    }
                }
                "openAppSettings" -> {
                    startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null)))
                    result.success(null)
                }
                "songs" -> io.execute {
                    val r = runCatching { querySongs() }
                    runOnUiThread { r.fold({ result.success(it) }, { result.error("query", it.message, null) }) }
                }
                "art" -> {
                    val id = call.argument<Number>("id")!!.toLong()
                    io.execute {
                        val b = runCatching { art(id) }.getOrNull()
                        runOnUiThread { result.success(b) }
                    }
                }
                "lastExits" -> {
                    // Why the app's last runs ended, as Android recorded it (crash, out of memory, closed…). Read only when asked; stays on the phone.
                    if (Build.VERSION.SDK_INT < 30) { result.success(null); return@setMethodCallHandler }
                    val am = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
                    val list = runCatching { am.getHistoricalProcessExitReasons(packageName, 0, 5) }.getOrDefault(emptyList())
                    result.success(list.map { e ->
                        val trace = if (Build.VERSION.SDK_INT >= 31 && e.reason == android.app.ApplicationExitInfo.REASON_ANR) {
                            runCatching { e.traceInputStream?.bufferedReader()?.use { r -> r.readText().take(32_000) } }.getOrNull()
                        } else null
                        mapOf("reason" to e.reason, "time" to e.timestamp, "description" to (e.description ?: ""), "rssKb" to e.rss, "status" to e.status, "trace" to trace)
                    })
                }
                "lowEnd" -> {
                    val am = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
                    val mem = ActivityManager.MemoryInfo().also { am.getMemoryInfo(it) }
                    result.success(am.isLowRamDevice || mem.totalMem < 3_500_000_000L) // a "4 GB" phone reports about 3.7 GB
                }
                "spectrum" -> {
                    val uri = Uri.parse(call.argument<String>("uri")!!)
                    val gen = ++Spectrum.generation
                    analyser.execute {
                        val data = Spectrum.analyse(this, uri, gen, if (call.argument<Boolean>("long") == true) Spectrum.MAX_US_LONG else Spectrum.MAX_US)
                        runOnUiThread { result.success(data?.let { mapOf("fps" to Spectrum.FPS, "bands" to Spectrum.BANDS, "data" to it) }) }
                    }
                }
                "videos" -> io.execute {
                    val r = runCatching { queryVideos() }
                    runOnUiThread { r.fold({ result.success(it) }, { result.error("query", it.message, null) }) }
                }
                "thumbnail" -> {
                    val id = call.argument<Number>("id")!!.toLong()
                    io.execute {
                        val b = runCatching { thumbnail(id) }.getOrNull()
                        runOnUiThread { result.success(b) }
                    }
                }
                "setBrightness" -> { // -1 = follow the phone's setting
                    val v = call.argument<Double>("value") ?: -1.0
                    window.attributes = window.attributes.apply { screenBrightness = v.toFloat() }
                    result.success(null)
                }
                "getBrightness" -> {
                    // The window's own setting, or, while it follows the phone, the phone's brightness (so the bar starts where the screen is).
                    val own = window.attributes.screenBrightness.toDouble()
                    result.success(if (own >= 0) own else try { Settings.System.getInt(contentResolver, Settings.System.SCREEN_BRIGHTNESS) / 255.0 } catch (e: Exception) { -1.0 })
                }
                "getVolume" -> {
                    val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                    result.success(audio.getStreamVolume(AudioManager.STREAM_MUSIC).toDouble() / max)
                }
                "setVolume" -> {
                    val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                    val v = (call.argument<Double>("value") ?: 0.0).coerceIn(0.0, 1.0)
                    audio.setStreamVolume(AudioManager.STREAM_MUSIC, Math.round(v * max).toInt(), 0)
                    result.success(null)
                }
                "mediaUpdate" -> {
                    MediaService.update(this, MediaService.State(
                        call.argument<String>("title") ?: "", call.argument<String>("artist") ?: "", call.argument<Number>("songId")!!.toLong(),
                        call.argument<Boolean>("playing") ?: false, call.argument<Number>("positionMs")!!.toLong(), call.argument<Number>("durationMs")!!.toLong(),
                    ))
                    result.success(null)
                }
                "mediaStop" -> {
                    MediaService.stop(this)
                    result.success(null)
                }
                "moveToBack" -> result.success(moveTaskToBack(true)) // back on the home screen while music plays: keep playing
                "deleteIsTrash" -> result.success(Build.VERSION.SDK_INT >= 30)
                "delete" -> {
                    pendingDelete?.success(false)
                    pendingDelete = result
                    deleteUris = call.argument<List<String>>("uris")!!.map(Uri::parse)
                    if (Build.VERSION.SDK_INT >= 30) {
                        // System trash: the phone shows its own confirmation and keeps the files restorable for 30 days.
                        val req = MediaStore.createTrashRequest(contentResolver, deleteUris, true)
                        @Suppress("DEPRECATION") startIntentSenderForResult(req.intentSender, REQUEST_DELETE, null, 0, 0, 0)
                    } else deleteLegacy()
                }
                else -> result.notImplemented()
            }
        }
    }

    /** "Open with ShowBo" from a file manager, gallery or browser download list. */
    private fun openedFile(i: Intent?): Map<String, Any?>? {
        val uri = i?.takeIf { it.action == Intent.ACTION_VIEW }?.data ?: return null
        val name = runCatching {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { if (it.moveToFirst()) it.getString(0) else null }
        }.getOrNull() ?: uri.lastPathSegment ?: "Video"
        return mapOf("uri" to uri.toString(), "name" to name, "type" to (i.type ?: contentResolver.getType(uri) ?: ""))
    }

    // "Open with" is read by openedFile(); without this Flutter also treats the video's content:// address as an app route (an unknown page), which broke the navigator on every other open.
    override fun shouldHandleDeeplinking() = false

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        val f = openedFile(intent) ?: return
        channel?.invokeMethod("opened", f)
    }

    /** A small picture of the video at [ms], for the preview above the progress bar (nearest key frame: fast). */
    private fun frameAt(uri: String, ms: Long): ByteArray? {
        val r = preview?.takeIf { it.first == uri }?.second ?: MediaMetadataRetriever().also {
            preview?.second?.release()
            it.setDataSource(this, Uri.parse(uri))
            preview = uri to it
        }
        val bmp = if (Build.VERSION.SDK_INT >= 27) r.getScaledFrameAtTime(ms * 1000, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, 320, 320)
        else r.getFrameAtTime(ms * 1000, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)?.let { Bitmap.createScaledBitmap(it, 320, 320 * it.height / maxOf(1, it.width), true) }
        return bmp?.let { b -> ByteArrayOutputStream().use { b.compress(Bitmap.CompressFormat.JPEG, 75, it); it.toByteArray() } }
    }

    override fun onDestroy() {
        previewer.execute { preview?.second?.release() }
        MediaService.listener = null
        MediaService.stop(this) // the app is closed: nothing is left to play
        super.onDestroy()
        // Destroying the screen destroys the Flutter engine but Android keeps this process, and libmpv's player threads keep calling back
        // into the dead engine: the next "Open with" crashed in libmpv.so. Size and rotation changes don't come here (configChanges),
        // so a destroyed screen means the app is closed or reclaimed: end the process so every open starts clean.
        android.os.Process.killProcess(android.os.Process.myPid())
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQUEST_ACCESS) {
            val perm = permissionFor(pendingKind)
            pendingAccess?.success(when {
                hasAccess(pendingKind) -> "granted"
                shouldShowRequestPermissionRationale(perm) -> "denied"
                else -> "blocked"
            })
            pendingAccess = null
        }
        if (requestCode == REQUEST_WRITE) {
            if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) deleteLegacy() else finishDelete(false)
        }
    }

    @Deprecated("Needed for startIntentSenderForResult")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION") super.onActivityResult(requestCode, resultCode, data)
        when (requestCode) {
            REQUEST_DELETE -> finishDelete(resultCode == RESULT_OK)
            REQUEST_DELETE_29 -> if (resultCode == RESULT_OK) deleteLegacy() else finishDelete(false)
        }
    }

    /** Android 10 and older: delete directly, asking the user for access when the system requires it. Permanent on these versions. */
    private fun deleteLegacy() {
        try {
            for (u in deleteUris) contentResolver.delete(u, null, null)
            finishDelete(true)
        } catch (e: SecurityException) {
            when {
                Build.VERSION.SDK_INT == 29 && e is RecoverableSecurityException ->
                    @Suppress("DEPRECATION") startIntentSenderForResult(e.userAction.actionIntent.intentSender, REQUEST_DELETE_29, null, 0, 0, 0)
                Build.VERSION.SDK_INT < 29 -> requestPermissions(arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE), REQUEST_WRITE)
                else -> finishDelete(false)
            }
        }
    }

    private fun finishDelete(ok: Boolean) {
        pendingDelete?.success(ok)
        pendingDelete = null
    }

    /** File managers' recycle bins are hidden folders (".Trash" and the like), and Android's own bin renames files to ".trashed-…". Some phones still list what is in them, so deleted videos came back. */
    private fun isHidden(path: String?) = path != null && "/." in path

    private fun queryVideos(): List<Map<String, Any?>> {
        val base = MediaStore.Video.Media.EXTERNAL_CONTENT_URI
        val cols = arrayOf(
            MediaStore.Video.Media._ID, MediaStore.Video.Media.DISPLAY_NAME, MediaStore.Video.Media.DURATION,
            MediaStore.Video.Media.SIZE, MediaStore.Video.Media.BUCKET_DISPLAY_NAME, MediaStore.Video.Media.DATE_MODIFIED,
            MediaStore.Video.Media.WIDTH, MediaStore.Video.Media.HEIGHT, @Suppress("DEPRECATION") MediaStore.Video.Media.DATA,
        )
        val out = ArrayList<Map<String, Any?>>()
        contentResolver.query(base, cols, null, null, "${MediaStore.Video.Media.DATE_MODIFIED} DESC")?.use { c ->
            while (c.moveToNext()) {
                if (isHidden(c.getString(8))) continue
                val id = c.getLong(0)
                out += mapOf(
                    "id" to id, "uri" to ContentUris.withAppendedId(base, id).toString(), "name" to c.getString(1),
                    "durationMs" to c.getLong(2), "size" to c.getLong(3), "folder" to c.getString(4),
                    "modified" to c.getLong(5), "width" to c.getInt(6), "height" to c.getInt(7),
                )
            }
        }
        return out
    }

    private fun querySongs(): List<Map<String, Any?>> {
        val base = MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
        val cols = arrayOf(
            MediaStore.Audio.Media._ID, MediaStore.Audio.Media.TITLE, MediaStore.Audio.Media.ARTIST, MediaStore.Audio.Media.ALBUM,
            MediaStore.Audio.Media.ALBUM_ID, MediaStore.Audio.Media.DURATION, MediaStore.Audio.Media.SIZE, MediaStore.Audio.Media.DISPLAY_NAME,
        )
        val out = ArrayList<Map<String, Any?>>()
        contentResolver.query(base, cols, "${MediaStore.Audio.Media.IS_MUSIC} != 0", null, "${MediaStore.Audio.Media.TITLE} COLLATE NOCASE")?.use { c ->
            while (c.moveToNext()) {
                val id = c.getLong(0)
                out += mapOf(
                    "id" to id, "uri" to ContentUris.withAppendedId(base, id).toString(), "title" to (c.getString(1) ?: c.getString(7)),
                    "artist" to c.getString(2), "album" to c.getString(3), "albumId" to c.getLong(4),
                    "durationMs" to c.getLong(5), "size" to c.getLong(6),
                )
            }
        }
        return out
    }

    /** Embedded cover art (Android 10+); older versions show the app's placeholder. */
    private fun art(id: Long): ByteArray? {
        if (Build.VERSION.SDK_INT < 29) return null
        val uri = ContentUris.withAppendedId(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, id)
        val bmp = contentResolver.loadThumbnail(uri, Size(512, 512), null)
        return ByteArrayOutputStream().use { bmp.compress(Bitmap.CompressFormat.JPEG, 85, it); it.toByteArray() }
    }

    private fun thumbnail(id: Long): ByteArray? {
        val uri = ContentUris.withAppendedId(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, id)
        val bmp: Bitmap = if (Build.VERSION.SDK_INT >= 29) contentResolver.loadThumbnail(uri, Size(320, 180), null)
        else @Suppress("DEPRECATION") MediaStore.Video.Thumbnails.getThumbnail(contentResolver, id, MediaStore.Video.Thumbnails.MINI_KIND, null) ?: return null
        return ByteArrayOutputStream().use { bmp.compress(Bitmap.CompressFormat.JPEG, 80, it); it.toByteArray() }
    }

    companion object {
        private const val REQUEST_ACCESS = 7
        private const val REQUEST_WRITE = 8
        private const val REQUEST_DELETE = 9
        private const val REQUEST_DELETE_29 = 10
    }
}
