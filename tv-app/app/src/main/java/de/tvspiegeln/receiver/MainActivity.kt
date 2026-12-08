package de.tvspiegeln.receiver

import android.app.Activity
import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.KeyEvent
import android.provider.Settings
import android.util.Log
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.WindowManager
import android.widget.TextView
import java.net.Inet4Address
import java.net.NetworkInterface

class MainActivity : Activity(), SurfaceHolder.Callback, MirrorServer.Listener {

    private lateinit var overlay: View
    private lateinit var title: TextView
    private lateinit var hint: TextView
    private lateinit var info: TextView
    private lateinit var stats: TextView
    private val handler = Handler(Looper.getMainLooper())
    private val statsUpdater = object : Runnable {
        override fun run() {
            updateStats()
            handler.postDelayed(this, 1000)
        }
    }

    private var server: MirrorServer? = null
    private var decoder: VideoDecoder? = null
    private var audio: AudioPlayer? = null
    private var nsdManager: NsdManager? = null
    private var registration: NsdManager.RegistrationListener? = null
    private var multicastLock: WifiManager.MulticastLock? = null

    private val prefs by lazy { getSharedPreferences("einstellungen", Context.MODE_PRIVATE) }

    private val tvName: String by lazy {
        val name = if (Build.VERSION.SDK_INT >= 25) Settings.Global.getString(contentResolver, Settings.Global.DEVICE_NAME) else null
        name?.takeIf { it.isNotBlank() } ?: "Philips TV"
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        setContentView(R.layout.activity_main)
        overlay = findViewById(R.id.overlay)
        title = findViewById(R.id.title)
        hint = findViewById(R.id.hint)
        info = findViewById(R.id.info)
        stats = findViewById(R.id.stats)
        findViewById<SurfaceView>(R.id.video).holder.addCallback(this)
        nsdManager = getSystemService(Context.NSD_SERVICE) as NsdManager
        showWaiting()
    }

    // MARK: Surface-Lebenszyklus = Empfänger-Lebenszyklus

    override fun surfaceCreated(holder: SurfaceHolder) {
        decoder = VideoDecoder(
            holder.surface,
            onFirstFrame = { runOnUiThread { overlay.visibility = View.GONE } },
            onNeedKeyframe = { server?.requestKeyframe() },
            lowLatency = prefs.getBoolean(PREF_LOW_LATENCY, false),
        )
        audio = AudioPlayer()
        acquireMulticastLock()
        server = MirrorServer(this).also { it.start() }
    }

    override fun onResume() {
        super.onResume()
        handler.post(statsUpdater)
    }

    override fun onPause() {
        handler.removeCallbacks(statsUpdater)
        super.onPause()
    }

    /** OK-Taste der Fernbedienung blendet die Diagnose-Anzeige ein/aus. */
    override fun onKeyDown(keyCode: Int, event: KeyEvent): Boolean {
        if (keyCode == KeyEvent.KEYCODE_DPAD_CENTER || keyCode == KeyEvent.KEYCODE_ENTER) {
            stats.visibility = if (stats.visibility == View.VISIBLE) View.GONE else View.VISIBLE
            return true
        }
        if (keyCode == KeyEvent.KEYCODE_DPAD_UP || keyCode == KeyEvent.KEYCODE_DPAD_DOWN) {
            val d = decoder ?: return true
            val enabled = !d.lowLatencyPreferred
            d.setLowLatency(enabled)
            prefs.edit().putBoolean(PREF_LOW_LATENCY, enabled).apply()
            stats.visibility = View.VISIBLE
            updateStats()
            return true
        }
        return super.onKeyDown(keyCode, event)
    }

    private fun updateStats() {
        val d = decoder ?: return
        stats.text = "Empfangen: ${d.framesReceived} Bilder (${d.keyframesReceived} Schlüsselbilder)\n" +
            "Angezeigt: ${d.framesDecoded}   Verworfen: ${d.framesDropped}\n" +
            "Schlüsselbild angefordert: ${d.keyframeRequests}   Fehler: ${d.decoderErrors}\n" +
            "Decoder: ${d.codecName}   Low-Latency: ${if (d.lowLatencyPreferred) "an" else "aus"} (Pfeil ↑/↓)\n" +
            "Test-Helligkeit: ${if (d.probe.brightness >= 0) d.probe.brightness.toString() else "–"} (${d.probe.status})"
    }

    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) = Unit

    override fun surfaceDestroyed(holder: SurfaceHolder) {
        unregisterService()
        server?.stop(); server = null
        decoder?.release(); decoder = null
        audio?.release(); audio = null
        multicastLock?.let { runCatching { it.release() } }
        multicastLock = null
    }

    // MARK: MirrorServer.Listener (Hintergrund-Threads)

    override fun onListening(port: Int) {
        registerService(port)
        runOnUiThread { info.text = "$tvName  ·  ${localIp() ?: "keine Netzwerkadresse"}" }
    }

    override fun onClientConnected(address: String) {
        decoder?.reset()
        runOnUiThread {
            title.text = "iPhone verbunden"
            hint.text = "Bild wird geladen…"
        }
    }

    override fun onClientDisconnected() {
        decoder?.reset()
        audio?.flush()
        runOnUiThread { showWaiting() }
    }

    override fun onVideoConfig(width: Int, height: Int, sps: ByteArray, pps: ByteArray, raw: ByteArray) {
        decoder?.configure(width, height, sps, pps, raw)
    }

    override fun onVideoFrame(data: ByteArray, timestampUs: Long, isKeyframe: Boolean) {
        decoder?.decode(data, timestampUs, isKeyframe)
    }

    override fun onAudio(sampleRate: Int, channels: Int, pcm: ByteArray, offset: Int, length: Int) {
        audio?.play(sampleRate, channels, pcm, offset, length)
    }

    // MARK: Hilfsfunktionen

    private fun showWaiting() {
        overlay.visibility = View.VISIBLE
        title.text = "Bereit zum Empfangen"
        hint.text = "Öffne auf dem iPhone die App „TV Spiegeln“\nund tippe auf „Übertragung starten“."
    }

    private fun registerService(port: Int) {
        val serviceInfo = NsdServiceInfo().apply {
            serviceName = tvName
            serviceType = SERVICE_TYPE
            setPort(port)
        }
        val listener = object : NsdManager.RegistrationListener {
            override fun onServiceRegistered(info: NsdServiceInfo) { Log.i(TAG, "Angemeldet als ${info.serviceName}") }
            override fun onRegistrationFailed(info: NsdServiceInfo, errorCode: Int) { Log.e(TAG, "NSD-Fehler $errorCode") }
            override fun onServiceUnregistered(info: NsdServiceInfo) = Unit
            override fun onUnregistrationFailed(info: NsdServiceInfo, errorCode: Int) = Unit
        }
        registration = listener
        nsdManager?.registerService(serviceInfo, NsdManager.PROTOCOL_DNS_SD, listener)
    }

    private fun unregisterService() {
        registration?.let { runCatching { nsdManager?.unregisterService(it) } }
        registration = null
    }

    private fun acquireMulticastLock() {
        val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager ?: return
        multicastLock = wifi.createMulticastLock("tvspiegeln").apply {
            setReferenceCounted(false)
            runCatching { acquire() }
        }
    }

    private fun localIp(): String? = runCatching {
        NetworkInterface.getNetworkInterfaces().toList()
            .filter { it.isUp && !it.isLoopback }
            .flatMap { it.inetAddresses.toList() }
            .firstOrNull { it is Inet4Address && it.isSiteLocalAddress }
            ?.hostAddress
    }.getOrNull()

    companion object {
        private const val TAG = "TVSpiegeln"
        private const val SERVICE_TYPE = "_tvspiegeln._tcp"
        private const val PREF_LOW_LATENCY = "low_latency"
    }
}
