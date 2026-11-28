package de.tvspiegeln.receiver

import android.media.MediaCodec
import android.media.MediaFormat
import android.os.Build
import android.util.Log
import android.view.Surface
import java.nio.ByteBuffer
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

/**
 * Hardware-H.264-Decoder, der jedes Bild sofort anzeigt (keine Pufferung).
 * Staut sich etwas auf, werden Bilder bis zum nächsten Schlüsselbild verworfen.
 */
class VideoDecoder(private val surface: Surface, private val onFirstFrame: () -> Unit) {

    private class Item(
        val isConfig: Boolean,
        val data: ByteArray,
        val timestampUs: Long = 0,
        val isKeyframe: Boolean = false,
        val width: Int = 0,
        val height: Int = 0,
        val sps: ByteArray? = null,
        val pps: ByteArray? = null,
    )

    private val queue = LinkedBlockingQueue<Item>()
    @Volatile private var running = true
    private var codec: MediaCodec? = null
    private var currentConfig: ByteArray? = null
    private var waitingForKeyframe = true
    private var firstFrameShown = false
    private val thread = Thread({ loop() }, "video-decoder")

    init { thread.start() }

    fun configure(width: Int, height: Int, sps: ByteArray, pps: ByteArray, raw: ByteArray) {
        queue.offer(Item(true, raw, width = width, height = height, sps = sps, pps = pps))
    }

    fun decode(data: ByteArray, timestampUs: Long, isKeyframe: Boolean) {
        queue.offer(Item(false, data, timestampUs, isKeyframe))
    }

    /** Nach einer Unterbrechung: auf neues Schlüsselbild warten und Übersicht wieder anzeigen. */
    fun reset() {
        queue.offer(Item(true, ByteArray(0)))
    }

    fun release() {
        running = false
        thread.interrupt()
        runCatching { thread.join(500) }
    }

    private fun loop() {
        val info = MediaCodec.BufferInfo()
        try {
            while (running) {
                val item = queue.poll(5, TimeUnit.MILLISECONDS)
                if (item != null) {
                    try {
                        handle(item, info)
                    } catch (e: Exception) {
                        Log.w(TAG, "Decoder-Fehler, starte neu", e)
                        releaseCodec()
                    }
                }
                codec?.let { runCatching { drain(it, info) } }
            }
        } catch (_: InterruptedException) {
        } finally {
            releaseCodec()
        }
    }

    private fun handle(item: Item, info: MediaCodec.BufferInfo) {
        if (item.isConfig) {
            if (item.data.isEmpty()) {           // reset()
                waitingForKeyframe = true
                firstFrameShown = false
                return
            }
            if (codec == null || !item.data.contentEquals(currentConfig)) {
                createCodec(item.width, item.height, item.sps!!, item.pps!!)
                currentConfig = item.data
            }
            return
        }

        val c = codec ?: return
        if (waitingForKeyframe && !item.isKeyframe) return
        if (!item.isKeyframe && queue.size > MAX_BACKLOG) {
            // Decoder kommt nicht hinterher -> lieber springen als verzögern
            waitingForKeyframe = true
            return
        }
        waitingForKeyframe = false

        var index = -1
        val deadline = System.nanoTime() + 100_000_000L
        while (index < 0 && running && System.nanoTime() < deadline) {
            index = c.dequeueInputBuffer(5_000)
            if (index < 0) drain(c, info)
        }
        if (index < 0) { waitingForKeyframe = true; return }

        val buffer = c.getInputBuffer(index) ?: return
        buffer.clear()
        if (item.data.size > buffer.capacity()) {
            c.queueInputBuffer(index, 0, 0, item.timestampUs, 0)
            waitingForKeyframe = true
            return
        }
        buffer.put(item.data)
        val flags = if (item.isKeyframe) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0
        c.queueInputBuffer(index, 0, item.data.size, item.timestampUs, flags)
    }

    private fun drain(c: MediaCodec, info: MediaCodec.BufferInfo) {
        while (true) {
            val index = c.dequeueOutputBuffer(info, 0)
            when {
                index >= 0 -> {
                    c.releaseOutputBuffer(index, true)   // sofort anzeigen
                    if (!firstFrameShown) { firstFrameShown = true; onFirstFrame() }
                }
                index == MediaCodec.INFO_TRY_AGAIN_LATER -> return
                else -> Unit // Formatänderung o. Ä.
            }
        }
    }

    private fun createCodec(width: Int, height: Int, sps: ByteArray, pps: ByteArray) {
        releaseCodec()
        fun format(lowLatency: Boolean) = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height).apply {
            setByteBuffer("csd-0", ByteBuffer.wrap(sps))
            setByteBuffer("csd-1", ByteBuffer.wrap(pps))
            setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, width * height)
            if (lowLatency) {
                if (Build.VERSION.SDK_INT >= 30) setInteger(MediaFormat.KEY_LOW_LATENCY, 1)
                setInteger(MediaFormat.KEY_PRIORITY, 0)
                // Herstellerspezifische Schalter (werden ignoriert, wenn unbekannt)
                setInteger("vendor.low-latency.enable", 1)
                setInteger("vdec-lowlatency", 1)
            }
        }
        val c = MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
        try {
            c.configure(format(true), surface, null, 0)
        } catch (e: Exception) {
            Log.w(TAG, "Low-Latency-Modus nicht unterstützt, normaler Modus", e)
            c.reset()
            c.configure(format(false), surface, null, 0)
        }
        c.start()
        codec = c
        waitingForKeyframe = true
    }

    private fun releaseCodec() {
        codec?.let {
            runCatching { it.stop() }
            runCatching { it.release() }
        }
        codec = null
        currentConfig = null
    }

    companion object {
        private const val TAG = "VideoDecoder"
        private const val MAX_BACKLOG = 6
    }
}
