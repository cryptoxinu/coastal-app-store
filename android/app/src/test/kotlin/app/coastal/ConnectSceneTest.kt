package app.coastal.android

import app.coastal.board.*
import app.coastal.core.*
import org.junit.Assert.*
import org.junit.Test

class ConnectSceneTest {
    private val board = Nearby("one", Advertisement("Mini X", true, null))
    private val rev = Nearby("rev", Advertisement("Boosted Rev", null, null), "Rev scooters aren’t supported.")
    private fun step(search: Search = Search(), state: BoardState = BoardState(), asked: Boolean = false) = connectStep(true, search, state, asked)

    @Test fun everyFailureIsShortAndHasOneMainButton() {
        val failures = listOf(
            step(Search(note = "$NOT_FOUND. Turn it on, then press its power button 5 times.")),
            step(state = BoardState(message = "Couldn’t connect. Turn it on and move closer.", address = "one")),
            step(Search(results = listOf(rev))), step(state = BoardState(Phase.Unsupported)),
            step(Search(note = BLUETOOTH_OFF)), step(state = BoardState(Phase.Waiting, message = BLUETOOTH_OFF, address = "one")),
            step(Search(note = "Location is off. Turn it on to search.", locationOff = true)),
            step(state = BoardState(Phase.Pairing, forgetPairing = true)))
        for (failure in failures) {
            assertTrue(failure.title, failure.failed)
            assertNotNull(failure.title, failure.action)
            assertNotNull(failure.title, failure.line)
            assertTrue(failure.title, failure.title.split(" ").size in 2..4)
            assertEquals(Rings.None, failure.rings)
            assertTrue(failure.light < step().light)
        }
        assertEquals("Board not found", failures[0].title)
        assertEquals("The steps are one tap away", listOf(Next.Help), failures[0].quiet)
        assertTrue(failures[1].quiet.isEmpty())
        assertEquals("Turn it on and move closer.", failures[1].line)
    }

    @Test fun ringsSpreadWhileLookingAndCloseWhileConnecting() {
        assertEquals(Rings.Spreading, step(Search(true)).rings)
        assertEquals(Rings.Spreading, step(state = BoardState(Phase.Waiting, message = LOOKING, address = "one")).rings)
        for (phase in listOf(Phase.Connecting, Phase.Services, Phase.Fields)) assertEquals(Rings.Closed, step(state = BoardState(phase)).rings)
        assertEquals(1f, step().light)
        assertTrue(step(state = BoardState(Phase.Live)).connected)
    }

    @Test fun onlyANewBoardNeedsThePresses() {
        assertTrue(step(Search(true)).presses)
        val saved = connectStep(true, Search(), BoardState(Phase.Waiting, message = LOOKING, address = "one"), name = "Daily")
        assertFalse(saved.presses)
        assertEquals("Looking for Daily", saved.title)
        assertEquals("Turn it on and keep it close.", saved.line)
    }

    @Test fun reconnectIsOfferedOnlyWhereAPairingMayExist() {
        val pairing = BoardState(Phase.Pairing, address = "one")
        assertEquals(Next.Pair to emptyList<Next>(), step(state = pairing).let { it.action to it.quiet })
        assertEquals(Next.Reconnect to emptyList<Next>(), step(state = pairing, asked = true).let { it.action to it.quiet })
        assertEquals(Next.Bluetooth to listOf(Next.Reconnect), step(state = pairing.copy(forgetPairing = true)).let { it.action to it.quiet })
    }

    @Test fun anUnsupportedBoardIsNamedButNeverOffered() {
        val both = step(Search(true, listOf(rev, board)))
        assertEquals(listOf(board), both.found)
        assertEquals(rev.unsupported, both.line)
        assertNull(both.action)
        assertTrue(step(Search(true, listOf(rev))).presses)
    }

    @Test fun nothingStartsBeforeTheRiderAgrees() {
        val step = connectStep(false, Search(true, listOf(board)), BoardState(Phase.Connecting))
        assertEquals(Next.Terms, step.action)
        assertTrue(step.found.isEmpty() && step.quiet.isEmpty())
    }

    @Test fun distanceNeedsAReadingAndDoesNotFlicker() {
        assertNull(BoardDistance().words(null))
        assertNull(BoardDistance().words(127))
        val distance = BoardDistance()
        assertEquals("Farther away", distance.words(-70))
        assertEquals("Close", distance.words(-65))
        assertEquals("Close", distance.words(-70))
        assertEquals("Farther away", distance.words(-80))
    }

    @Test fun theLightComesAfterTheLastPress() {
        for (presses in listOf(3, 5)) {
            val turn = (0..100).map { Press.at(it / 100f, presses) }
            assertEquals((1..presses).toSet(), turn.map { it.count }.toSet())
            assertTrue(turn.any { it.down })
            assertTrue(turn.filter { it.lit }.all { it.count == presses && !it.down })
            assertEquals("Standing still, it shows the finished step", Press(presses, lit = true), turn.last())
        }
    }
}
