package app.coastal.board

import app.coastal.core.*
import java.util.ArrayDeque

data class Target(val address: String, val saved: Boolean = false, val identity: Identity? = null,
                  val mileage: Mileage? = null)
data class Operation(val field: Field, val notify: Boolean = false)

enum class Power { On, Off, Denied }

/// What a rider reads in these two states. The connect screen draws them, so it has to know them.
const val BLUETOOTH_OFF = "Turn on Bluetooth"
const val LOOKING = "Waiting for your board"

/// How long a finished ride or a new trip waits for its own odometer reading, as on iPhone.
const val DISTANCE_WAIT = 6000L

interface Radio {
    fun power() = Power.On
    fun bonding(): Boolean = false
    fun bonded(): Boolean = false
    fun connect(address: String, generation: Long): Boolean
    fun discover(): Boolean
    fun begin(operation: Operation): Boolean
    fun close()
}

data class BoardState(
    val phase: Phase = Phase.Idle, val snapshot: Snapshot = Snapshot(), val message: String? = null,
    val address: String? = null, val ready: Boolean = false, val reset: Boolean = false,
    val forgetPairing: Boolean = false, val generation: Long = 0L, val rideStart: Long? = null,
    /// When the rider asked for the odometer reading that has now arrived.
    val distanceRead: Long? = null
) {
    val canRecord get() = (phase == Phase.Live || phase == Phase.Demo) && snapshot.model != null &&
        snapshot.battery != null && snapshot.ticks != null && snapshot.charging == false
}

// Called on the main thread. The baseline is frozen for one GATT lifetime.
class Session(private val radio: Radio, private val publish: (BoardState) -> Unit) {
    private var target: Target? = null
    private var baseline: Identity? = null
    private val retry = RetryLadder()
    private var link = Link()
    private var snapshot = Snapshot()
    private var cursor: MileageCursor? = null
    // Match the requests themselves. A reply from a poll already in flight at the tap cannot approve a start.
    private class StartCheck(val tap: Long) {
        val distance = Operation(Field.Odometer)
        val charging = Operation(Field.Charging)
        var distanceAt: Long? = null
    }
    private var check: StartCheck? = null
    private var rideStart: Long? = null
    // A finished ride and a new trip need an odometer reply asked for after the tap, not the poll already in flight.
    private class DistanceCheck(val tap: Long, val earlier: Operation?)
    private var distance: DistanceCheck? = null
    private var distanceRead: Long? = null
    private var blocked: Power? = null
    private var pending: Operation? = null
    private var started = 0L
    private val queue = ArrayDeque<Operation>()
    private var readable = emptySet<Field>()
    private var notifiable = emptySet<Field>()
    private val polled = mutableMapOf<Field, Long>()
    private val requested = mutableSetOf<Field>()
    private val enabled = mutableSetOf<Field>()
    private var missing = 0
    private var reset = false
    private var bondingSince: Long? = null
    private var forgetPairing = false
    var generation = 0L
        private set
    var recording = false
        set(value) {
            field = value
            if (value) {
                reset = false
                // Parked readings may have been taken before the rider set off.
                for (input in listOf(Field.Odometer, Field.Speed, Field.Battery, Field.Charging)) {
                    if (input in readable && pending?.field != input && queue.none { it.field == input })
                        queue.add(Operation(input))
                }
            }
        }
    var foreground = false
    val phase get() = link.phase
    val address get() = target?.address

    fun select(next: Target?, now: Long) {
        close()
        forgetPairing = false
        target = next
        retry.reset()
        missing = 0
        if (next != null && (foreground || recording)) open(now) else show()
    }

    // Called only after storage acknowledges the new record. Never promote this link.
    fun saved(address: String, identity: Identity?) {
        val device = target ?: return
        if (address != device.address) return
        val confirmed = identity?.takeIf { it.count >= 3 && snapshot.identity() == it }
        target = device.copy(saved = true, identity = device.identity ?: confirmed)
    }

    fun suspendLink() {
        if (recording || radio.bonding() || phase in setOf(Phase.Pairing, Phase.Unsupported)) return
        if (phase == Phase.Changed) return hold(Phase.Changed, "Reconnect to review the new details.")
        close()
        if (target?.saved != true) target = null
        show()
    }

    fun resume(now: Long) {
        if (phase == Phase.Idle && target?.saved == true) open(now)
    }

    private fun open(now: Long) {
        val device = target ?: return
        if (pauseForPower()) return
        baseline = device.identity.takeIf { device.saved }
        link = Link(Phase.Connecting, now + 20000)
        show()
        if (!radio.connect(device.address, generation)) dropped(now)
    }

    private fun close() {
        generation++
        blocked = null
        check = null
        rideStart = null
        distance = null
        distanceRead = null
        radio.close()
        pending = null
        bondingSince = null
        queue.clear()
        requested.clear()
        enabled.clear()
        polled.clear()
        snapshot = Snapshot()
        cursor = null
        reset = false
        link = Link()
    }

    private fun hold(phase: Phase, reason: String) {
        close()
        link = Link(phase)
        show(reason)
    }

    fun dropped(now: Long) {
        if (phase == Phase.Changed) return hold(Phase.Changed, "Reconnect to review the new details.")
        close()
        if (target != null && pauseForPower()) return
        if (target?.saved == true && (foreground || recording)) {
            link = Link(Phase.Waiting, now + retry.next())
            show(LOOKING)
        } else show("Couldn’t connect. Turn it on and move closer.")
    }

    fun connected(now: Long) {
        if (phase != Phase.Connecting) return
        link = Link(Phase.Services, now + 12000)
        if (!radio.discover()) dropped(now)
    }

    fun discovered(reads: Set<Field>, notifications: Set<Field>, now: Long) {
        if (phase != Phase.Services) return
        if (Field.Model !in reads) {
            if (++missing >= 2 || target?.saved != true) pairing() else dropped(now)
            return
        }
        missing = 0
        link = Link(Phase.Fields, now + 30000)
        readable = reads
        notifiable = notifications
        Field.entries.filter { it in reads }.forEach { queue.add(Operation(it)) }
        pump(now)
    }

    fun pairing() {
        forgetPairing = radio.bonded()
        hold(Phase.Pairing, if (forgetPairing) "Forget this board in Bluetooth settings, then pair it again."
            else "Pair in Android to read this board.")
    }

    // Only the exact details reviewed on this connection can replace a record.
    fun useDetails(token: Long, identity: Identity, now: Long): Boolean {
        if (recording || phase != Phase.Changed || token != generation || pending != null || queue.isNotEmpty()) return false
        val current = snapshot.current(now)
        if (current.identity() != identity || current.battery == null) return false
        baseline = null
        target = Target(address ?: return false)
        snapshot = current
        link = Link(Phase.Live)
        show()
        return true
    }

    private fun pausedForBonding(now: Long): Boolean {
        if (radio.bonding()) {
            if (bondingSince == null) bondingSince = now
            return true
        }
        bondingSince?.let {
            val pause = now - it
            link = link.copy(deadline = link.deadline?.plus(pause))
            started += pause
        }
        bondingSince = null
        return false
    }

    fun refreshForRide(now: Long) {
        if (phase != Phase.Live || Field.Odometer !in readable || Field.Charging !in readable) return
        val request = StartCheck(now)
        check = request
        rideStart = null
        queue.removeAll { !it.notify && (it.field == Field.Odometer || it.field == Field.Charging) }
        queue.addFirst(request.charging)
        queue.addFirst(request.distance)
        pump(now)
    }

    fun readDistance(now: Long): Boolean {
        if (phase != Phase.Live || Field.Odometer !in readable) return false
        distance = DistanceCheck(now, pending)
        distanceRead = null
        queue.removeAll { !it.notify && it.field == Field.Odometer }
        queue.addFirst(Operation(Field.Odometer))
        pump(now)
        return true
    }

    private fun pauseForPower(): Boolean {
        val state = radio.power()
        if (state == Power.On) return false
        if (blocked != state) {
            close()
            blocked = state
            link = Link(Phase.Waiting)
            show(if (state == Power.Off) BLUETOOTH_OFF else "Allow Bluetooth access to reconnect.")
        }
        return true
    }

    fun tick(now: Long) {
        if (!foreground && !recording) {
            // Pairing keeps the link open when the rider leaves the app. Once it's over, nothing needs the link.
            if (phase in setOf(Phase.Connecting, Phase.Services, Phase.Fields, Phase.Live)) suspendLink()
            return
        }
        if (phase in setOf(Phase.Waiting, Phase.Live, Phase.Connecting, Phase.Fields, Phase.Services)) {
            if (pauseForPower()) return
            if (blocked != null) {
                blocked = null
                if (target?.saved == true) open(now) else hold(Phase.Idle, "Search again to connect.")
                return
            }
        }
        if (pausedForBonding(now)) return
        if (link.expired(now)) {
            if (phase == Phase.Waiting) open(now) else dropped(now)
            return
        }
        if (pending != null && now - started >= 12000) return dropped(now)
        if (phase == Phase.Live || (phase == Phase.Changed && snapshot.model != null)) {
            snapshot = snapshot.current(now, !recording)
            show()
            for (field in readable) {
                val interval = field.pollSeconds(recording)
                    ?: if (snapshot.bytes(field) == null && field != Field.Model) 4 else continue
                if (now - (polled[field] ?: 0) >= interval * 1000L &&
                    pending?.field != field && queue.none { it.field == field }) queue.add(Operation(field))
            }
            pump(now)
        }
    }

    private fun pump(now: Long) {
        if (pending != null) return
        if (phase == Phase.Fields && queue.isEmpty()) {
            if (snapshot.model == null) return dropped(now)
            link = Link(Phase.Live)
            snapshot = snapshot.current(now, !recording)
            show()
        }
        if (phase == Phase.Changed && queue.isEmpty()) {
            link = Link(Phase.Changed)
            show()
        }
        if (phase !in setOf(Phase.Live, Phase.Fields, Phase.Changed)) return
        if (phase == Phase.Live && queue.isEmpty() && verified(now)) {
            for (field in listOf(Field.Battery, Field.Odometer)) {
                if (field in notifiable && requested.add(field)) queue.add(Operation(field, true))
            }
        }
        while (queue.isNotEmpty()) {
            val op = queue.removeFirst()
            if (op.notify && !verified(now)) continue
            if (!op.notify) polled[op.field] = now
            pending = op
            started = now
            if (radio.begin(op)) return
            pending = null
            if (op.field == Field.Model) return dropped(now)
        }
        if (phase == Phase.Fields) pump(now)
    }

    private fun verified(now: Long): Boolean {
        val current = snapshot.current(now)
        return phase == Phase.Live && baseline != null && current.battery != null &&
            current.identity() == baseline && (baseline?.count ?: 0) >= 3 && target?.saved == true
    }

    fun complete(token: Long, op: Operation, status: Int, data: ByteArray, now: Long) {
        val issued = pending ?: return
        if (token != generation || op != issued) return
        pending = null
        if (op.notify && status != 133) {
            // A refused optional subscription leaves characteristic reads usable.
            if (status == 0) enabled.add(op.field)
            pump(now)
            return
        }
        when (status) {
            5, 8, 15, 137 -> return pairing()
            133 -> return dropped(now)
        }
        if (!op.notify) {
            if (op.field == Field.Model && (status != 0 || data.size != 1)) return dropped(now)
            val fresh = status == 0 && (op.field != Field.Speed || now - started < 3000)
            if (!fresh) polled[op.field] = now - ((op.field.pollSeconds(recording) ?: 2) - 2) * 1000L
            val before = snapshot
            accept(op.field, if (fresh) data else byteArrayOf(), now)
            if (generation != token) return
            val request = check
            if (request != null && fresh && snapshot !== before && phase == Phase.Live) {
                if (issued === request.distance && snapshot.ticks != null) request.distanceAt = now
                if (issued === request.charging && snapshot.charging == false &&
                    now - request.tap in 0L until 12000L && request.distanceAt?.let { now - it <= 3000L } == true) {
                    rideStart = request.tap
                    check = null
                    show()
                }
            }
            val asked = distance?.takeIf { now - it.tap in 0L until DISTANCE_WAIT }
            if (asked != null && fresh && op.field == Field.Odometer && issued !== asked.earlier && phase == Phase.Live) {
                if (snapshot !== before && snapshot.ticks != null) {
                    distance = null
                    distanceRead = asked.tap
                    show()
                    if (generation != token) return
                } else queue.addFirst(Operation(Field.Odometer)) // An implausible sample. Ask again until the deadline.
            }
        }
        pump(now)
    }

    fun notification(token: Long, field: Field, bytes: ByteArray, now: Long) {
        if (token == generation && field in enabled && phase == Phase.Live) accept(field, bytes, now)
    }

    private fun accept(field: Field, bytes: ByteArray, now: Long) {
        val next = snapshot.ingest(field, bytes, now)
        if (field == Field.Model) {
            val model = next.model ?: return hold(Phase.Unsupported, "This controller isn’t supported.")
            cursor = MileageCursor(model, target?.mileage)
        }
        if (field == Field.Count && (next.byte(field) ?: 0) < 3) baseline = null
        val expected = target?.identity
        if (expected != null && when (field) {
            Field.Model -> next.model != expected.model
            Field.Count -> next.byte(field)?.let { it >= 3 && it != expected.count } == true
            Field.Firmware -> next.bytes(field)?.let { it != expected.firmware } == true
            Field.MotorId -> next.bytes(field)?.let { it != expected.motorId } == true
            Field.MotorFirmware -> next.bytes(field)?.let { it != expected.motor } == true
            else -> false
        }) {
            // Complete inspection without subscribing or admitting the new readings to the ride.
            link = Link(Phase.Changed)
            baseline = null
        }
        if (field == Field.Odometer && next.ticks != null) {
            val mileage = cursor?.accept(requireNotNull(next.ticks), now) ?: return
            if (recording && mileage.ticks < (target?.mileage?.ticks ?: 0L)) reset = true
            target = target?.copy(mileage = mileage)
        }
        snapshot = next
        if (phase == Phase.Live || phase == Phase.Changed) show()
    }

    private fun show(reason: String? = null) {
        val identity = snapshot.identity()
        val ready = phase == Phase.Live && identity != null && snapshot.battery != null
        if (ready && target?.saved == true) retry.reset()
        val message = reason ?: if (phase == Phase.Changed) "The controller changed." else null
        publish(BoardState(phase, snapshot, message, address, ready, reset, forgetPairing, generation, rideStart, distanceRead))
    }
}
