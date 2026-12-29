package com.aerofiles.tv

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.PixelFormat
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import android.util.Log
import android.view.Gravity
import android.view.WindowManager
import android.widget.ImageView
import android.widget.Toast
import kotlin.concurrent.thread

/** A camera in the corner for a while, over whatever app is open. It never takes the remote. */
class CornerWindow : Service() {
    private val main = Handler(Looper.getMainLooper())
    private var view: ImageView? = null
    private var pictures: CameraPictures? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        isOpen = true
        startForeground(7, notification())
        val screen = resources.displayMetrics
        val width = screen.widthPixels / 4
        val edge = screen.widthPixels / 40
        val box = WindowManager.LayoutParams(
            width,
            width * 9 / 16,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE,
            PixelFormat.OPAQUE,
        ).apply {
            gravity = Gravity.BOTTOM or Gravity.END
            x = edge
            y = edge
            title = "AeroFiles camera"
        }
        val image = ImageView(this).apply {
            setBackgroundColor(Color.BLACK)
            scaleType = ImageView.ScaleType.FIT_CENTER
        }
        try {
            (getSystemService(Context.WINDOW_SERVICE) as WindowManager).addView(image, box)
            view = image
        } catch (_: RuntimeException) { // The permission was taken away
            stopSelf()
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val camera = intent?.getStringExtra(CAMERA)
        if (camera == null || view == null) stopSelf() else watch(camera)
        return START_NOT_STICKY
    }

    private fun watch(camera: String) {
        pictures?.close()
        main.removeCallbacksAndMessages(null)
        view?.setImageDrawable(null)
        val source = CameraPictures(applicationContext, camera)
        pictures = source
        val began = SystemClock.elapsedRealtime()
        thread(name = "camera") {
            var last = 0L
            var shown = 0
            try {
                source.read { data ->
                    val now = SystemClock.elapsedRealtime()
                    if (now - last < EVERY) return@read // More than the TV has to draw
                    val size = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                    BitmapFactory.decodeByteArray(data, 0, data.size, size)
                    val small = BitmapFactory.Options().apply { inSampleSize = maxOf(1, size.outWidth / 480) }
                    val picture = BitmapFactory.decodeByteArray(data, 0, data.size, small) ?: return@read
                    last = now
                    val first = shown++ == 0
                    if (first) Log.i(TAG, "first picture after ${now - began} ms")
                    main.post {
                        if (pictures !== source) return@post
                        view?.setImageBitmap(picture)
                        if (first) main.postDelayed(::stopSelf, TIME)
                    }
                }
            } catch (e: Exception) {
                main.post {
                    if (pictures !== source) return@post // Closed on purpose
                    Log.i(TAG, "ended: ${e.javaClass.simpleName}")
                    Toast.makeText(this, "The camera does not answer.", Toast.LENGTH_LONG).show()
                    stopSelf()
                }
            }
            Log.i(TAG, "$shown pictures in ${(SystemClock.elapsedRealtime() - began) / 1000} s")
        }
    }

    override fun onDestroy() {
        isOpen = false
        main.removeCallbacksAndMessages(null)
        // Closing a connection may wait for the network
        pictures?.let { thread { it.close() } }
        pictures = null
        view?.let { (getSystemService(Context.WINDOW_SERVICE) as WindowManager).removeView(it) }
        view = null
        super.onDestroy()
    }

    private fun notification(): Notification {
        val name = "Camera window"
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            getSystemService(NotificationManager::class.java)
                .createNotificationChannel(NotificationChannel(ID, name, NotificationManager.IMPORTANCE_LOW))
            Notification.Builder(this, ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return builder.setSmallIcon(R.mipmap.ic_launcher).setContentTitle(name).build()
    }

    companion object {
        private const val TAG = "corner"
        private const val ID = "corner"
        private const val CAMERA = "camera"
        private const val EVERY = 400L
        private const val TIME = 60_000L

        /** Only used on the thread that draws. */
        var isOpen = false
            private set

        fun allowed(context: Context) = Build.VERSION.SDK_INT >= 26 && Settings.canDrawOverlays(context)

        fun show(context: Context, camera: String) {
            if (!allowed(context)) return
            context.startForegroundService(Intent(context, CornerWindow::class.java).putExtra(CAMERA, camera))
        }

        fun hide(context: Context) = context.stopService(Intent(context, CornerWindow::class.java))
    }
}
