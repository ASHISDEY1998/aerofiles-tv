package com.aerofiles.tv

import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterActivityLaunchConfigs.BackgroundMode
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var focus: AudioFocusRequest? = null
    private var video: VideoSurface? = null
    private var tools: DeviceTools? = null

    // The video surface sits behind Flutter and shows through the player's empty area.
    override fun getBackgroundMode() = BackgroundMode.transparent

    @Suppress("UNCHECKED_CAST")
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        tools = DeviceTools(this, flutterEngine.dartExecutor.binaryMessenger)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.aerofiles.tv/native").apply {
            setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "protect" -> result.success(SecretStore.protect(call.arguments as String))
                        "reveal" -> result.success(SecretStore.reveal(call.arguments as String))
                        "audioFocus" -> { setAudioFocus(call.arguments == true); result.success(null) }
                        "videoOpen" -> {
                            video?.remove()
                            video = VideoSurface(this@MainActivity) { channel?.invokeMethod("videoSurface", it) }
                            result.success(null)
                        }
                        "videoPlace" -> {
                            val (left, top, width, height) = call.arguments as List<Int>
                            video?.place(left, top, width, height)
                            result.success(null)
                        }
                        "videoAwake" -> { video?.awake(call.arguments == true); result.success(null) }
                        "videoClose" -> { video?.remove(); video = null; result.success(null) }
                        "screenModes" -> result.success(screenModes())
                        "screenMode" -> {
                            window.attributes = window.attributes.apply { preferredDisplayModeId = call.arguments as Int }
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("failed", e.message, null)
                }
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        tools?.close()
        tools = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onRequestPermissionsResult(code: Int, names: Array<out String>, answers: IntArray) {
        super.onRequestPermissionsResult(code, names, answers)
        tools?.onAnswer(code)
    }

    /** What the TV shows now, and then all it can show: id, width, height and pictures a second. */
    @Suppress("DEPRECATION")
    private fun screenModes(): List<List<Any>> {
        val screen = windowManager.defaultDisplay
        return (listOf(screen.mode) + screen.supportedModes).map {
            listOf(it.modeId, it.physicalWidth, it.physicalHeight, it.refreshRate.toDouble())
        }
    }

    /** Stops other apps' sound while a video plays, and hears when another app takes over. */
    private fun setAudioFocus(on: Boolean) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val audio = getSystemService(AUDIO_SERVICE) as AudioManager
        focus?.let { audio.abandonAudioFocusRequest(it) }
        focus = null
        if (!on) return
        focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE)
                    .build()
            )
            .setOnAudioFocusChangeListener { change ->
                if (change == AudioManager.AUDIOFOCUS_LOSS || change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT) {
                    channel?.invokeMethod("audioFocusLost", null)
                }
            }
            .build()
            .also { audio.requestAudioFocus(it) }
    }
}
