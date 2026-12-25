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

/// A ride being saved for the first time, a finished one waiting for its last reading and save, and one that couldn't be saved.
enum class RideStep { Starting, Finishing, Unsaved }

private const val SAVE_RETRY = 15000L

/// The saves a connected board or a ride repeats every few seconds.
private enum class Repeated { Garage, Ride, Route }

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
    val step = MutableStateFlow<RideStep?>(null)
    /// Counts returns to the app. Turning the phone isn't one.
    val visits = MutableStateFlow(0)
    // Tests stand in for the disk and the radio here.
    internal var store: suspend (Ride, Boolean) -> Unit = { ride, recording -> storage.checkpoint(ride, recording) }
    internal var askDistance: (Long) -> Boolean = { session.readDistance(it) }
    private val riding get() = active.value != null || step.value != null
    private var finalAt: Long? = null
    private var tripAt: Long? = null
    // The finished ride, kept until it's on the phone.
    private var ended: Ride? = null
    private var saving = false
    /// Saves whose last try failed. While `Ride` is here, a restart would lose what came after the last checkpoint.
    private val failing = mutableSetOf<Repeated>()
    private var triedAt = 0L
    private var saved: () -> Unit = {}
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
                catch (e: Exception) { storage.report("Changes not saved. Free up space on this phone.", e) }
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
                    } else if (riding || permits(Entry.Restore)) session.tick(elapsedRealtime())
                    requestedAt?.let {
                        if (elapsedRealtime() - it >= 12000) {
                            requestedAt = null
                            problem("Ride not started. Try again.")
                        }
                    }
                    finalAt?.let { if (elapsedRealtime() - it >= DISTANCE_WAIT) end(true) }
                    tripAt?.let { if (elapsedRealtime() - it >= DISTANCE_WAIT) keepTrip() }
                    if (step.value == RideStep.Unsaved && elapsedRealtime() - triedAt >= SAVE_RETRY) saveEnded(false)
                } else session.tick(elapsedRealtime())
                delay(1000)
            }
        }
    }

    /// A full phone fails these again within seconds, so only the first failure is reported until they all work.
    /// Something the rider asked for is always reported.
    private fun write(kind: Repeated, asked: Boolean = false, action: suspend () -> Unit) {
        writes.trySend {
            try {
                action()
                failing.remove(kind)
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) {
                if (asked || failing.isEmpty()) storage.report("Changes not saved. Free up space on this phone.", e)
                failing.add(kind)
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
        if (riding || busy.value) return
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
        tripAt = null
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
        if (riding || busy.value || uri.scheme != "content") return
        val local = garage.value ?: return
        busy.value = true
        writes.trySend {
            try {
                val file = storage.export(local)
                withContext(Dispatchers.IO) {
                    requireNotNull(contentResolver.openOutputStream(uri, "wt")).bufferedWriter().use { it.write(file.json) }
                }
                problem(when (file.leftOut) {
                    0 -> "Export saved."
                    1 -> "Export saved without 1 ride that couldn’t be read."
                    else -> "Export saved without ${file.leftOut} rides that couldn’t be read."
                })
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) { storage.report("Export not saved. Try another location.", e) }
            finally { busy.value = false }
        }
    }

    fun erase(everything: Boolean) {
        if (riding || busy.value) return
        busy.value = true
        requestedAt = null
        tripAt = null
        connecting = null
        finding = false
        stopSearch()
        session.select(null, elapsedRealtime())
        search.value = Search()
        writes.trySend {
            try {
                val complete = storage.erase(everything) {
                    // A reading that arrives while files are still being removed must not save the old garage again.
                    if (everything) {
                        garage.value = Garage()
                        review.value = false
                        demoTicks = 10240000L
                    }
                }
                if (!complete) problem("Some data couldn’t be deleted. Try again.")
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) { storage.report("Some data couldn’t be deleted. Try again.", e) }
            finally {
                busy.value = false
                restore()
            }
        }
    }

    override fun problem(message: String) { storage.error.value = message }

    fun visible(visible: Boolean) {
        if (visible && !foreground) visits.value++
        foreground = visible
        session.foreground = visible
        if (!visible) {
            requestedAt = null
            tripAt = null
            stopSearch()
            if (active.value?.board == DEMO) finish(false) {}
            session.suspendLink()
        } else restore()
    }

    private fun restore() {
        val board = garage.value?.board ?: return
        if (!foreground || riding || finding) return
        if (session.phase == Phase.Pairing || session.phase == Phase.Changed) return
        if (board.id == DEMO) demo()
        else if (!permits(Entry.Restore)) live.value = BoardState(message = "Agree to the terms to connect and ride.")
        else if (connectPermissions.all(::allowed)) {
            if (session.address == null) connect(board.id) else session.resume(elapsedRealtime())
        } else live.value = BoardState(message = "Allow Bluetooth access to reconnect.")
    }

    fun save(value: Garage) {
        save(value, true)
    }

    private fun save(value: Garage, asked: Boolean) {
        if (busy.value) return
        garage.value = value
        write(Repeated.Garage, asked) {
            storage.save(value)
            value.board?.let { session.saved(it.id, it.identity) }
        }
    }

    fun discardDraftPhoto(name: String?) {
        if (name == null || garage.value?.boards?.none { it.photo == name } != true) return
        writes.trySend { storage.removePhoto(name) }
    }

    fun choose(board: Profile) {
        if (riding) return
        connecting = null
        requestedAt = null
        tripAt = null
        finding = false
        stopSearch()
        session.select(null, elapsedRealtime())
        save(requireNotNull(garage.value).save(board))
        restore()
    }

    fun forget(id: String) {
        if (riding) return
        val current = garage.value ?: return
        if (id != current.selected && id != connecting) {
            save(current.forget(id))
            return
        }
        connecting = null
        requestedAt = null
        tripAt = null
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
        if (!riding && session.phase == Phase.Changed) session.select(null, elapsedRealtime())
    }

    fun useDetails(state: BoardState) {
        val identity = state.snapshot.identity() ?: return
        if (riding || !session.useDetails(state.generation, identity, elapsedRealtime()))
            problem("Readings are out of date. Reconnect and try again.")
    }

    fun prepareSearch() {
        if (!permits(Entry.Scan, true) || riding) return
        requestedAt = null
        tripAt = null
        connecting = null
        finding = true
        session.select(null, elapsedRealtime())
        search.value = Search()
    }

    fun scan() {
        if (!permits(Entry.Scan, true)) return
        if (riding || !foreground) return
        session.select(null, elapsedRealtime())
        if (needsLocationSwitch()) {
            search.value = Search(note = "Location is off. Turn it on to search.", locationOff = true)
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
                    // Only how near it is changes while the search runs.
                    else -> prior.copy(results = found.map { if (it.address == result.address) it.copy(rssi = result.rssi) else it })
                }
            }
        }, { note ->
            search.update { it.copy(scanning = false, note = note ?: if (it.results.isEmpty()) "$NOT_FOUND. Turn it on, then press its power button 5 times." else null) }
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
        if (!riding) {
            session.select(null, elapsedRealtime())
            restore()
        }
    }

    fun connect(address: String) {
        if (!permits(Entry.Connect, true)) return
        if (riding || !foreground) return
        if (search.value.results.any { it.address == address && it.unsupported != null }) return
        stopSearch()
        connecting = address
        requestedAt = null
        tripAt = null
        val saved = garage.value?.boards?.find { it.id == address }
        session.select(Target(address, saved != null, saved?.identity, saved?.mileage), elapsedRealtime())
    }

    fun pair() {
        if (!permits(Entry.Pair, true)) return
        val id = session.address ?: return
        // The screen already says what to do when Android asks.
        if (!radio.pair(id)) problem("Pairing didn’t start. Check Bluetooth settings.")
    }

    internal fun received(state: BoardState) {
        val current = garage.value ?: return
        if (state.address != null && state.address != (connecting ?: current.selected)) return
        live.value = state
        if (state.phase != Phase.Live) {
            requestedAt = null
            if (finalAt != null) end(true)
            if (tripAt != null) keepTrip()
        }
        val id = state.address ?: return
        val snapshot = state.snapshot
        val model = snapshot.model ?: return
        if (state.phase == Phase.Changed && current.boards.any { it.id == id }) {
            finding = false
            connecting = null
            if (current.selected != id) save(current.copy(selected = id), false)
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
            now - lastChargeSave > 30000 || board.last?.mode != snapshot.mode ||
            board.last?.xr != snapshot.identifiedXR)) {
            lastChargeSave = now
            LastReading(System.currentTimeMillis(), requireNotNull(snapshot.battery), snapshot.mode,
                snapshot.capacity, snapshot.pack, snapshot.packId ?: board.last?.packId, snapshot.identifiedXR)
        } else if (packChanged) null else board.last
        // Another motor controller brings its own odometer, so the old trip start means nothing on it.
        val swapped = identity != null && board.identity != null && identity.motorId != board.identity.motorId
        val updated = if (board.model == model) board.copy(identity = identity ?: board.identity,
                mileage = board.mileage.takeUnless { swapped }, last = observed)
            else board.copy(model = model, modelOverride = null, identity = identity, mileage = null, finish = Finish.Stock, kit = null, last = observed)
        var notices = updated.seenNotices
        if (packChanged) notices = notices - BATTERY_RECALL
        if (snapshot.charging == true || (snapshot.battery ?: 100) < FULL_BATTERY_RESET)
            notices = notices - fullBatteryNotice.id
        val remembered = updated.copy(seenNotices = notices)
        val next = if (ticks != null && (updated.mileage == null || now - lastMileage >= 5000 ||
                ticks < updated.mileage.ticks)) {
            lastMileage = now
            remembered.copy(mileage = updated.mileage?.advance(ticks) ?: Mileage(model, ticks))
        } else remembered
        if (current.board != next) save(current.save(next), false)
        requestedAt?.let { start ->
            if (snapshot.charging == true) {
                requestedAt = null
                problem("Unplug to start a ride")
            } else if (state.canRecord && state.rideStart == start) {
                requestedAt = null
                if (foreground && now - start < 12000) launchService()
            }
        }
        if (tripAt != null && state.distanceRead == tripAt) beginTrip()
        if (finalAt != null && state.distanceRead == finalAt) end(false)
    }

    /// The trip starts from an odometer reading taken after the tap. Until one arrives, the current trip stays.
    fun restartTrip() {
        if (riding || busy.value || requestedAt != null || tripAt != null) return
        if (garage.value?.selected == DEMO) return beginTrip()
        val now = elapsedRealtime()
        tripAt = now
        if (!askDistance(now)) {
            tripAt = null
            problem("No odometer reading. Reconnect and try again.")
        }
    }

    private fun beginTrip() {
        tripAt = null
        val current = garage.value ?: return
        val board = current.board ?: return
        val setup = current.setup ?: return
        val ticks = live.value.snapshot.ticks ?: return
        save(current.save(board.copy(mileage = Mileage(setup.controller, ticks).restart(setup))))
    }

    private fun keepTrip() {
        tripAt = null
        problem("No odometer reading. Nothing changed.")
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
        if (!foreground || riding || tripAt != null) return
        if (garage.value?.selected == DEMO) {
            demoAt = elapsedRealtime()
            begin {}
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
        } catch (e: RuntimeException) { storage.report("Ride not started. Check Bluetooth access.", e) }
    }

    fun stopRide() {
        if (ended != null) saveEnded(true)
        else if (active.value?.board == DEMO) finish(false) {}
        else startService(Intent(this, RideService::class.java).setAction(RideService.STOP))
    }

    private fun newRide(now: Long): Ride? {
        if (!permits(Entry.Service, true)) return null
        val settings = garage.value ?: return null
        val id = settings.selected ?: return null
        val state = live.value
        val snapshot = state.snapshot.current(now)
        val fresh = listOf(Field.Odometer, Field.Charging).all { field ->
            snapshot.time(field)?.let { now - it in 0L..3000L } == true
        }
        val checked = id == DEMO || state.rideStart?.let { now - it in 0L until 12000L } == true
        val ride = if (checked && fresh && foreground && state.address == id && state.canRecord && !riding)
            settings.setup?.let { Ride.start(id, it, snapshot, System.currentTimeMillis()) } else null
        if (ride == null) {
            problem("Ride not started. Unplug the charger and wait for readings.")
            return null
        }
        return ride.copy(setupName = settings.kit?.name, wheelColor = settings.kit?.wheel?.name)
    }

    // Nothing shows as recording until the ride is on the phone.
    override fun begin(started: (Boolean) -> Unit) {
        val now = elapsedRealtime()
        val ride = newRide(now) ?: return started(false)
        step.value = RideStep.Starting
        session.recording = ride.board != DEMO
        writes.trySend {
            val stored = try {
                store(ride, true)
                true
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) {
                storage.report("No ride started. Free up space on this phone.", e)
                false
            }
            step.value = null
            if (stored) {
                rideBeganAt = now
                lastSave = elapsedRealtime()
                gap = null
                segment = 0
                lastPoint = 0
                active.value = ride
            } else release()
            started(stored)
            if (stored && ride.board == DEMO && !foreground) finish(false) {}
        }
    }

    private fun release() {
        session.recording = false
        if (!foreground) session.suspendLink()
    }

    private fun checkpoint(ride: Ride, recording: Boolean) {
        lastSave = elapsedRealtime()
        write(Repeated.Ride) { store(ride, recording) }
    }

    override fun sample(): String? {
        val ride = active.value ?: return null
        if (ended != null) return if (step.value == RideStep.Unsaved) "Ride not saved. Open Coastal." else "Finishing…"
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
        if (Repeated.Ride in failing) return "Can’t save. Free up space on this phone."
        return formatDistance(updated.miles, garage.value?.metric) + " · " + elapsed(updated.seconds)
    }

    override fun position(fix: Location) {
        val ride = active.value ?: return
        val time = ride.start + (fix.elapsedRealtimeNanos / 1_000_000L - rideBeganAt)
        if (paused.value || ended != null || time < ride.start || time <= lastPoint) return
        if (lastPoint > 0 && time - lastPoint > 15000) segment++
        lastPoint = time
        val point = Point(ride.id, time, fix.latitude, fix.longitude, segment)
        write(Repeated.Route) { storage.journal.append(point) }
    }

    override fun finish(interrupted: Boolean, saved: () -> Unit) {
        val ride = active.value ?: return saved()
        this.saved = saved
        if (ended != null) return saveEnded(true)
        if (ride.board == DEMO || interrupted) return end(interrupted)
        if (finalAt != null) return
        // The last sample can be seconds old, so ask the board where the ride really ended.
        val now = elapsedRealtime()
        finalAt = now
        step.value = RideStep.Finishing
        if (!askDistance(now)) end(true)
    }

    private fun end(interrupted: Boolean) {
        finalAt = null
        if (ended != null || active.value == null) return
        val complete = !interrupted && (active.value?.board == DEMO || sample() != null) && !paused.value
        val ride = active.value ?: return
        val last = if (complete) ride else ride.copy(interrupted = true)
        ended = last
        active.value = last
        gap = null
        paused.value = false
        step.value = RideStep.Finishing
        release()
        saveEnded(true)
    }

    // The ride stays open, and its service in the foreground, until this save is on the phone.
    private fun saveEnded(tell: Boolean) {
        val ride = ended ?: return
        if (saving) return
        saving = true
        triedAt = elapsedRealtime()
        writes.trySend {
            val stored = try {
                store(ride, false)
                true
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) {
                failing.add(Repeated.Ride)
                if (tell) storage.report("Ride not saved. Free up space, then try again.", e)
                false
            }
            saving = false
            if (stored) closeRide() else step.value = RideStep.Unsaved
        }
    }

    private fun closeRide() {
        ended = null
        failing.removeAll(setOf(Repeated.Ride, Repeated.Route))
        active.value = null
        step.value = null
        saved()
        saved = {}
        if (session.phase == Phase.Idle) restore()
    }

    /// The rider gives up on the last save. The ride's latest checkpoint is on the phone and opens as a partial ride.
    fun keepCheckpoint() {
        if (step.value == RideStep.Unsaved && !saving) closeRide()
    }

    fun delete(id: String) {
        if (active.value?.id != id) writes.trySend { storage.delete(id) }
    }
}
