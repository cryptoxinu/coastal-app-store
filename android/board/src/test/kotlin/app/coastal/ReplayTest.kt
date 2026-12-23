package app.coastal.board

import app.coastal.core.*
import org.junit.Assert.*
import org.junit.Test
import java.io.File

class ReplayTest {
    private class Fake : Radio {
        val connections = mutableListOf<String>()
        var powerState = Power.On
        override fun power() = powerState
        var pairing = false
        var paired = false
        override fun bonding() = pairing
        override fun bonded() = paired
        var pending: Operation? = null
        val notifications = mutableListOf<Field>()
        var state = BoardState()
        var time = 0L
        val session = Session(this) { state = it }.apply { foreground = true }
        val identity = Identity(BoardModel.MiniX, 3, listOf(1), listOf(1,2,3), listOf(4))
        val saved = Target("deck", true, identity)
        override fun connect(address: String, generation: Long): Boolean = connections.add(address)
        override fun discover() = true
        override fun begin(operation: Operation): Boolean {
            check(pending == null)
            pending = operation
            if (operation.notify) notifications.add(operation.field)
            return true
        }
        override fun close() { pending = null }
        fun exposeServices(fields: Set<Field> = Field.entries.toSet()) {
            session.connected(time)
            session.discovered(fields, fields, time)
            assertEquals(Field.Model, pending?.field)
        }
        fun reply(status: Int = 0, bytes: ByteArray? = null) {
            val op = requireNotNull(pending)
            pending = null
            val value = bytes ?: when (op.field) {
                Field.Model -> byteArrayOf(6)
                Field.Count -> byteArrayOf(3)
                Field.MotorFirmware -> byteArrayOf(1,2,3)
                Field.MotorId -> byteArrayOf(4)
                Field.Battery -> byteArrayOf(80)
                Field.Charging -> byteArrayOf(0)
                Field.Speed -> byteArrayOf(0,0)
                Field.Odometer -> byteArrayOf(0,0,0,0)
                else -> byteArrayOf(1)
            }
            session.complete(session.generation, op, status, value, time)
        }
        fun drain() {
            repeat(40) { if (pending == null) return else reply() }
            fail("Unbounded polling")
        }
    }

    @Test fun noCharacteristicWrites() {
        val roots = listOf(File("src/main"), File("../app/src/main"), File("../core/src/main"))
        for (root in roots) {
            assertTrue(root.isDirectory)
            root.walk().filter { it.extension in setOf("kt", "java") }.forEach {
                assertFalse(it.name, it.readText().contains("writeCharacteristic"))
            }
        }
    }

    @Test fun firstLinkPollsEvenAfterSavingAndNextLinkVerifies() = with(Fake()) {
        session.select(Target("deck"), time)
        exposeServices()
        drain()
        assertTrue(state.ready)
        session.saved("deck", identity)
        time += 2000
        session.tick(time)
        drain()
        assertTrue(notifications.isEmpty())
        session.dropped(time)
        time += 1000
        session.tick(time)
        exposeServices()
        drain()
        assertEquals(listOf(Field.Battery, Field.Odometer), notifications)
        assertEquals(listOf("deck", "deck"), connections)
    }

    @Test fun staleRepliesStallsAndBackoff() = with(Fake()) {
        session.select(saved, time)
        exposeServices()
        val old = session.generation
        reply(133)
        assertNull(pending)
        time = 999
        session.tick(time)
        assertEquals(1, connections.size)
        session.tick(++time)
        exposeServices()
        session.complete(old, Operation(Field.Model), 0, byteArrayOf(7), time)
        assertEquals(Phase.Fields, session.phase)
        time += 12001
        session.tick(time)
        assertEquals(Phase.Waiting, session.phase)
        session.tick(time + 1999)
        assertEquals(2, connections.size)
        session.tick(time + 2000)
        assertEquals(3, connections.size)
    }

    @Test fun pairingAndChangedControllersStopRetries() = with(Fake()) {
        session.select(saved, time)
        exposeServices()
        reply(5)
        assertEquals(Phase.Pairing, state.phase)
        session.tick(60000)
        assertEquals(1, connections.size)
        session.select(saved, time)
        exposeServices()
        reply(bytes = byteArrayOf(4))
        assertEquals(Phase.Changed, state.phase)
        session.select(Target("other"), time)
        exposeServices()
        reply(bytes = byteArrayOf(7))
        assertEquals(Phase.Unsupported, state.phase)
        assertTrue(notifications.isEmpty())
    }

    @Test fun partialIdentityAndBackgroundRelease() = with(Fake()) {
        session.select(saved, time)
        exposeServices(Field.entries.toSet() - Field.MotorId)
        drain()
        assertEquals(80, state.snapshot.battery)
        assertFalse(state.ready)
        assertTrue(notifications.isEmpty())
        session.foreground = false
        session.suspendLink()
        session.tick(40000)
        assertEquals(Phase.Idle, session.phase)
        session.foreground = true
        session.resume(40000)
        assertEquals(2, connections.size)
    }

    @Test fun missingServicesTwiceSuggestsPairingAndNeverSubscribes() = with(Fake()) {
        session.select(saved, time)
        repeat(2) {
            session.connected(time)
            session.discovered(emptySet(), emptySet(), time)
            time += 1000
            session.tick(time)
        }
        assertEquals(Phase.Pairing, state.phase)
        assertTrue(notifications.isEmpty())
    }

    @Test fun twoModesAndStaleChargeKeepTheGateClosed() = with(Fake()) {
        session.select(Target("deck"), time)
        exposeServices()
        reply()
        reply(bytes = byteArrayOf(2))
        drain()
        assertTrue(state.canRecord)
        assertNull(state.snapshot.identity())
        session.saved("deck", null)
        session.dropped(time)
        session.tick(1000)
        time = 1000
        exposeServices()
        reply()
        reply(bytes = byteArrayOf(2))
        drain()
        assertTrue(notifications.isEmpty())
        session.select(saved, time)
        exposeServices()
        drain()
        val old = session.generation
        time += 35001
        session.tick(time)
        assertNull(state.snapshot.battery)
        session.dropped(time)
        session.notification(old, Field.Battery, byteArrayOf(100), time)
        assertNull(state.snapshot.battery)
    }

    @Test fun backgroundRideKeepsOnlyTheSavedLinkAndDropsChangedIdentity() = with(Fake()) {
        session.select(saved, time)
        exposeServices()
        drain()
        session.recording = true
        session.foreground = false
        session.suspendLink()
        assertEquals(Phase.Live, session.phase)
        session.dropped(time)
        time += 1000
        session.tick(time)
        exposeServices()
        reply()
        reply()
        reply(bytes = byteArrayOf(9))
        assertEquals(Phase.Changed, state.phase)
        assertEquals(listOf("deck", "deck"), connections)
        assertEquals(2, notifications.size)
    }

    @Test fun unsavedBoardDoesNotRetryOnTimeoutOrDrop() = with(Fake()) {
        session.select(Target("candidate"), time)
        session.tick(20000)
        session.tick(60000)
        assertEquals(Phase.Idle, state.phase)
        assertEquals(listOf("candidate"), connections)
    }

    @Test fun transientModelFailureRetriesAndAuthenticationUsesAndroidPairing() = with(Fake()) {
        session.select(saved, time)
        exposeServices()
        reply(257)
        assertEquals(Phase.Waiting, state.phase)
        session.select(saved, time)
        exposeServices()
        reply(137)
        assertEquals(Phase.Pairing, state.phase)
    }

    @Test fun bondingPausesDeadlinesAndPairedRefusalOffersSettings() = with(Fake()) {
        session.select(saved, time)
        exposeServices()
        pairing = true
        session.tick(1000)
        time = 44000
        session.tick(time)
        assertEquals(Phase.Fields, session.phase)
        pairing = false
        paired = true
        session.tick(++time)
        reply(5)
        assertTrue(state.message.orEmpty().contains("forget", true))
    }

    @Test fun leavingTheAppWhilePairingClosesTheLinkOncePairingEnds() = with(Fake()) {
        session.select(saved, time)
        exposeServices()
        pairing = true
        session.tick(++time)
        session.foreground = false
        session.suspendLink()
        session.tick(++time)
        assertEquals("Pairing still needs the link", Phase.Fields, session.phase)
        pairing = false
        session.tick(++time)
        assertEquals(Phase.Idle, session.phase)
        session.foreground = true
        session.resume(++time)
        assertEquals(Phase.Connecting, session.phase)
    }

    @Test fun oneTimeIdentityReadRecovers() = with(Fake()) {
        session.select(saved, time)
        exposeServices()
        reply()
        reply()
        reply(257)
        drain()
        assertFalse(state.ready)
        time += 5000
        session.tick(time)
        drain()
        assertTrue(state.ready)
    }

    @Test fun twoModesCanRecordWithoutUnlockingNotifications() = with(Fake()) {
        session.select(Target("deck"), time)
        exposeServices()
        reply()
        reply(bytes = byteArrayOf(2))
        drain()
        assertTrue(state.canRecord)
        assertNull(state.snapshot.identity())
        assertTrue(notifications.isEmpty())
    }

    @Test fun changedDetailsAreReadableBeforeAccepting() = with(Fake()) {
        session.select(saved, time)
        exposeServices()
        reply(bytes = byteArrayOf(4))
        drain()
        assertEquals(Phase.Changed, state.phase)
        assertEquals(BoardModel.Stealth, state.snapshot.identity()?.model)
        val replacement = requireNotNull(state.snapshot.identity())
        assertFalse(session.useDetails(state.generation - 1, replacement, time))
        assertTrue(session.useDetails(state.generation, replacement, time))
        session.saved("deck", replacement)
        session.tick(4000)
        drain()
        assertTrue(notifications.isEmpty())
    }

    @Test fun startRequiresBothNewReadsAndAnUnpluggedBoard() = with(Fake()) {
        session.select(Target("deck"), time)
        exposeServices()
        drain()
        time++
        session.refreshForRide(time)
        assertEquals(Field.Odometer, pending?.field)
        reply()
        assertNull(state.rideStart)
        assertEquals(Field.Charging, pending?.field)
        reply(bytes = byteArrayOf(1))
        assertNull(state.rideStart)
        assertTrue(notifications.isEmpty())
    }

    @Test fun delayedOrFailedChargerReadCannotApproveStart() = with(Fake()) {
        session.select(Target("deck"), time)
        exposeServices()
        drain()
        session.refreshForRide(++time)
        reply()
        reply(257)
        assertNull(state.rideStart)
        session.refreshForRide(++time)
        reply()
        time += 12001
        reply()
        assertNull(state.rideStart)
        session.refreshForRide(++time)
        reply()
        reply()
        assertEquals(time, state.rideStart)
        session.dropped(time)
        assertNull(state.rideStart)
    }

    @Test fun deniedDescriptorStillPollsAndNeverSuggestsForgetting() = with(Fake()) {
        paired = true
        session.select(saved, time)
        exposeServices()
        while (pending?.notify == false) reply()
        assertEquals(Field.Battery, pending?.field)
        reply(137)
        drain()
        assertEquals(Phase.Live, state.phase)
        assertFalse(state.forgetPairing)
        session.notification(session.generation, Field.Battery, byteArrayOf(5), time)
        assertEquals(80, state.snapshot.battery)
        time += 30000
        session.tick(time)
        drain()
        assertEquals(time, state.snapshot.time(Field.Battery))
        assertEquals(1, notifications.count { it == Field.Battery })
    }

    @Test fun limitedProfileReconnectsWithoutSubscribing() = with(Fake()) {
        session.select(Target("deck"), time)
        exposeServices(Field.entries.toSet() - Field.MotorId)
        drain()
        session.saved("deck", null)
        session.dropped(time)
        session.tick(1000)
        assertEquals(2, connections.size)
        exposeServices()
        drain()
        assertTrue(notifications.isEmpty())
    }

    @Test fun radioOffAndPermissionDeniedSuspendRetries() = with(Fake()) {
        session.select(saved, time)
        powerState = Power.Off
        session.tick(++time)
        assertEquals("Turn on Bluetooth", state.message)
        time += 45000
        session.tick(time)
        assertEquals(1, connections.size)
        powerState = Power.On
        session.tick(++time)
        session.tick(++time)
        assertEquals(2, connections.size)
        exposeServices()
        drain()
        session.recording = true
        session.foreground = false
        powerState = Power.Off
        session.tick(++time)
        assertEquals("Turn on Bluetooth", state.message)
        powerState = Power.Denied
        session.tick(++time)
        assertTrue(state.message.orEmpty().contains("access"))
        assertEquals(2, connections.size)
        powerState = Power.On
        session.tick(++time)
        assertEquals(3, connections.size)
    }


    @Test fun chargerPollAlreadyInFlightDoesNotCount() = with(Fake()) {
        session.select(Target("deck"), time)
        exposeServices()
        drain()
        time = 18000
        session.tick(time)
        while (pending != null && pending?.field != Field.Charging) reply()
        assertEquals(Field.Charging, pending?.field)
        session.refreshForRide(time)
        reply()
        assertNull(state.rideStart)
        reply()
        assertNull(state.rideStart)
        assertEquals(Field.Charging, pending?.field)
        reply(bytes = byteArrayOf(1))
        assertNull(state.rideStart)
    }

    private fun Fake.live() {
        session.select(saved, time)
        exposeServices()
        drain()
        assertEquals(Phase.Live, state.phase)
        time++
    }

    @Test fun finalDistanceIgnoresAPollAlreadyInFlightAndNotifications() = with(Fake()) {
        live()
        time += 30000
        session.tick(time)
        while (pending?.field != Field.Odometer) reply()
        val tap = ++time
        assertTrue(session.readDistance(tap))
        session.notification(session.generation, Field.Odometer, byteArrayOf(5,0,0,0), time)
        assertNull(state.distanceRead)
        reply(bytes = byteArrayOf(6,0,0,0))
        assertNull(state.distanceRead)
        assertEquals(Field.Odometer, pending?.field)
        reply(bytes = byteArrayOf(9,0,0,0))
        assertEquals(tap, state.distanceRead)
        assertEquals(9L, state.snapshot.ticks)
    }

    @Test fun finalDistanceAsksAgainAfterAnImplausibleSample() = with(Fake()) {
        live()
        val tap = ++time
        assertTrue(session.readDistance(tap))
        reply(bytes = byteArrayOf(0,0,0,100))
        assertNull(state.distanceRead)
        assertEquals(Field.Odometer, pending?.field)
        reply(bytes = byteArrayOf(1,0,0,0))
        assertEquals(tap, state.distanceRead)
    }

    @Test fun finalDistanceExpiresAndDoesNotSurviveADrop() = with(Fake()) {
        live()
        assertTrue(session.readDistance(time))
        time += DISTANCE_WAIT
        reply(bytes = byteArrayOf(1,0,0,0))
        assertNull(state.distanceRead)
        assertNull(pending)
        assertTrue(session.readDistance(++time))
        session.dropped(time)
        assertNull(state.distanceRead)
        assertFalse(session.readDistance(++time))
    }

    @Test fun losingModesNeverEnablesSubscriptions() = with(Fake()) {
        session.select(saved, time)
        exposeServices()
        reply()
        reply(bytes = byteArrayOf(1))
        drain()
        assertEquals(Phase.Live, state.phase)
        assertTrue(state.canRecord)
        assertFalse(state.ready)
        assertTrue(notifications.isEmpty())
        session.tick(30000)
        drain()
        assertTrue(notifications.isEmpty())
    }

}
