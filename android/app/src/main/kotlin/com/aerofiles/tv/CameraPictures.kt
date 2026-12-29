package com.aerofiles.tv

import android.content.Context
import org.json.JSONObject
import java.io.BufferedInputStream
import java.io.EOFException
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder

/** The moving pictures of one camera in Home Assistant. It works while the app itself is closed. */
class CameraPictures(private val context: Context, private val camera: String) {
    @Volatile private var closed = false
    @Volatile private var open: HttpURLConnection? = null
    @Volatile private var loading = false

    /** Gives every picture to [show] until [close]. Ends with an exception when the camera does. */
    fun read(show: (ByteArray) -> Unit) {
        // Saved by the app: see store.dart
        val saved = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val address = saved.getString("flutter.home", null) ?: throw IOException("Not connected")
        val key = SecretStore.reveal(saved.getString("flutter.homeKey", null) ?: throw IOException("Not connected"))
        val home = URL(address)

        val form = mapOf(
            "grant_type" to "refresh_token",
            "refresh_token" to key,
            "client_id" to URL(home, "/").toString(),
        ).map { "${it.key}=${URLEncoder.encode(it.value, "UTF-8")}" }.joinToString("&")
        val token = connect(URL(home, "/auth/token")).run {
            doOutput = true
            outputStream.use { it.write(form.toByteArray()) }
            JSONObject(inputStream.bufferedReader().use { it.readText() }).getString("access_token")
        }
        val pictures = connect(URL(home, "/api/camera_proxy_stream/$camera"))
        pictures.setRequestProperty("Authorization", "Bearer $token")
        loading = true
        try {
            BufferedInputStream(pictures.inputStream, 1 shl 16).use { data ->
                do {
                    val picture = nextPicture(data)
                    loading = false
                    if (!closed) show(picture)
                } while (!closed)
            }
        } finally {
            loading = false
            pictures.disconnect()
        }
    }

    private fun connect(url: URL) = (url.openConnection() as HttpURLConnection).apply {
        connectTimeout = 5000
        // The server needs a while to start a camera. A silent one must not leave an old picture
        readTimeout = 12000
        instanceFollowRedirects = false
        open = this
        if (closed) throw IOException("Closed")
    }

    /**
     * While the server is starting the camera, this waits for the first picture: hanging up before
     * that can leave the camera running there. [read] then ends by itself.
     */
    fun close() {
        closed = true
        if (!loading) open?.disconnect()
    }
}

/** The next part of a multipart answer. Each part tells its length. */
internal fun nextPicture(data: InputStream): ByteArray {
    var length = -1
    var read = 0
    val line = StringBuilder()
    while (true) {
        val c = data.read()
        if (c < 0) throw EOFException()
        if (++read > 4096) throw IOException("Not a camera")
        if (c != '\n'.code) {
            if (c != '\r'.code) line.append(c.toChar())
            continue
        }
        if (line.isEmpty() && length >= 0) break // The end of the head
        val (name, value) = line.split(':', limit = 2).let { it[0] to it.getOrElse(1) { "" } }
        if (name.equals("content-length", ignoreCase = true)) length = value.trim().toIntOrNull() ?: -1
        line.setLength(0)
    }
    if (length > 8 shl 20) throw IOException("Not a camera")
    val picture = ByteArray(length)
    var at = 0
    while (at < length) {
        val n = data.read(picture, at, length - at)
        if (n < 0) throw EOFException()
        at += n
    }
    return picture
}
