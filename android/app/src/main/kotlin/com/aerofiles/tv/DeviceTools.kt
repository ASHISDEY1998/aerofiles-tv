package com.aerofiles.tv

import android.Manifest
import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import android.os.storage.StorageManager
import android.os.storage.StorageVolume
import android.provider.Settings
import android.view.WindowManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executor
import java.util.concurrent.Executors

/** Pendrives and APK files. */
class DeviceTools(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "com.aerofiles.tv/system")
    private val main = Handler(Looper.getMainLooper())
    private val work = Executors.newSingleThreadExecutor()
    private val stills = Executors.newSingleThreadExecutor() // Slow, so not before the others
    private var asked: MethodChannel.Result? = null
    private var installing: MethodChannel.Result? = null
    @Volatile private var session = -1

    private val changes = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = changed()
    }
    private val installed = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = onInstall(intent)
    }

    init {
        channel.setMethodCallHandler(::handle)
        listen(changes, IntentFilter().apply {
            addAction(Intent.ACTION_MEDIA_MOUNTED)
            addAction(Intent.ACTION_MEDIA_UNMOUNTED)
            addAction(Intent.ACTION_MEDIA_EJECT)
            addAction(Intent.ACTION_MEDIA_REMOVED)
            addAction(Intent.ACTION_MEDIA_BAD_REMOVAL)
            addDataScheme("file")
        })
        listen(installed, IntentFilter(INSTALL))
    }

    private fun listen(receiver: BroadcastReceiver, filter: IntentFilter) {
        if (Build.VERSION.SDK_INT >= 33) {
            // Only the system and this app may speak to it
            activity.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else if (receiver === installed) {
            activity.registerReceiver(receiver, filter, OWN, null)
        } else {
            activity.registerReceiver(receiver, filter)
        }
    }

    fun changed() = channel.invokeMethod("changed", null)

    fun close() {
        activity.unregisterReceiver(changes)
        CameraButton.learning = null
        activity.unregisterReceiver(installed)
        channel.setMethodCallHandler(null)
        work.shutdown()
        stills.shutdownNow()
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "volumes" -> later(result) { volumes() }
            "still" -> later(result, stills) { still(call.argument<String>("video")!!, call.argument<String>("to")!!) }
            "version" -> later(result) { version() }
            "freeSpace" -> later(result) { StatFs(call.arguments as String).availableBytes }
            "storageAllowed" -> result.success(allowed())
            "askStorage" -> ask(result)
            "cornerAllowed" -> result.success(CornerWindow.allowed(activity))
            "cornerSettings" -> CameraButton.settings(activity).let {
                val button = it.getInt(CameraButton.BUTTON, 0)
                result.success(mapOf(
                    "on" to CameraButton.isOn,
                    "camera" to it.getString(CameraButton.CAMERA, null),
                    "button" to if (button == 0) null else CameraButton.name(button),
                ))
            }
            "cornerLearn" -> CameraButton.learning = { button ->
                CameraButton.settings(activity).edit().putInt(CameraButton.BUTTON, button).apply()
                result.success(CameraButton.name(button))
            }
            "install" -> install(call.arguments as String, result)
            else -> try {
                when (call.method) {
                    "askCorner" -> show(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, activity.packageName)
                    "askButton" -> activity.startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
                    "cornerCamera" -> CameraButton.settings(activity).edit()
                        .putString(CameraButton.CAMERA, call.arguments as String).apply()
                    "cornerLearnStop" -> CameraButton.learning = null
                    "cornerForget" -> {
                        CameraButton.settings(activity).edit().clear().apply()
                        CornerWindow.hide(activity)
                    }
                    "cornerShow" -> CornerWindow.show(activity, call.arguments as String)
                    "stayAwake" -> {
                        val flag = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
                        if (call.arguments == true) activity.window.addFlags(flag) else activity.window.clearFlags(flag)
                    }
                    else -> return result.notImplemented()
                }
                result.success(null)
            } catch (e: Exception) {
                result.error("failed", e.message, null)
            }
        }
    }

    /** Reading disks and packages takes time, so not on the thread that draws. */
    private fun later(result: MethodChannel.Result, on: Executor = work, job: () -> Any?) {
        on.execute {
            try {
                val answer = job()
                main.post { result.success(answer) }
            } catch (e: Exception) {
                main.post { result.error("failed", e.message, null) }
            }
        }
    }

    /** A picture from a tenth into the video, where the titles are over. An empty file if it has none. */
    private fun still(video: String, to: String): Any? {
        val reader = MediaMetadataRetriever()
        var picture: Bitmap? = null
        try {
            reader.setDataSource(video)
            val length = reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0
            val at = length * 100 // In microseconds
            val sync = MediaMetadataRetriever.OPTION_CLOSEST_SYNC
            picture = if (Build.VERSION.SDK_INT >= 27) reader.getScaledFrameAtTime(at, sync, 960, 540)
            else reader.getFrameAtTime(at, sync)
        } catch (e: RuntimeException) {
            if (!File(video).canRead()) throw e // Pulled out: may work the next time
        } finally {
            reader.release()
        }
        val part = File("$to.part")
        part.outputStream().use { picture?.compress(Bitmap.CompressFormat.JPEG, 82, it) }
        picture?.recycle()
        part.renameTo(File(to))
        return null
    }

    private fun show(action: String, name: String) =
        activity.startActivity(Intent(action, Uri.parse("package:$name")))

    @Suppress("DEPRECATION")
    private fun version(): Map<String, Any> {
        val p = activity.packageManager.getPackageInfo(activity.packageName, 0)
        return mapOf("name" to (p.versionName ?: ""), "build" to p.versionCode)
    }

    // Storage

    private fun volumes(): List<Map<String, Any>> {
        val manager = activity.getSystemService(Context.STORAGE_SERVICE) as StorageManager
        return manager.storageVolumes.mapNotNull { v ->
            if (v.state != Environment.MEDIA_MOUNTED && v.state != Environment.MEDIA_MOUNTED_READ_ONLY) return@mapNotNull null
            val path = folder(v) ?: return@mapNotNull null
            val space = try { StatFs(path) } catch (_: IllegalArgumentException) { return@mapNotNull null }
            mapOf(
                "name" to v.getDescription(activity),
                "path" to path,
                "removable" to !v.isPrimary,
                "free" to space.availableBytes,
                "total" to space.totalBytes,
            )
        }
    }

    private fun folder(v: StorageVolume): String? = when {
        Build.VERSION.SDK_INT >= 30 -> v.directory?.path
        v.isPrimary -> Environment.getExternalStorageDirectory().path
        else -> v.uuid?.let { "/storage/$it" }
    }

    private fun allowed() = activity.checkSelfPermission(STORAGE[0]) == PackageManager.PERMISSION_GRANTED &&
        activity.checkSelfPermission(STORAGE[1]) == PackageManager.PERMISSION_GRANTED

    private fun ask(result: MethodChannel.Result) {
        if (allowed()) return result.success(true)
        asked?.success(false)
        asked = result
        activity.requestPermissions(STORAGE, ASK)
    }

    fun onAnswer(code: Int) {
        if (code != ASK) return
        val yes = allowed()
        if (!yes && !activity.shouldShowRequestPermissionRationale(STORAGE[1])) {
            // Android does not ask again
            show(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, activity.packageName)
        }
        asked?.success(yes)
        asked = null
    }

    // Apps

    private fun install(path: String, result: MethodChannel.Result) {
        finish("The installation was cancelled.") // One that Android was never answered
        installing = result
        session = -1
        work.execute {
            val installer = activity.packageManager.packageInstaller
            var id = -1
            try {
                // What an installation that was left open has kept
                installer.mySessions.forEach { try { installer.abandonSession(it.sessionId) } catch (_: Exception) {} }
                val file = File(path)
                val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
                params.setSize(file.length())
                id = installer.createSession(params)
                session = id
                installer.openSession(id).use { open ->
                    open.openWrite("app.apk", 0, file.length()).use { out ->
                        file.inputStream().use { it.copyTo(out, 1 shl 16) }
                        open.fsync(out)
                    }
                    val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                        (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
                    val answer = Intent(INSTALL).setPackage(activity.packageName)
                    open.commit(PendingIntent.getBroadcast(activity, id, answer, flags).intentSender)
                }
            } catch (e: Exception) {
                if (id >= 0) try { installer.abandonSession(id) } catch (_: Exception) {}
                main.post { finish(e.message ?: "The app could not be read.") }
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun onInstall(intent: Intent) {
        if (intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1) != session) return // An older one
        when (val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
            PackageInstaller.STATUS_PENDING_USER_ACTION ->
                intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)?.let(activity::startActivity)
            PackageInstaller.STATUS_SUCCESS -> finish(null)
            PackageInstaller.STATUS_FAILURE_ABORTED -> finish("The installation was cancelled.")
            PackageInstaller.STATUS_FAILURE_STORAGE -> finish("There is not enough space on the TV.")
            PackageInstaller.STATUS_FAILURE_INCOMPATIBLE -> finish("This app does not work on this TV.")
            PackageInstaller.STATUS_FAILURE_CONFLICT ->
                finish("A different version is already installed. Uninstall it first.")
            PackageInstaller.STATUS_FAILURE_INVALID -> finish("This APK file is damaged or incomplete.")
            else -> finish(intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE) ?: "Android refused it ($status).")
        }
    }

    private fun finish(problem: String?) {
        installing?.success(problem)
        installing = null
    }

    private companion object {
        const val ASK = 41
        const val INSTALL = "com.aerofiles.tv.INSTALLED"
        const val OWN = "com.aerofiles.tv.OWN"
        val STORAGE = arrayOf(
            Manifest.permission.READ_EXTERNAL_STORAGE,
            Manifest.permission.WRITE_EXTERNAL_STORAGE,
        )
    }
}
