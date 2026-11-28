package de.tvspiegeln.receiver

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.os.Build
import android.util.Log
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

/** Spielt den PCM-Ton vom iPhone mit kleinem Puffer ab (geringe Verzögerung). */
class AudioPlayer {

    private class Chunk(val sampleRate: Int, val channels: Int, val pcm: ByteArray)

    private val queue = LinkedBlockingQueue<Chunk>()
    @Volatile private var running = true
    private var track: AudioTrack? = null
    private var sampleRate = 0
    private var channels = 0
    private val thread = Thread({ loop() }, "audio-player")

    init { thread.start() }

    fun play(sampleRate: Int, channels: Int, data: ByteArray, offset: Int, length: Int) {
        if (sampleRate !in 8_000..192_000 || channels !in 1..2 || length <= 0) return
        queue.offer(Chunk(sampleRate, channels, data.copyOfRange(offset, offset + length)))
        // Nicht mehr als ca. 0,3 s Ton puffern, sonst läuft der Ton dem Bild hinterher
        while (queue.size > MAX_CHUNKS) queue.poll()
    }

    fun flush() {
        queue.clear()
        runCatching { track?.pause(); track?.flush(); track?.play() }
    }

    fun release() {
        running = false
        thread.interrupt()
        runCatching { thread.join(500) }
    }

    private fun loop() {
        try {
            while (running) {
                val chunk = queue.poll(50, TimeUnit.MILLISECONDS) ?: continue
                if (track == null || chunk.sampleRate != sampleRate || chunk.channels != channels) {
                    createTrack(chunk.sampleRate, chunk.channels)
                }
                track?.write(chunk.pcm, 0, chunk.pcm.size)
            }
        } catch (_: InterruptedException) {
        } catch (e: Exception) {
            Log.w(TAG, "Audio-Fehler", e)
        } finally {
            runCatching { track?.stop() }
            runCatching { track?.release() }
            track = null
        }
    }

    private fun createTrack(rate: Int, ch: Int) {
        runCatching { track?.stop() }
        runCatching { track?.release() }
        val mask = if (ch == 1) AudioFormat.CHANNEL_OUT_MONO else AudioFormat.CHANNEL_OUT_STEREO
        val minBuffer = AudioTrack.getMinBufferSize(rate, mask, AudioFormat.ENCODING_PCM_16BIT)
        val builder = AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE)
                    .build()
            )
            .setAudioFormat(
                AudioFormat.Builder()
                    .setSampleRate(rate)
                    .setChannelMask(mask)
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .build()
            )
            .setTransferMode(AudioTrack.MODE_STREAM)
            .setBufferSizeInBytes(maxOf(minBuffer * 2, rate * ch * 2 / 10))
        if (Build.VERSION.SDK_INT >= 26) builder.setPerformanceMode(AudioTrack.PERFORMANCE_MODE_LOW_LATENCY)
        track = builder.build().also { it.play() }
        sampleRate = rate
        channels = ch
    }

    companion object {
        private const val TAG = "AudioPlayer"
        private const val MAX_CHUNKS = 12
    }
}
