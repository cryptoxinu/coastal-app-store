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

data class Search(val scanning: Boolean = false, val results: List<Nearby> = emptyList(), val note: String? = null, val locationOff: Boolean = false)

class Coastal : Application(), RideHost {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val writes = Channel<suspend () -> Unit>(Channel.UNLIMITED)
    val storage by lazy { Storage(this) }
    val policies by lazy { Policies.load(this) }
    val busy = MutableStateFlow(false)
    val review = MutableStateFlow(false)
    val loading = MutableStateFlow(true)
    private val radio by lazy { AndroidRadio(this, ::received) }
    private val session get() = radio.session
    val garage = MutableStateFlow<Garage?>(null)
    val live = MutableStateFlow(BoardState())
    val search = MutableStateFlow(Search())
    val active = MutableStateFlow<Ride?>(null)
    val paused = MutableStateFlow(false)
    private var foreground = false
    private var finding = false
    private var connecting: String? = null
    private var requestedAt: Long? = null
    private var lastChargeSave = 0L
    private var gap: Long? = null
    private var segment = 0
    private var lastPoint = 0L
    private var rideBeganAt = 0L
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
        loadGarage()
        writes.trySend {
            try { storage.cleanup() }
            catch (e: CancellationException) { throw e }
            catch (e: Exception) { storage.report("Couldn’t clean up old copies.", e) }
        }
        scope.launch {
            while (isActive) {
                if (foreground || active.value != null) {
                    if (!finding && garage.value?.selected == DEMO && session.address == null) {
                        demo()
                        if (active.value != null) sample()
                    } else if (active.value != null || permits(Entry.Restore)) session.tick(elapsedRealtime())
                    requestedAt?.let {
                        if (elapsedRealtime() - it >= 12000) {
                            requestedAt = null
                            problem("Couldn’t confirm distance and charging status. Try starting the ride again.")
                        }
                    }
                }
                delay(1000)
            }
        }
    }

    fun loadGarage() {
        loading.value = true
        scope.launch {
            try {
                withContext(Dispatchers.IO) { policies }
                garage.value = storage.garage.firstOrNull() ?: return@launch
                restore()
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) { storage.report("Couldn’t open Coastal. Try again.", e) }
            finally { loading.value = false }
        }
    }

    fun permits(entry: Entry, prompt: Boolean = false): Boolean {
        if (entry == Entry.Finish) return policies.allowed(entry, null)
        val settings = garage.value ?: return false
        if (busy.value) return false
        if (entry in setOf(Entry.Start, Entry.Service) && settings.selected == DEMO) return true
        val allowed = policies.allowed(entry, settings.agreement)
        if (!allowed && prompt && active.value == null) review.value = true
        return allowed
    }

    fun decide(terms: Boolean, risks: Boolean) {
        if (active.value != null || busy.value) return
        val settings = garage.value ?: return
        val agree = terms && risks
        val next = settings.copy(agreement = if (agree) policies.record(System.currentTimeMillis(), terms, risks) else null,
            declined = !agree, seenVersions = policies.versions)
        busy.value = true
        if (!agree) garage.value = next
        session.select(null, elapsedRealtime())
        stopSearch()
        connecting = null
        finding = false
        requestedAt = null
        writes.trySend {
            try {
                storage.save(next)
                garage.value = next
                review.value = false
            } finally {
                busy.value = false
                restore()
            }
        }
    }

    fun export(uri: android.net.Uri) {
        if (active.value != null || busy.value || uri.scheme != "content") return
        val local = garage.value ?: return
        busy.value = true
        writes.trySend {
            try {
                val json = storage.export(local)
                withContext(Dispatchers.IO) {
                    requireNotNull(contentResolver.openOutputStream(uri, "wt")).bufferedWriter().use { it.write(json) }
                }
                problem("Export saved.")
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) { storage.report("Couldn’t export your data. Try another location.", e) }
            finally { busy.value = false }
        }
    }

    fun erase(everything: Boolean) {
        if (active.value != null || busy.value) return
        busy.value = true
        requestedAt = null
        connecting = null
        finding = false
        stopSearch()
        session.select(null, elapsedRealtime())
        search.value = Search()
        writes.trySend {
            try {
                storage.erase(everything)
                if (everything) {
                    garage.value = Garage()
                    review.value = false
                    demoTicks = 10240000L
                }
            } finally {
                busy.value = false
                restore()
            }
        }
    }

    override fun problem(message: String) { storage.error.value = message }

    fun visible(visible: Boolean) {
        foreground = visible
        session.foreground = visible
        if (!visible) {
            requestedAt = null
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
        else if (!permits(Entry.Restore)) live.value = BoardState(message = "Review terms to connect and record rides.")
        else if (scanPermissions.all(::allowed)) {
            if (session.address == null) connect(board.id) else session.resume(elapsedRealtime())
        } else live.value = BoardState(message = "Allow Bluetooth access to reconnect.")
    }

    fun save(value: Garage) {
        if (busy.value) return
        garage.value = value
        writes.trySend {
            storage.save(value)
            value.board?.let { session.saved(it.id, it.identity) }
        }
    }

    fun discardDraftPhoto(name: String?) {
        if (name == null || garage.value?.boards?.none { it.photo == name } != true) return
        writes.trySend { storage.removePhoto(name) }
    }

    fun choose(board: Profile) {
        if (active.value != null) return
        connecting = null
        requestedAt = null
        finding = false
        stopSearch()
        session.select(null, elapsedRealtime())
        save(requireNotNull(garage.value).save(board))
        restore()
    }

    fun forget(id: String) {
        if (active.value != null) return
        val current = garage.value ?: return
        if (id != current.selected && id != connecting) {
            save(current.forget(id))
            return
        }
        connecting = null
        requestedAt = null
        finding = false
        session.select(null, elapsedRealtime())
        save(current.forget(id))
        restore()
    }

    fun acknowledgeRecall(shown: Profile) {
        val current = garage.value ?: return
        val board = current.board ?: return
        if (shown.id != board.id || shown.last?.packId != board.last?.packId) return
        save(current.save(board.copy(seenNotices = board.seenNotices + BATTERY_RECALL)))
    }

    fun deferChange() {
        if (active.value == null && session.phase == Phase.Changed) session.select(null, elapsedRealtime())
    }

    fun useDetails(state: BoardState) {
        val identity = state.snapshot.identity() ?: return
        if (active.value != null || !session.useDetails(state.generation, identity, elapsedRealtime()))
            problem("Details are no longer current. Reconnect and check again.")
    }

    fun prepareSearch() {
        if (!permits(Entry.Scan, true)) return
        requestedAt = null
        connecting = null
        finding = true
        session.select(null, elapsedRealtime())
        search.value = Search()
    }

    fun scan() {
        if (!permits(Entry.Scan, true)) return
        if (active.value != null || !foreground) return
        session.select(null, elapsedRealtime())
        if (needsLocationSwitch()) {
            search.value = Search(note = "Turn on Location in Android settings to search for nearby boards.", locationOff = true)
            return
        }
        search.value = Search(true)
        radio.scan({ result ->
            search.update { prior ->
                val found = prior.results
                val index = found.indexOfFirst { it.address == result.address }
                when {
                    index < 0 -> prior.copy(results = found + result)
                    result.unsupported != null -> prior.copy(results = found.map { if (it.address == result.address) result else it })
                    else -> prior
                }
            }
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
        connecting = null
        stopSearch()
        if (active.value == null) {
            session.select(null, elapsedRealtime())
            restore()
        }
    }

    fun connect(address: String) {
        if (!permits(Entry.Connect, true)) return
        if (active.value != null || !foreground) return
        if (search.value.results.any { it.address == address && it.unsupported != null }) return
        stopSearch()
        connecting = address
        requestedAt = null
        val saved = garage.value?.boards?.find { it.id == address }
        session.select(Target(address, saved != null, saved?.identity, saved?.mileage), elapsedRealtime())
    }

    fun pair() {
        if (!permits(Entry.Pair, true)) return
        val id = session.address ?: return
        if (radio.pair(id)) problem("Accept pairing in Android, then tap Reconnect.")
        else problem("Check Android’s Bluetooth settings and try again.")
    }

    internal fun received(state: BoardState) {
        val current = garage.value ?: return
        if (state.address != null && state.address != (connecting ?: current.selected)) return
        live.value = state
        if (state.phase != Phase.Live) requestedAt = null
        val id = state.address ?: return
        val snapshot = state.snapshot
        val model = snapshot.model ?: return
        if (state.phase == Phase.Changed && current.boards.any { it.id == id }) {
            finding = false
            connecting = null
            if (current.selected != id) save(current.copy(selected = id))
        }
        if (state.phase != Phase.Live) return
        finding = false
        connecting = null
        val existing = current.boards.find { it.id == id }
        val board = existing ?: Profile(id, model.label, model)
        val identity = snapshot.identity().takeIf { state.ready }
        val ticks = snapshot.ticks
        val now = elapsedRealtime()
        // A missing reply doesn't identify a new pack. Keep the last known ID until a real one arrives.
        val packChanged = snapshot.packId != null && snapshot.packId != board.last?.packId
        val observed = if (snapshot.battery != null && (packChanged || board.last?.charge != snapshot.battery ||
            now - lastChargeSave > 30000 || board.last?.mode != snapshot.mode)) {
            lastChargeSave = now
            LastReading(System.currentTimeMillis(), requireNotNull(snapshot.battery), snapshot.mode,
                snapshot.capacity, snapshot.pack, snapshot.packId ?: board.last?.packId)
        } else if (packChanged) null else board.last
        val updated = if (board.model == model) board.copy(identity = identity ?: board.identity, last = observed)
            else board.copy(model = model, modelOverride = null, identity = identity, mileage = null, finish = Finish.Stock, kit = null, last = observed)
        var notices = updated.seenNotices
        if (packChanged) notices = notices - BATTERY_RECALL
        if (snapshot.charging == true || (snapshot.battery ?: 100) < FULL_BATTERY)
            notices = notices - fullBatteryNotice.id
        val remembered = updated.copy(seenNotices = notices)
        val next = if (ticks != null && (updated.mileage == null || now - lastMileage >= 5000 ||
                ticks < updated.mileage.ticks)) {
            lastMileage = now
            remembered.copy(mileage = updated.mileage?.advance(ticks) ?: Mileage(model, ticks))
        } else remembered
        if (current.board != next) save(current.save(next))
        requestedAt?.let { start ->
            if (snapshot.charging == true) {
                requestedAt = null
                problem("Unplug to start a ride")
            } else if (state.canRecord && state.rideStart == start) {
                requestedAt = null
                if (foreground && now - start < 12000) launchService()
            }
        }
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
        if (!permits(Entry.Start, true)) return
        if (!foreground || active.value != null) return
        if (garage.value?.selected == DEMO) {
            demoAt = elapsedRealtime()
            begin()
        } else if (requestedAt == null && session.phase == Phase.Live) {
            val now = elapsedRealtime()
            requestedAt = now
            session.refreshForRide(now)
        }
    }

    private fun launchService() {
        if (!permits(Entry.Service, true)) return
        try {
            startForegroundService(Intent(this, RideService::class.java))
        } catch (e: RuntimeException) { storage.report("Can’t start recording. Check Bluetooth access.", e) }
    }

    fun stopRide() {
        if (active.value?.board == DEMO) finish(false)
        else startService(Intent(this, RideService::class.java).setAction(RideService.STOP))
    }

    override fun begin(): Boolean {
        if (!permits(Entry.Service, true)) return false
        val settings = garage.value ?: return false
        val id = settings.selected ?: return false
        val state = live.value
        val now = elapsedRealtime()
        val snapshot = state.snapshot.current(now)
        val fresh = listOf(Field.Odometer, Field.Charging).all { field ->
            snapshot.time(field)?.let { now - it in 0L..3000L } == true
        }
        val checked = id == DEMO || state.rideStart?.let { now - it in 0L until 12000L } == true
        val ride = if (checked && fresh && foreground && state.address == id && state.canRecord && active.value == null)
            settings.setup?.let { Ride.start(id, it, snapshot, System.currentTimeMillis()) } else null
        if (ride == null) {
            problem("Wait for fresh readings and unplug the charger.")
            return false
        }
        val started = ride.copy(setupName = settings.kit?.name, wheelColor = settings.kit?.wheel?.name)
        rideBeganAt = now
        active.value = started
        session.recording = id != DEMO
        gap = null
        segment = 0
        lastPoint = 0
        checkpoint(started, true)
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
            (state.phase == Phase.Live && ride.packChanged(snapshot))) return null
        val missingFor = gap?.let { now - it } ?: 0L
        if (missingFor > 600000) return null
        // Session rejects mismatched identity fields even when the board offers only limited telemetry.
        val updated = if (state.address == ride.board && state.phase in setOf(Phase.Live, Phase.Demo))
            ride.observe(snapshot, ride.start + (now - rideBeganAt)) else null
        if (updated == null) {
            if (gap == null) {
                gap = now
                segment++
                paused.value = true
                active.value = ride.copy(clean = false)
                checkpoint(requireNotNull(active.value), true)
            }
            return "Paused · Waiting for readings"
        }
        gap = null
        paused.value = false
        active.value = updated
        if (now - lastSave >= 4000) checkpoint(updated, true)
        return formatDistance(updated.miles, garage.value?.metric) + " · " + elapsed(updated.seconds)
    }

    override fun position(fix: Location) {
        val ride = active.value ?: return
        val time = ride.start + (fix.elapsedRealtimeNanos / 1_000_000L - rideBeganAt)
        if (paused.value || time < ride.start || time <= lastPoint) return
        if (lastPoint > 0 && time - lastPoint > 15000) segment++
        lastPoint = time
        val point = Point(ride.id, time, fix.latitude, fix.longitude, segment)
        writes.trySend { storage.journal.append(point) }
    }

    override fun finish(interrupted: Boolean) {
        if (!permits(Entry.Finish)) return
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
