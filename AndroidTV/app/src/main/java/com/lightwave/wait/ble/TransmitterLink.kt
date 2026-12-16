package com.lightwave.wait.ble

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.location.LocationManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import com.lightwave.wait.core.Adverts
import com.lightwave.wait.core.CueBuilder
import com.lightwave.wait.core.KeyValue
import com.lightwave.wait.core.Transmitter
import java.util.UUID

/**
 * Bluetooth link to the ESP32 transmitter, the same way Park Pulse on Apple TV links it: the relay
 * service A7830001, and a write of "<hex>|<ms>" to the TX characteristic A7830002 puts that packet
 * on air for that many milliseconds (ms clamped to 60...12000; the newest write wins).
 *
 * Every method and every change of state runs on the main thread; Android's Bluetooth callbacks
 * arrive on other threads and are handed over.
 */
@SuppressLint("MissingPermission")
class TransmitterLink(private val app: Context, private val prefs: KeyValue) : Transmitter {
    private sealed class State {
        object Off : State()
        object Unauthorized : State()
        object Idle : State()
        object Searching : State()
        data class Connecting(val name: String) : State()
        data class Ready(val name: String) : State()
        data class Failed(val why: String) : State()
    }

    /** Called (main thread) whenever the label, the link or the last packet changes. */
    var onChange: (() -> Unit)? = null
    /** Called when linking needs a permission that only a screen can ask for. */
    var askPermission: (() -> Unit)? = null

    private val main = Handler(Looper.getMainLooper())
    private var state: State = State.Idle
    private var wantLink = false
    private var scanning = false
    private var gatt: BluetoothGatt? = null
    private var tx: BluetoothGattCharacteristic? = null
    private var linkName = "MM_ESP"
    private var mtu = 23
    private var discovering = false
    private var pending: ByteArray? = null
    private var writing = false
    private var writeStarted = 0L
    private var receiverOn = false

    override var lastSent: String? = null
        private set

    override val stateLabel: String
        get() = when (val s = state) {
            State.Off -> "Bluetooth is off"
            State.Unauthorized -> "Bluetooth not allowed for Park Pulse"
            State.Idle -> "Not linked"
            State.Searching -> "Looking for the transmitter…"
            is State.Connecting -> "Linking to ${s.name}…"
            is State.Ready -> "Linked to ${s.name}"
            is State.Failed -> s.why
        }

    override val isReady: Boolean get() = state is State.Ready

    private val savedAddress: String? get() = prefs.get(SAVED_KEY)

    private fun set(next: State) {
        if (next == state) return
        state = next
        onChange?.invoke()
    }

    private fun adapter(): BluetoothAdapter? =
        (app.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)?.adapter

    /** What Android wants granted before this app may look for and link Bluetooth devices. */
    fun neededPermissions(): Array<String> = when {
        Build.VERSION.SDK_INT >= 31 -> arrayOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT)
        Build.VERSION.SDK_INT >= 23 -> arrayOf(Manifest.permission.ACCESS_FINE_LOCATION)
        else -> emptyArray()
    }

    fun hasPermission(): Boolean {
        if (Build.VERSION.SDK_INT < 23) return true
        return neededPermissions().all { app.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }
    }

    /** Links at launch. Asks for the Bluetooth permission only the first time. */
    fun connectAtLaunch() {
        val askedBefore = prefs.get(ASKED_KEY) != null
        link(ask = !askedBefore)
    }

    /** Links because someone pressed Link (on the TV or the phone page). */
    override fun connect() = link(ask = true)

    /** The permission question was answered; carry on if it was a yes. */
    fun permissionAnswered() {
        if (wantLink) link(ask = false)
    }

    private fun link(ask: Boolean) {
        wantLink = true
        listenForBluetoothSwitch()
        if (!hasPermission() && adapter() != null) {
            set(State.Unauthorized)
            if (ask && askPermission != null) {
                prefs.put(ASKED_KEY, "1")
                askPermission?.invoke()
            }
            return
        }
        beginLink()
    }

    override fun disconnect(forget: Boolean) {
        wantLink = false
        main.removeCallbacks(searchTimeout)
        main.removeCallbacks(retry)
        main.removeCallbacks(connectTimeout)
        stopScan()
        closeGatt()
        if (forget) prefs.put(SAVED_KEY, null)
        set(State.Idle)
    }

    /** Puts one packet on air. False when the link isn't ready. */
    override fun send(hex: String, durationMs: Int): Boolean {
        if (gatt == null || tx == null || state !is State.Ready) return false
        val canonical = CueBuilder.canonicalHex(hex)
        if (canonical.length < 6) return false
        val ms = durationMs.coerceIn(60, 12_000)
        pending = "$canonical|$ms".toByteArray(Charsets.UTF_8)
        lastSent = canonical
        flush()
        onChange?.invoke()
        return true
    }

    /** Android takes one write at a time; a newer packet replaces one still waiting. */
    private fun flush() {
        val g = gatt ?: return
        val c = tx ?: return
        if (writing && SystemClock.elapsedRealtime() - writeStarted < 1_500) return
        val data = pending ?: return
        pending = null
        val props = c.properties
        val fitsNoResponse = props and BluetoothGattCharacteristic.PROPERTY_WRITE_NO_RESPONSE != 0 && data.size <= mtu - 3
        val type = when {
            fitsNoResponse -> BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE
            props and BluetoothGattCharacteristic.PROPERTY_WRITE != 0 -> BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT
            else -> BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE
        }
        val started = try {
            if (Build.VERSION.SDK_INT >= 33) {
                g.writeCharacteristic(c, data, type) == 0 // BluetoothStatusCodes.SUCCESS
            } else {
                c.writeType = type
                @Suppress("DEPRECATION")
                c.value = data
                @Suppress("DEPRECATION")
                g.writeCharacteristic(c)
            }
        } catch (e: Exception) {
            false
        }
        writing = started
        writeStarted = SystemClock.elapsedRealtime()
    }

    private fun beginLink() {
        if (!wantLink) return
        val adapter = adapter()
        if (adapter == null || !app.packageManager.hasSystemFeature(PackageManager.FEATURE_BLUETOOTH_LE)) {
            set(State.Failed("This TV has no Bluetooth LE"))
            return
        }
        if (!hasPermission()) {
            set(State.Unauthorized)
            return
        }
        if (!adapter.isEnabled) {
            set(State.Off)
            return
        }
        if (gatt != null) return // linked, or a link is on its way
        if (scanning) return
        val scanner = adapter.bluetoothLeScanner
        if (scanner == null) {
            set(State.Off)
            return
        }
        try {
            scanner.startScan(null, ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build(), scanCallback)
        } catch (e: Exception) {
            set(State.Failed("Couldn't look for the transmitter: ${e.message ?: "Bluetooth refused"}"))
            scheduleRetry(RETRY_MS)
            return
        }
        scanning = true
        set(State.Searching)
        main.removeCallbacks(searchTimeout)
        main.postDelayed(searchTimeout, SEARCH_MS)
    }

    private val searchTimeout = Runnable {
        if (state != State.Searching) return@Runnable
        stopScan()
        set(
            State.Failed(
                if (locationOff()) "No transmitter found. Android needs Location switched on in this TV's settings to find Bluetooth devices."
                else "No transmitter found. Make sure it's powered and not linked to a phone."
            )
        )
        // A transmitter linked before is looked for again and again, so it links when it comes on.
        if (savedAddress != null) scheduleRetry(SEARCH_AGAIN_MS)
    }

    private val retry = Runnable { beginLink() }

    private fun scheduleRetry(ms: Long) {
        if (!wantLink) return
        main.removeCallbacks(retry)
        main.postDelayed(retry, ms)
    }

    private val connectTimeout = Runnable {
        if (state is State.Connecting && tx == null) {
            closeGatt()
            set(State.Failed("Couldn't link: the transmitter didn't answer"))
            scheduleRetry(RETRY_MS)
        }
    }

    private fun stopScan() {
        if (!scanning) return
        scanning = false
        try { adapter()?.bluetoothLeScanner?.stopScan(scanCallback) } catch (e: Exception) { }
    }

    private fun closeGatt() {
        val g = gatt
        gatt = null
        tx = null
        pending = null
        writing = false
        discovering = false
        if (g != null) {
            try { g.disconnect() } catch (e: Exception) { }
            try { g.close() } catch (e: Exception) { }
        }
    }

    /** Android 6 to 11 report no Bluetooth devices while Location is switched off. */
    private fun locationOff(): Boolean {
        if (Build.VERSION.SDK_INT < 23 || Build.VERSION.SDK_INT > 30) return false
        return try {
            if (Build.VERSION.SDK_INT >= 28) {
                val lm = app.getSystemService(Context.LOCATION_SERVICE) as? LocationManager
                lm != null && !lm.isLocationEnabled
            } else {
                @Suppress("DEPRECATION")
                android.provider.Settings.Secure.getInt(
                    app.contentResolver,
                    android.provider.Settings.Secure.LOCATION_MODE,
                    android.provider.Settings.Secure.LOCATION_MODE_OFF
                ) == android.provider.Settings.Secure.LOCATION_MODE_OFF
            }
        } catch (e: Exception) { false }
    }

    private val scanCallback = object : ScanCallback() {
        override fun onScanResult(callbackType: Int, result: ScanResult) {
            val device = result.device ?: return
            val record = result.scanRecord?.bytes
            val connectable = Build.VERSION.SDK_INT < 26 || result.isConnectable
            val name = try { device.name } catch (e: Exception) { null }
            main.post { found(device, name, record, connectable) }
        }

        override fun onScanFailed(errorCode: Int) {
            main.post {
                scanning = false
                main.removeCallbacks(searchTimeout)
                if (state == State.Searching) {
                    set(State.Failed("Couldn't look for the transmitter (Bluetooth error $errorCode)"))
                    scheduleRetry(SEARCH_AGAIN_MS)
                }
            }
        }
    }

    private fun found(device: BluetoothDevice, name: String?, record: ByteArray?, connectable: Boolean) {
        if (state != State.Searching || !scanning || !connectable) return
        val saved = savedAddress
        // The remembered transmitter first and only; with none remembered, the first one heard.
        if (saved != null) {
            if (!device.address.equals(saved, ignoreCase = true)) return
        } else if (!Adverts.isTransmitter(name, record)) {
            return
        }
        stopScan()
        main.removeCallbacks(searchTimeout)
        linkName = Adverts.parse(record).localName ?: name ?: "MM_ESP"
        set(State.Connecting(linkName))
        mtu = 23
        discovering = false
        val g = try {
            if (Build.VERSION.SDK_INT >= 23) device.connectGatt(app, false, gattCallback, BluetoothDevice.TRANSPORT_LE)
            else device.connectGatt(app, false, gattCallback)
        } catch (e: Exception) {
            null
        }
        if (g == null) {
            set(State.Failed("Couldn't link: Bluetooth refused"))
            scheduleRetry(RETRY_MS)
            return
        }
        gatt = g
        main.removeCallbacks(connectTimeout)
        main.postDelayed(connectTimeout, CONNECT_MS)
    }

    private fun discover(g: BluetoothGatt) {
        if (discovering || g !== gatt) return
        discovering = true
        try { g.discoverServices() } catch (e: Exception) { }
    }

    private val gattCallback = object : BluetoothGattCallback() {
        override fun onConnectionStateChange(g: BluetoothGatt, status: Int, newState: Int) {
            main.post {
                if (g !== gatt) {
                    try { g.close() } catch (e: Exception) { }
                    return@post
                }
                if (newState == BluetoothProfile.STATE_CONNECTED && status == BluetoothGatt.GATT_SUCCESS) {
                    prefs.put(SAVED_KEY, g.device.address)
                    // Room for a whole packet in one write (the transmitter offers 247).
                    val asked = try { g.requestMtu(247) } catch (e: Exception) { false }
                    if (asked) main.postDelayed({ discover(g) }, 2_000) else discover(g)
                } else if (newState == BluetoothProfile.STATE_DISCONNECTED) {
                    val wasReady = tx != null
                    main.removeCallbacks(connectTimeout)
                    closeGatt()
                    if (!wantLink) {
                        set(State.Idle)
                    } else if (wasReady) {
                        set(State.Connecting(linkName))
                        scheduleRetry(500)
                    } else {
                        set(State.Failed("Couldn't link: Bluetooth error $status"))
                        scheduleRetry(RETRY_MS)
                    }
                }
            }
        }

        override fun onMtuChanged(g: BluetoothGatt, newMtu: Int, status: Int) {
            main.post {
                if (g !== gatt) return@post
                if (status == BluetoothGatt.GATT_SUCCESS) mtu = newMtu
                discover(g)
            }
        }

        override fun onServicesDiscovered(g: BluetoothGatt, status: Int) {
            main.post {
                if (g !== gatt) return@post
                main.removeCallbacks(connectTimeout)
                if (status != BluetoothGatt.GATT_SUCCESS) {
                    // The look inside the device failed; that says nothing about what it is. Try again.
                    closeGatt()
                    if (wantLink) {
                        set(State.Failed("Couldn't link: Bluetooth error $status"))
                        scheduleRetry(RETRY_MS)
                    } else {
                        set(State.Idle)
                    }
                    return@post
                }
                val service = g.getService(UUID.fromString(Adverts.SERVICE_UUID))
                if (service == null) {
                    // Not a transmitter after all: let go of it and stop, so Link starts a fresh search.
                    wantLink = false
                    closeGatt()
                    prefs.put(SAVED_KEY, null)
                    set(State.Failed("That device has no transmitter service"))
                    return@post
                }
                val c = service.getCharacteristic(UUID.fromString(Adverts.TRANSMIT_UUID))
                if (c == null) {
                    wantLink = false
                    closeGatt()
                    set(State.Failed("Transmitter has no TX characteristic"))
                    return@post
                }
                tx = c
                set(State.Ready(linkName))
            }
        }

        override fun onCharacteristicWrite(g: BluetoothGatt, c: BluetoothGattCharacteristic, status: Int) {
            main.post {
                if (g !== gatt) return@post
                writing = false
                flush()
            }
        }
    }

    /** Bluetooth switched on or off in the TV's settings. */
    private fun listenForBluetoothSwitch() {
        if (receiverOn) return
        receiverOn = true
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                when (intent.getIntExtra(BluetoothAdapter.EXTRA_STATE, BluetoothAdapter.ERROR)) {
                    BluetoothAdapter.STATE_ON -> if (wantLink) beginLink()
                    BluetoothAdapter.STATE_OFF, BluetoothAdapter.STATE_TURNING_OFF -> {
                        scanning = false
                        main.removeCallbacks(searchTimeout)
                        main.removeCallbacks(retry)
                        main.removeCallbacks(connectTimeout)
                        closeGatt()
                        if (wantLink) set(State.Off)
                    }
                }
            }
        }
        val filter = IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED)
        try {
            if (Build.VERSION.SDK_INT >= 33) app.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
            else app.registerReceiver(receiver, filter)
        } catch (e: Exception) {
            receiverOn = false
        }
    }

    companion object {
        private const val SAVED_KEY = "transmitter.device"
        private const val ASKED_KEY = "transmitter.asked"
        private const val SEARCH_MS = 30_000L
        private const val SEARCH_AGAIN_MS = 30_000L
        private const val RETRY_MS = 3_000L
        private const val CONNECT_MS = 20_000L
    }
}
