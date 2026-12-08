package de.tvspiegeln.receiver

import android.media.MediaCodec
import android.media.MediaCodecList
import android.media.MediaFormat
import android.util.Log
import java.nio.ByteBuffer
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

/**
 * Diagnose: Dekodiert gelegentlich ein Schlüsselbild zusätzlich mit dem Software-Decoder
 * von Android und misst seine durchschnittliche Helligkeit (0–255).
 * So lässt sich unterscheiden, ob vom iPhone wirklich ein Bild kommt (Helligkeit > ~20)
 * oder ob schon die gesendeten Bilder schwarz sind (Helligkeit ~16).
 */
class KeyframeProbe {

    private class Job(val width: Int, val height: Int, val sps: ByteArray, val pps: ByteArray, val config: ByteArray, val frame: ByteArray)

    @Volatile var brightness = -1; private set
    @Volatile var status = "wartet"; private set

    private val queue = LinkedBlockingQueue<Job>(1)
    @Volatile private var running = true
    private var codec: MediaCodec? = null
    private var codecConfig: ByteArray? = null
    private var lastSubmit = 0L
    private val thread = Thread({ loop() }, "keyframe-probe")

    init { thread.start() }

    fun submit(width: Int, height: Int, sps: ByteArray, pps: ByteArray, config: ByteArray, frame: ByteArray) {
        val now = System.currentTimeMillis()
        if (now - lastSubmit < 2000) return
        lastSubmit = now
        queue.clear()
        queue.offer(Job(width, height, sps, pps, config, frame))
    }

    fun release() {
        running = false
        thread.interrupt()
    }

    private fun loop() {
        try {
            while (running) {
                val job = queue.poll(200, TimeUnit.MILLISECONDS) ?: continue
                try {
                    probe(job)
                } catch (e: Exception) {
                    Log.w(TAG, "Test-Dekodierung fehlgeschlagen", e)
                    status = "Fehler: ${e.javaClass.simpleName}"
                    releaseCodec()
                }
            }
        } catch (_: InterruptedException) {
        } finally {
            releaseCodec()
        }
    }

    private fun probe(job: Job) {
        if (codec == null || !job.config.contentEquals(codecConfig)) {
            releaseCodec()
            val name = softwareDecoderName()
            if (name == null) { status = "kein Software-Decoder"; return }
            val format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, job.width, job.height).apply {
                setByteBuffer("csd-0", ByteBuffer.wrap(job.sps))
                setByteBuffer("csd-1", ByteBuffer.wrap(job.pps))
                setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, job.width * job.height)
            }
            val c = MediaCodec.createByCodecName(name)
            c.configure(format, null, null, 0)
            c.start()
            codec = c
            codecConfig = job.config
        } else {
            codec?.flush()
        }
        val c = codec ?: return

        val inIndex = c.dequeueInputBuffer(200_000)
        if (inIndex < 0) { status = "Decoder belegt"; return }
        c.getInputBuffer(inIndex)!!.apply { clear(); put(job.frame) }
        c.queueInputBuffer(inIndex, 0, job.frame.size, 0, 0)
        val eosIndex = c.dequeueInputBuffer(200_000)
        if (eosIndex >= 0) c.queueInputBuffer(eosIndex, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)

        val info = MediaCodec.BufferInfo()
        val deadline = System.currentTimeMillis() + 1500
        while (System.currentTimeMillis() < deadline) {
            val outIndex = c.dequeueOutputBuffer(info, 50_000)
            if (outIndex >= 0) {
                if (info.size > 0) {
                    brightness = measure(c, outIndex, info, job.width, job.height)
                    status = "ok"
                    c.releaseOutputBuffer(outIndex, false)
                    return
                }
                c.releaseOutputBuffer(outIndex, false)
                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
            }
        }
        status = "kein Bild dekodiert"
    }

    /** Mittlere Helligkeit (Y-Ebene) an 32 × 18 Messpunkten. */
    private fun measure(c: MediaCodec, index: Int, info: MediaCodec.BufferInfo, width: Int, height: Int): Int {
        var sum = 0L
        var count = 0
        val image = runCatching { c.getOutputImage(index) }.getOrNull()
        if (image != null) {
            val plane = image.planes[0]
            val buf = plane.buffer
            val w = image.width
            val h = image.height
            for (gy in 0 until 18) for (gx in 0 until 32) {
                val x = (gx * w + w / 2) / 32
                val y = (gy * h + h / 2) / 18
                val pos = y * plane.rowStride + x * plane.pixelStride
                if (pos < buf.limit()) { sum += buf.get(pos).toInt() and 0xFF; count++ }
            }
            image.close()
        } else {
            val buf = c.getOutputBuffer(index) ?: return -1
            for (gy in 0 until 18) for (gx in 0 until 32) {
                val x = (gx * width + width / 2) / 32
                val y = (gy * height + height / 2) / 18
                val pos = info.offset + y * width + x
                if (pos < info.offset + info.size) { sum += buf.get(pos).toInt() and 0xFF; count++ }
            }
        }
        return if (count > 0) (sum / count).toInt() else -1
    }

    private fun softwareDecoderName(): String? =
        MediaCodecList(MediaCodecList.ALL_CODECS).codecInfos.firstOrNull { info ->
            !info.isEncoder &&
                info.supportedTypes.any { it.equals(MediaFormat.MIMETYPE_VIDEO_AVC, ignoreCase = true) } &&
                (info.name.startsWith("c2.android.") || info.name.startsWith("OMX.google."))
        }?.name

    private fun releaseCodec() {
        codec?.let {
            runCatching { it.stop() }
            runCatching { it.release() }
        }
        codec = null
        codecConfig = null
    }

    companion object {
        private const val TAG = "KeyframeProbe"
    }
}
