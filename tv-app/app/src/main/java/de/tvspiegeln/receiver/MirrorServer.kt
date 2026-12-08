package de.tvspiegeln.receiver

import android.util.Log
import java.io.BufferedInputStream
import java.io.DataInputStream
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.nio.ByteBuffer

/**
 * Nimmt die Verbindung vom iPhone an und zerlegt den Datenstrom in Pakete.
 * Format (Big-Endian): [Typ 1][Flags 1][Länge 4][Zeitstempel µs 8][Nutzdaten]
 */
class MirrorServer(private val listener: Listener) {

    interface Listener {
        fun onListening(port: Int)
        fun onClientConnected(address: String)
        fun onClientDisconnected()
        fun onVideoConfig(width: Int, height: Int, sps: ByteArray, pps: ByteArray, raw: ByteArray)
        fun onVideoFrame(data: ByteArray, timestampUs: Long, isKeyframe: Boolean)
        fun onAudio(sampleRate: Int, channels: Int, pcm: ByteArray, offset: Int, length: Int)
    }

    @Volatile private var running = false
    private var serverSocket: ServerSocket? = null
    @Volatile private var client: Socket? = null

    fun start() {
        running = true
        Thread({ acceptLoop() }, "mirror-accept").start()
    }

    /** Schickt dem iPhone ein Byte = Bitte um ein neues Schlüsselbild. */
    fun requestKeyframe() {
        val socket = client ?: return
        try {
            synchronized(this) { socket.getOutputStream().apply { write(1); flush() } }
        } catch (_: Exception) {
        }
    }

    fun stop() {
        running = false
        runCatching { serverSocket?.close() }
        runCatching { client?.close() }
    }

    private fun acceptLoop() {
        try {
            val server = ServerSocket().apply {
                reuseAddress = true
                bind(InetSocketAddress(0))
            }
            serverSocket = server
            listener.onListening(server.localPort)
            while (running) {
                val socket = server.accept()
                // Nur ein iPhone gleichzeitig: alte Verbindung schließen
                runCatching { client?.close() }
                client = socket
                Thread({ handle(socket) }, "mirror-client").start()
            }
        } catch (e: Exception) {
            if (running) Log.e(TAG, "Server-Fehler", e)
        }
    }

    private fun handle(socket: Socket) {
        try {
            socket.tcpNoDelay = true
            socket.receiveBufferSize = 1 shl 20
            val input = DataInputStream(BufferedInputStream(socket.getInputStream(), 1 shl 18))
            listener.onClientConnected(socket.inetAddress?.hostAddress ?: "")
            while (running && !socket.isClosed) {
                val type = input.readUnsignedByte()
                val flags = input.readUnsignedByte()
                val length = input.readInt()
                val timestamp = input.readLong()
                if (length < 0 || length > MAX_PACKET) throw IllegalStateException("Ungültige Paketgröße $length")
                val payload = ByteArray(length)
                input.readFully(payload)
                when (type) {
                    TYPE_VIDEO_CONFIG -> parseConfig(payload)
                    TYPE_VIDEO_FRAME -> listener.onVideoFrame(payload, timestamp, flags and 1 != 0)
                    TYPE_AUDIO -> if (length > 5) {
                        val buf = ByteBuffer.wrap(payload)
                        val sampleRate = buf.int
                        val channels = buf.get().toInt() and 0xFF
                        listener.onAudio(sampleRate, channels, payload, 5, length - 5)
                    }
                }
            }
        } catch (e: Exception) {
            Log.i(TAG, "Verbindung beendet: ${e.message}")
        } finally {
            runCatching { socket.close() }
            if (client === socket) {
                client = null
                listener.onClientDisconnected()
            }
        }
    }

    private fun parseConfig(payload: ByteArray) {
        if (payload.size < 8) return
        val buf = ByteBuffer.wrap(payload)
        val width = buf.short.toInt() and 0xFFFF
        val height = buf.short.toInt() and 0xFFFF
        val nals = splitAnnexB(payload, 4)
        val sps = nals.firstOrNull { nalType(it) == 7 } ?: return
        val pps = nals.firstOrNull { nalType(it) == 8 } ?: return
        listener.onVideoConfig(width, height, sps, pps, payload)
    }

    companion object {
        private const val TAG = "MirrorServer"
        const val TYPE_VIDEO_CONFIG = 1
        const val TYPE_VIDEO_FRAME = 2
        const val TYPE_AUDIO = 3
        private const val MAX_PACKET = 16 * 1024 * 1024

        /** NAL-Typ eines NAL mit Startcode (00 00 00 01). */
        private fun nalType(nalWithStartCode: ByteArray): Int =
            if (nalWithStartCode.size > 4) nalWithStartCode[4].toInt() and 0x1F else -1

        /** Teilt Annex-B-Daten in einzelne NALs (jeweils mit 4-Byte-Startcode). */
        fun splitAnnexB(data: ByteArray, from: Int): List<ByteArray> {
            val starts = ArrayList<Int>()
            var i = from
            while (i + 3 < data.size) {
                if (data[i].toInt() == 0 && data[i + 1].toInt() == 0 && data[i + 2].toInt() == 0 && data[i + 3].toInt() == 1) {
                    starts.add(i)
                    i += 4
                } else {
                    i++
                }
            }
            return starts.mapIndexed { index, start ->
                val end = if (index + 1 < starts.size) starts[index + 1] else data.size
                data.copyOfRange(start, end)
            }
        }
    }
}
