package com.aerofiles.tv

import android.accessibilityservice.AccessibilityService
import android.content.Context
import android.view.KeyEvent
import android.view.accessibility.AccessibilityEvent

/**
 * Shows the camera when one chosen button of the remote is pressed, in every app. Android offers
 * this only as an accessibility service. It asks for the buttons and nothing else: it cannot read
 * the screen, and it neither keeps nor sends what is pressed.
 */
class CameraButton : AccessibilityService() {
    private var held = 0

    override fun onServiceConnected() { isOn = true }

    override fun onUnbind(intent: android.content.Intent?): Boolean {
        isOn = false
        return super.onUnbind(intent)
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) = Unit
    override fun onInterrupt() = Unit

    override fun onKeyEvent(event: KeyEvent): Boolean {
        // Some buttons have no name in Android, but always the same number
        val button = if (event.keyCode != KeyEvent.KEYCODE_UNKNOWN) event.keyCode else -event.scanCode
        if (event.action == KeyEvent.ACTION_UP) {
            if (held != button || button == 0) return false
            held = 0
            return true // The app must not get half a press
        }
        if (event.repeatCount > 0) return held == button && button != 0
        val learn = learning
        if (learn != null) {
            if (!isFree(button)) return false
            held = button
            learning = null
            learn(button)
            return true
        }
        val saved = settings(this)
        if (button == 0 || button != saved.getInt(BUTTON, 0)) return false
        val camera = saved.getString(CAMERA, null) ?: return false
        held = button
        if (CornerWindow.isOpen) CornerWindow.hide(this) else CornerWindow.show(this, camera)
        return true
    }

    companion object {
        const val BUTTON = "button"
        const val CAMERA = "camera"

        /** Only used on the thread that draws. */
        var isOn = false
            private set

        /** Gets the next button that may be used. */
        var learning: ((Int) -> Unit)? = null

        fun settings(context: Context) = context.getSharedPreferences("corner", Context.MODE_PRIVATE)

        fun name(button: Int): String =
            if (button < 0) "no. ${-button}"
            else KeyEvent.keyCodeToString(button).removePrefix("KEYCODE_").replace('_', ' ')
                .lowercase().replaceFirstChar { it.uppercase() }
                .let { if (it.all(Char::isDigit)) "no. $it" else it }

        /** Without these the TV could hardly be used. */
        fun isFree(button: Int) = button != 0 && button !in NEEDED && button !in KeyEvent.KEYCODE_0..KeyEvent.KEYCODE_9

        private val NEEDED = setOf(
            KeyEvent.KEYCODE_DPAD_UP, KeyEvent.KEYCODE_DPAD_DOWN, KeyEvent.KEYCODE_DPAD_LEFT,
            KeyEvent.KEYCODE_DPAD_RIGHT, KeyEvent.KEYCODE_DPAD_CENTER, KeyEvent.KEYCODE_ENTER,
            KeyEvent.KEYCODE_NUMPAD_ENTER, KeyEvent.KEYCODE_BACK, KeyEvent.KEYCODE_ESCAPE,
            KeyEvent.KEYCODE_HOME, KeyEvent.KEYCODE_POWER, KeyEvent.KEYCODE_SLEEP, KeyEvent.KEYCODE_WAKEUP,
            KeyEvent.KEYCODE_VOLUME_UP, KeyEvent.KEYCODE_VOLUME_DOWN, KeyEvent.KEYCODE_VOLUME_MUTE,
            KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE, KeyEvent.KEYCODE_MEDIA_PLAY, KeyEvent.KEYCODE_MEDIA_PAUSE,
        )
    }
}
