@file:Suppress("DEPRECATION", "OVERRIDE_DEPRECATION")

package app.coastal.board

import android.Manifest.permission.*
import android.annotation.SuppressLint
import android.bluetooth.*
import android.bluetooth.le.*
import android.content.Context
import android.content.pm.PackageManager.PERMISSION_GRANTED
import android.os.*
import android.util.Log
import android.util.SparseArray
import android.location.LocationManager
import android.provider.Settings
import app.coastal.core.*
import java.util.UUID

val scanPermissions get() = if (Build.VERSION.SDK_INT >= 31) arrayOf(BLUETOOTH_SCAN, BLUETOOTH_CONNECT)
    else arrayOf(ACCESS_FINE_LOCATION)
/// Before Android 12, only a search needs location. A saved board connects without asking for anything.
val connectPermissions: Array<String> get() = if (Build.VERSION.SDK_INT >= 31) arrayOf(BLUETOOTH_CONNECT) else emptyArray()

fun Context.allowed(permission: String) = checkSelfPermission(permission) == PERMISSION_GRANTED
fun Context.needsLocationSwitch(): Boolean = when {
    Build.VERSION.SDK_INT >= 31 -> false
    Build.VERSION.SDK_INT >= 28 -> !getSystemService(LocationManager::class.java).isLocationEnabled
    else -> Settings.Secure.getInt(contentResolver, Settings.Secure.LOCATION_MODE, 0) == 0
}

data class Nearby(val address: String, val hint: Advertisement, val unsupported: String? = null, val rssi: Int? = null)

/// The scan has no filter, so most records come from other people's devices. Those are dropped by name and service alone.
fun ScanRecord.nearby(address: String, connectable: Boolean): Nearby? {
    val services = serviceUuids.orEmpty().map { it.uuid.toString().uppercase() }.toSet()
    val name = deviceName.orEmpty()
    val why = when (Advertisement.kind(name, services)) {
        "board" -> null
        "v1" -> "First-generation boards aren’t supported."
        "rev" -> "Rev scooters aren’t supported."
        else -> return null
    }
    if (why != null) return Nearby(address, Advertisement(name.take(48), null, null), why)
    // Android 11 returns no data at all for a record it couldn't parse.
    val blocks: SparseArray<ByteArray>? = manufacturerSpecificData
    val id = listOf(0, 2).firstOrNull { (blocks?.get(it)?.size ?: 0) in setOf(6, 13) }
    return Advertisement.parse(name, services, connectable, id, id?.let { blocks?.get(it) })?.let { Nearby(address, it) }
}

// Permission checks precede each operation. Revocation can still race a framework call.
@SuppressLint("MissingPermission")
class AndroidRadio(private val context: Context, publish: (BoardState) -> Unit) : Radio {
    private val main = Handler(Looper.getMainLooper())
    private val adapter get() = context.getSystemService(BluetoothManager::class.java)?.adapter
    private var gatt: BluetoothGatt? = null
    private var scan: ScanCallback? = null
    private var scanner: BluetoothLeScanner? = null
    private var fields = emptyMap<Field, BluetoothGattCharacteristic>()
    private val cccd = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")
    val session = Session(this, publish)

    private fun attempt(permissions: Array<String> = connectPermissions, action: () -> Boolean): Boolean = try {
        permissions.all(context::allowed) && action()
    } catch (error: RuntimeException) {
        Log.w("Coastal", "Bluetooth unavailable (${error.javaClass.simpleName})")
        false
    }

    fun scan(found: (Nearby) -> Unit, finished: (String?) -> Unit) {
        stopScan()
        val callback = object : ScanCallback() {
            override fun onScanResult(callbackType: Int, result: ScanResult) {
                if (scan !== this || !session.foreground) return
                val record = result.scanRecord ?: return
                record.nearby(result.device.address, result.isConnectable)?.let { found(it.copy(rssi = result.rssi)) }
            }
            override fun onScanFailed(errorCode: Int) {
                if (scan !== this) return
                stopScan()
                finished("Can’t search. Check Bluetooth and try again.")
            }
        }
        scan = callback
        val started = session.foreground && attempt(scanPermissions) {
            val source = adapter?.bluetoothLeScanner ?: return@attempt false
            scanner = source
            // A Rev can advertise only a name. Filter locally during the foreground search.
            source.startScan(emptyList<ScanFilter>(), ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build(), callback)
            true
        }
        if (!started) {
            stopScan()
            finished(when {
                !scanPermissions.all(context::allowed) -> if (Build.VERSION.SDK_INT >= 31) "Allow Bluetooth access to search."
                    else "Allow Location access to search for nearby boards."
                power() == Power.Off -> BLUETOOTH_OFF
                else -> "Can’t search. Try again."
            })
        } else main.postDelayed({
            if (scan === callback) {
                stopScan()
                finished(null)
            }
        }, 20000)
    }

    fun stopScan() {
        val previous = scan
        scan = null
        if (previous != null) attempt(scanPermissions) { scanner?.stopScan(previous); true }
        scanner = null
    }

    override fun power(): Power {
        if (!connectPermissions.all(context::allowed)) return Power.Denied
        return try {
            if (adapter?.isEnabled == true) Power.On else Power.Off
        } catch (_: SecurityException) { Power.Denied }
    }

    override fun bonding() = attempt { gatt?.device?.bondState == BluetoothDevice.BOND_BONDING }
    override fun bonded() = attempt { gatt?.device?.bondState == BluetoothDevice.BOND_BONDED }

    fun pair(address: String) = attempt {
        val device = adapter?.getRemoteDevice(address) ?: return@attempt false
        device.bondState != BluetoothDevice.BOND_BONDED && device.createBond()
    }

    override fun connect(address: String, generation: Long) = attempt {
        stopScan()
        gatt = adapter?.getRemoteDevice(address)?.connectGatt(context, false, Callbacks(generation), BluetoothDevice.TRANSPORT_LE)
        gatt != null
    }
    override fun discover() = attempt { gatt?.discoverServices() == true }
    override fun close() {
        val connection = gatt
        gatt = null
        fields = emptyMap()
        try { connection?.close() } catch (error: SecurityException) {
            Log.w("Coastal", "Bluetooth access ended while closing")
        }
    }

    override fun begin(operation: Operation) = attempt {
        val connection = gatt ?: return@attempt false
        val characteristic = fields[operation.field] ?: return@attempt false
        if (!operation.notify) return@attempt connection.readCharacteristic(characteristic)
        if (operation.field != Field.Battery && operation.field != Field.Odometer) return@attempt false
        val descriptor = characteristic.getDescriptor(cccd) ?: return@attempt false
        if (!connection.setCharacteristicNotification(characteristic, true)) return@attempt false
        val enable = BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
        if (Build.VERSION.SDK_INT >= 33) connection.writeDescriptor(descriptor, enable) == BluetoothStatusCodes.SUCCESS
        else {
            descriptor.value = enable
            connection.writeDescriptor(descriptor)
        }
    }

    private inner class Callbacks(val token: Long) : BluetoothGattCallback() {
        private fun dispatch(source: BluetoothGatt, event: (Long) -> Unit) {
            main.post {
                if (source === gatt && token == session.generation) event(SystemClock.elapsedRealtime())
            }
        }
        override fun onConnectionStateChange(g: BluetoothGatt, status: Int, state: Int) = dispatch(g) { now ->
            when {
                status == 5 || status == 15 || status == 137 -> session.pairing()
                status != 0 || state == BluetoothProfile.STATE_DISCONNECTED -> session.dropped(now)
                state == BluetoothProfile.STATE_CONNECTED -> session.connected(now)
            }
        }

        override fun onServiceChanged(g: BluetoothGatt) = dispatch(g) { session.dropped(it) }

        override fun onServicesDiscovered(g: BluetoothGatt, status: Int) = dispatch(g) { now ->
            if (status != 0) return@dispatch session.dropped(now)
            fields = Field.entries.mapNotNull { field ->
                g.getService(field.service)?.getCharacteristic(field.id)?.let { field to it }
            }.toMap()
            fun supporting(flag: Int) = fields.filterValues { it.properties and flag != 0 }.keys
            session.discovered(supporting(BluetoothGattCharacteristic.PROPERTY_READ),
                supporting(BluetoothGattCharacteristic.PROPERTY_NOTIFY), now)
        }

        private fun reply(g: BluetoothGatt, c: BluetoothGattCharacteristic, value: ByteArray, status: Int, notify: Boolean) {
            val copy = value.copyOf()
            dispatch(g) { now ->
                val field = fields.entries.find { it.value === c }?.key ?: return@dispatch
                session.complete(token, Operation(field, notify), status, copy, now)
            }
        }
        override fun onCharacteristicRead(g: BluetoothGatt, c: BluetoothGattCharacteristic, status: Int) =
            reply(g, c, c.value ?: byteArrayOf(), status, false)
        override fun onCharacteristicRead(g: BluetoothGatt, c: BluetoothGattCharacteristic, value: ByteArray, status: Int) =
            reply(g, c, value, status, false)
        override fun onDescriptorWrite(g: BluetoothGatt, d: BluetoothGattDescriptor, status: Int) {
            if (d.uuid == cccd) reply(g, d.characteristic, byteArrayOf(), status, true)
        }
        override fun onCharacteristicChanged(g: BluetoothGatt, c: BluetoothGattCharacteristic) =
            onCharacteristicChanged(g, c, c.value ?: byteArrayOf())
        override fun onCharacteristicChanged(g: BluetoothGatt, c: BluetoothGattCharacteristic, value: ByteArray) {
            val copy = value.copyOf()
            dispatch(g) { now ->
                val field = fields.entries.find { it.value === c }?.key ?: return@dispatch
                session.notification(token, field, copy, now)
            }
        }
    }
}
