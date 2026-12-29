package com.aerofiles.tv

import android.view.KeyEvent
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.EOFException
import java.io.IOException
import java.io.InputStream

class CornerTest {
    private fun part(body: ByteArray) =
        "--ffmpeg\r\nContent-type: image/jpeg\r\nContent-length: ${body.size}\r\n\r\n".toByteArray() + body + "\r\n".toByteArray()

    /** Gives one byte at a time, as a slow network may. */
    private fun slow(data: ByteArray) = object : InputStream() {
        var at = 0
        override fun read() = if (at < data.size) data[at++].toInt() and 255 else -1
        override fun read(b: ByteArray, off: Int, len: Int): Int {
            val c = read()
            if (c < 0) return -1
            b[off] = c.toByte()
            return 1
        }
    }

    @Test
    fun takesThePicturesOut() {
        val one = byteArrayOf(-1, -40, 13, 10, 13, 10, 7)
        val two = byteArrayOf(-1, -40, 9)
        for (data in listOf((part(one) + part(two)).inputStream(), slow(part(one) + part(two)))) {
            assertArrayEquals(one, nextPicture(data))
            assertArrayEquals(two, nextPicture(data))
            assertThrows(EOFException::class.java) { nextPicture(data) }
        }
    }

    @Test
    fun refusesWhatIsNoCamera() {
        assertThrows(IOException::class.java) { nextPicture(ByteArray(5000) { 65 }.inputStream()) }
        assertThrows(IOException::class.java) { nextPicture("Content-Length: 99999999\r\n\r\n".byteInputStream()) }
        assertThrows(EOFException::class.java) { nextPicture(part(ByteArray(50)).copyOf(80).inputStream()) }
    }

    @Test
    fun leavesTheNeededButtonsAlone() {
        for (b in listOf(KeyEvent.KEYCODE_BACK, KeyEvent.KEYCODE_HOME, KeyEvent.KEYCODE_DPAD_CENTER, KeyEvent.KEYCODE_5, 0)) {
            assertFalse(CameraButton.isFree(b))
        }
        assertTrue(CameraButton.isFree(KeyEvent.KEYCODE_PROG_RED))
        assertTrue(CameraButton.isFree(-747))
    }
}
