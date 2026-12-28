package com.aerofiles.tv

import android.app.Activity
import android.graphics.Color
import android.os.Handler
import android.os.Looper
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.ViewGroup
import android.widget.FrameLayout
import com.alexmercerind.mediakitandroidhelper.MediaKitAndroidHelper

/**
 * The screen area behind Flutter where the TV's video chip draws. [onChange] gets the address mpv
 * needs for it, or 0 once it is gone: Android takes it away while the app is in the background.
 */
class VideoSurface(activity: Activity, private val onChange: (Long) -> Unit) : SurfaceHolder.Callback {
    private val view = SurfaceView(activity)
    private val frame = FrameLayout(activity)
    private var address = 0L

    init {
        frame.setBackgroundColor(Color.BLACK)
        frame.keepScreenOn = true
        frame.addView(view, FrameLayout.LayoutParams(MATCH, MATCH))
        view.holder.addCallback(this)
        activity.findViewById<ViewGroup>(android.R.id.content).addView(frame, 0, ViewGroup.LayoutParams(MATCH, MATCH))
    }

    fun place(left: Int, top: Int, width: Int, height: Int) {
        view.layoutParams = FrameLayout.LayoutParams(width, height).apply {
            leftMargin = left
            topMargin = top
        }
    }

    /** Whether the TV must not go to sleep. */
    fun awake(on: Boolean) {
        frame.keepScreenOn = on
    }

    fun remove() {
        view.holder.removeCallback(this)
        (frame.parent as? ViewGroup)?.removeView(frame)
        release()
    }

    override fun surfaceCreated(holder: SurfaceHolder) {
        address = MediaKitAndroidHelper.newGlobalObjectRef(holder.surface)
        onChange(address)
    }

    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) = Unit

    override fun surfaceDestroyed(holder: SurfaceHolder) {
        onChange(0)
        release()
    }

    /** mpv may still use the old address for a moment. */
    private fun release() {
        val old = address
        address = 0
        if (old != 0L) Handler(Looper.getMainLooper()).postDelayed({ MediaKitAndroidHelper.deleteGlobalObjectRef(old) }, 5000)
    }

    private companion object {
        const val MATCH = ViewGroup.LayoutParams.MATCH_PARENT
    }
}
