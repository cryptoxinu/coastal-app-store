package app.coastal.board

import app.coastal.core.*
import java.util.ArrayDeque

data class Target(val address: String, val saved: Boolean = false, val identity: Identity? = null,
                  val mileage: Mileage? = null)
data class Operation(val field: Field, val notify: Boolean = false)

interface Radio {
    fun bonding(): Boolean = false
    fun bonded(): Boolean = false
    fun connect(address: String, generation: Long): Boolean
    fun discover(): Boolean
    fun begin(operation: Operation): Boolean
    fun close()
}

data class BoardState(
    val phase: Phase = Phase.Idle, val snapshot: Snapshot = Snapshot(), val message: String? = null,
    val address: String? = null, val ready: Boolean = false, val reset: Boolean = false
)

// Called on the main thread. The baseline is frozen for one GATT lifetime.
class Session(private val radio: Radio, private val publish: (BoardState) -> Unit) {
    private var target: Target? = null
    private var baseline: Identity? = null
    private val retry = RetryLadder()
    private var link = Link()
    private var snapshot = Snapshot()
    private var cursor: MileageCursor? = null
    private var pending: Operation? = null
    private var started = 0L
    private val queue = ArrayDeque<Operation>()
    private var readable = emptySet<Field>()
    private var notifiable = emptySet<Field>()
    private val polled = mutableMapOf<Field, Long>()
    private val requested = mutableSetOf<Field>()
    private var missing = 0
    private var reset = false
    var generation = 0L
        private set
    var recording = false
        set(value) {
            field = value
            if (value) {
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
        target = next
        retry.reset()
        missing = 0
        if (next != null && (foreground || recording)) open(now) else show()
    }

    // Called only after storage acknowledges the new record. Never promote this link.
    fun saved(address: String, identity: Identity) {
        if (address == target?.address && target?.identity == null && snapshot.identity() == identity)
            target = target?.copy(saved = true, identity = identity)
    }

    fun suspendLink() {
        if (recording || phase in setOf(Phase.Pairing, Phase.Changed, Phase.Unsupported)) return
        close()
        if (target?.saved != true) target = null
        show()
    }

    fun resume(now: Long) {
        if (phase == Phase.Idle && target?.saved == true) open(now)
    }

    private fun open(now: Long) {
        val device = target ?: return
        baseline = device.identity.takeIf { device.saved }
        link = Link(Phase.Connecting, now + 20000)
        show()
        if (!radio.connect(device.address, generation)) dropped(now)
    }

    private fun close() {
        generation++
        radio.close()
        pending = null
        queue.clear()
        requested.clear()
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
        close()
        if (target?.saved == true && (foreground || recording)) {
            link = Link(Phase.Waiting, now + retry.next())
            show("Waiting for your board")
        } else show("No reply. Wake the board and try again.")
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

    fun pairing() = hold(Phase.Pairing, "Pair in Android to read this board.")

    fun tick(now: Long) {
        if (!foreground && !recording) return
        if (link.expired(now)) {
            if (phase == Phase.Waiting) open(now) else dropped(now)
            return
        }
        if (pending != null && now - started >= 12000) return dropped(now)
        if (phase == Phase.Live) {
            snapshot = snapshot.current(now, !recording)
            show()
            for (field in readable) {
                val interval = field.pollSeconds(recording) ?: continue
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
        if (phase != Phase.Live && phase != Phase.Fields) return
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
            current.identity() == baseline && target?.saved == true
    }

    fun complete(token: Long, op: Operation, status: Int, data: ByteArray, now: Long) {
        if (token != generation || op != pending) return
        pending = null
        when (status) {
            5, 8, 15 -> return pairing()
            133 -> return dropped(now)
        }
        if (!op.notify) {
            val fresh = status == 0 && (op.field != Field.Speed || now - started < 3000)
            if (!fresh) polled[op.field] = now - ((op.field.pollSeconds(recording) ?: 2) - 2) * 1000L
            accept(op.field, if (fresh) data else byteArrayOf(), now)
            if (generation != token) return
        }
        pump(now)
    }

    fun notification(token: Long, field: Field, bytes: ByteArray, now: Long) {
        if (token == generation && field in requested && phase == Phase.Live) accept(field, bytes, now)
    }

    private fun accept(field: Field, bytes: ByteArray, now: Long) {
        val next = snapshot.ingest(field, bytes, now)
        if (field == Field.Model) {
            val model = next.model ?: return hold(Phase.Unsupported, "This controller isn’t supported.")
            cursor = MileageCursor(model, target?.mileage)
        }
        val expected = target?.identity
        if (expected != null && when (field) {
            Field.Model -> next.model != expected.model
            Field.Count -> next.byte(field)?.let { it != expected.count } == true
            Field.Firmware -> next.bytes(field)?.let { it != expected.firmware } == true
            Field.MotorId -> next.bytes(field)?.let { it != expected.motorId } == true
            Field.MotorFirmware -> next.bytes(field)?.let { it != expected.motor } == true
            else -> false
        }) return hold(Phase.Changed, "The controller changed. Check the board before pairing again.")
        if (field == Field.Odometer && next.ticks != null) {
            val mileage = cursor?.accept(requireNotNull(next.ticks), now) ?: return
            if (mileage.ticks < (target?.mileage?.ticks ?: 0L)) reset = true
            target = target?.copy(mileage = mileage)
        }
        snapshot = next
        if (phase == Phase.Live) show()
    }

    private fun show(reason: String? = null) {
        val identity = snapshot.identity()
        val ready = phase == Phase.Live && identity != null && snapshot.battery != null
        if (ready && target?.saved == true) retry.reset()
        publish(BoardState(phase, snapshot, reason, address, ready, reset))
    }
}
