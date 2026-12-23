package app.coastal.android

import android.app.Application
import android.content.Intent
import android.location.Location
import android.os.SystemClock.elapsedRealtime
import app.coastal.board.*
import app.coastal.core.*
import kotlinx.coroutines.*
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.*
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.sin

data class Search(val scanning: Boolean = false, val results: List<Nearby> = emptyList(), val note: String? = null)

class Coastal : Application(), RideHost {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val writes = Channel<suspend () -> Unit>(Channel.UNLIMITED)
    val storage by lazy { Storage(this) }
    private val radio by lazy { AndroidRadio(this, ::received) }
    private val session get() = radio.session
    val garage = MutableStateFlow<Garage?>(null)
    val live = MutableStateFlow(BoardState())
    val search = MutableStateFlow(Search())
    val active = MutableStateFlow<Ride?>(null)
    val paused = MutableStateFlow(false)
    private var foreground = false
    private var finding = false
    private var gap: Long? = null
    private var segment = 0
    private var lastPoint = 0L
    private var lastSave = 0L
    private var lastMileage = 0L
    private var demoTicks = 10240000L
    private var demoAt = 0L
    override val wantsRoute get() = garage.value?.routes == true

    override fun onCreate() {
        super.onCreate()
        scope.launch {
            for (write in writes) {
                try { write() }
                catch (e: CancellationException) { throw e }
                catch (e: Exception) { storage.report("Couldn’t save to this phone. Check free space.", e) }
            }
        }
        scope.launch {
            garage.value = storage.garage.firstOrNull() ?: return@launch
            restore()
        }
        scope.launch {
            while (isActive) {
                if (foreground || active.value != null) {
                    if (!finding && garage.value?.selected == DEMO && session.address == null) {
                        demo()
                        if (active.value != null) sample()
                    } else session.tick(elapsedRealtime())
                }
                delay(1000)
            }
        }
    }

    override fun problem(message: String) { storage.error.value = message }

    fun visible(visible: Boolean) {
        foreground = visible
        session.foreground = visible
        if (!visible) {
            stopSearch()
            if (active.value?.board == DEMO) finish(false)
            session.suspendLink()
        } else restore()
    }

    private fun restore() {
        val board = garage.value?.board ?: return
        if (!foreground || active.value != null || finding) return
        if (session.phase == Phase.Pairing || session.phase == Phase.Changed) return
        if (board.id == DEMO) demo()
        else if (scanPermissions.all(::allowed)) {
            if (session.address == null) connect(board.id) else session.resume(elapsedRealtime())
        } else live.value = BoardState(message = "Allow Bluetooth access to reconnect.")
    }

    fun save(value: Garage) {
        garage.value = value
        writes.trySend {
            storage.save(value)
            value.board?.let { board -> board.identity?.let { session.saved(board.id, it) } }
        }
    }

    fun choose(board: Profile) {
        if (active.value != null) return
        stopSearch()
        session.select(null, elapsedRealtime())
        save(requireNotNull(garage.value).save(board))
        restore()
    }

    fun prepareSearch() {
        finding = true
        session.select(null, elapsedRealtime())
        search.value = Search()
    }

    fun scan() {
        if (active.value != null || !foreground) return
        session.select(null, elapsedRealtime())
        search.value = Search(true)
        radio.scan({ result ->
            search.update { it.copy(results = (it.results + result).distinctBy(Nearby::address)) }
        }, { note ->
            search.update { it.copy(scanning = false, note = note ?: if (it.results.isEmpty()) "No boards found. Try again." else null) }
        })
    }

    fun stopSearch() {
        radio.stopScan()
        search.update { it.copy(scanning = false) }
    }

    fun cancelSearch() {
        finding = false
        stopSearch()
        if (active.value == null) {
            session.select(null, elapsedRealtime())
            restore()
        }
    }

    fun connect(address: String) {
        if (active.value != null || !foreground) return
        stopSearch()
        val saved = garage.value?.boards?.find { it.id == address }
        session.select(Target(address, saved != null, saved?.identity, saved?.mileage), elapsedRealtime())
    }

    fun pair() {
        val id = session.address ?: return
        if (radio.pair(id)) problem("Accept pairing in Android, then tap Reconnect.")
        else problem("Check Android’s Bluetooth settings and try again.")
    }

    internal fun received(state: BoardState) {
        live.value = state
        val current = garage.value ?: return
        val id = state.address ?: return
        val snapshot = state.snapshot
        val model = snapshot.model ?: return
        if (state.phase != Phase.Live) return
        finding = false
        val existing = current.boards.find { it.id == id }
        val board = existing ?: Profile(id, model.label, model)
        val identity = snapshot.identity().takeIf { state.ready }
        val ticks = snapshot.ticks
        val now = elapsedRealtime()
        val updated = if (board.model == model) board.copy(identity = board.identity ?: identity)
            else board.copy(model = model, identity = identity, mileage = null, finish = Finish.Stock, kit = null)
        val next = if (ticks != null && (updated.mileage == null || now - lastMileage >= 5000 ||
                ticks < updated.mileage.ticks)) {
            lastMileage = now
            updated.copy(mileage = updated.mileage?.advance(ticks) ?: Mileage(model, ticks))
        } else updated
        if (current.board != next) save(current.save(next))
    }

    private fun demo() {
        val time = elapsedRealtime()
        val seconds = if (active.value != null) (time - demoAt) / 1000.0 else 0.0
        val speed = if (seconds > 0) 11 + 3 * sin(seconds / 6) else 0.0
        if (seconds > 0) demoTicks += (speed / 3600 / BoardModel.MiniX.milesPerTick).toLong()
        fun bytes(value: Int) = ByteBuffer.allocate(4).order(ByteOrder.LITTLE_ENDIAN).putInt(value).array()
        val packets = mapOf(Field.Model to byteArrayOf(6), Field.Count to byteArrayOf(3),
            Field.Mode to byteArrayOf(2), Field.Battery to byteArrayOf((82 - seconds.toInt() / 40).coerceAtLeast(0).toByte()),
            Field.Charging to byteArrayOf(0), Field.Lights to byteArrayOf(1),
            Field.Speed to bytes((speed * 352).toInt()).copyOf(2), Field.Odometer to bytes(demoTicks.toInt()))
        val snapshot = packets.entries.fold(Snapshot()) { board, (field, data) -> board.ingest(field, data, time) }
        live.value = BoardState(Phase.Demo, snapshot, address = DEMO, ready = true)
    }

    fun startRide() {
        if (!foreground || active.value != null) return
        if (garage.value?.selected == DEMO) {
            demoAt = elapsedRealtime()
            begin()
        } else try {
            startForegroundService(Intent(this, RideService::class.java))
        } catch (e: RuntimeException) { storage.report("Can’t start recording. Check Bluetooth access.", e) }
    }

    fun stopRide() {
        if (active.value?.board == DEMO) finish(false)
        else startService(Intent(this, RideService::class.java).setAction(RideService.STOP))
    }

    override fun begin(): Boolean {
        val settings = garage.value ?: return false
        val id = settings.selected ?: return false
        val state = live.value
        val snapshot = state.snapshot.current(elapsedRealtime(), true)
        val ride = if (foreground && state.address == id && state.ready && active.value == null)
            settings.setup?.let { Ride.start(id, it, snapshot, System.currentTimeMillis()) } else null
        if (ride == null) {
            problem("Wait for fresh readings and unplug the charger.")
            return false
        }
        active.value = ride
        session.recording = id != DEMO
        gap = null
        segment = 0
        lastPoint = 0
        checkpoint(ride, true)
        return true
    }

    private fun checkpoint(ride: Ride, recording: Boolean) {
        lastSave = elapsedRealtime()
        writes.trySend { storage.checkpoint(ride, recording) }
    }

    override fun sample(): String? {
        val ride = active.value ?: return null
        val now = elapsedRealtime()
        val state = live.value
        val snapshot = state.snapshot.current(now, parked = ride.start == ride.end && gap == null)
        if (state.reset || state.phase == Phase.Changed || snapshot.charging == true ||
            (state.phase == Phase.Live && snapshot.packId != ride.packId)) return null
        val updated = if (state.address == ride.board && snapshot.stockMph != null && (ride.board == DEMO ||
                snapshot.identity()?.let { it == garage.value?.board?.identity } == true))
            ride.observe(snapshot, System.currentTimeMillis()) else null
        if (updated == null) {
            if (gap == null) {
                gap = now
                segment++
                paused.value = true
                active.value = ride.copy(interrupted = true)
                checkpoint(requireNotNull(active.value), true)
            }
            return if (now - requireNotNull(gap) >= 600000) null else "Paused · Waiting for readings"
        }
        gap = null
        paused.value = false
        active.value = updated
        if (now - lastSave >= 4000) checkpoint(updated, true)
        return formatDistance(updated.miles, garage.value?.metric) + " · " + elapsed(updated.seconds)
    }

    override fun position(fix: Location) {
        val ride = active.value ?: return
        if (paused.value || fix.time < ride.start || fix.time <= lastPoint) return
        if (lastPoint > 0 && fix.time - lastPoint > 15000) segment++
        lastPoint = fix.time
        val point = Point(ride.id, fix.time, fix.latitude, fix.longitude, segment)
        writes.trySend { storage.journal.append(point) }
    }

    override fun finish(interrupted: Boolean) {
        val ride = active.value ?: return
        checkpoint(ride.copy(interrupted = interrupted || ride.interrupted || paused.value), false)
        active.value = null
        paused.value = false
        session.recording = false
        if (!foreground) session.suspendLink()
    }

    fun delete(id: String) {
        if (active.value?.id != id) writes.trySend { storage.journal.delete(id) }
    }
}
