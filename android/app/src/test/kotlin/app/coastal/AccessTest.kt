package app.coastal.android

import android.app.Application
import androidx.compose.foundation.layout.Column
import androidx.compose.material3.Text
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshots.Snapshot
import androidx.compose.ui.semantics.*
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.junit4.v2.createComposeRule
import app.coastal.board.*
import app.coastal.core.*
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/// Every main task from start to finish, finding each control by the words TalkBack and Voice Access use.
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "w412dp-h892dp-mdpi")
class AccessTest {
    @get:Rule val compose = createAndroidComposeRule<MainActivity>()

    private fun await(text: String) =
        compose.waitUntil(10000) { compose.onAllNodesWithText(text).fetchSemanticsNodes().isNotEmpty() }
    private fun demo() {
        await("Try the demo")
        compose.onNodeWithText("Try the demo").performClick()
        await("Start ride")
    }
    private fun pane(title: String) = compose.onNode(SemanticsMatcher.expectValue(SemanticsProperties.PaneTitle, title)).assertExists()

    @Test fun agreeAndStart() {
        await("Get started")
        compose.onNodeWithText("Get started").performClick()
        await("I agree")
        pane("Before you ride")
        for ((words, document) in listOf("I’m 18" to "Terms of Use", "I accept the risks" to "Risk Agreement")) {
            val box = compose.onNode(hasText(words, substring = true) and isToggleable()).performScrollTo()
            box.assert(SemanticsMatcher.expectValue(SemanticsProperties.ToggleableState, ToggleableState.Off))
            // The document is its own stop, and reading it ticks nothing.
            compose.onNodeWithContentDescription(document).assertHasClickAction().performClick()
            compose.onNode(isDialog()).assertExists()
            compose.onNodeWithText("Close").performClick()
            box.assertIsOff()
            box.performSemanticsAction(SemanticsActions.OnClick)
            box.assertIsOn()
        }
        for (document in listOf("Privacy", "Health data", "Data sources"))
            compose.onNodeWithText(document).assertIsDisplayed().assertHasClickAction()
        compose.onNodeWithText("I agree").assertIsEnabled().performClick()
        await("Connect your board")
        pane("Board")
        // Android asks for access only once the rider taps Connect.
        assertNull(shadowOf(compose.activity).lastRequestedPermission)
        compose.onNodeWithText("Connect").performClick()
        compose.waitForIdle()
        pane("Connect")
        assertNotNull(shadowOf(compose.activity).lastRequestedPermission)
    }

    /// A second look at the terms is only that. Leaving it, by the button or by Back, must not take the agreement away.
    @Test fun reviewingTheTermsAfterAgreeingNeverDeclinesThem() {
        await("Try the demo")
        val app = compose.activity.application as Coastal
        val agreement = app.policies.record(1, true, true)
        compose.runOnIdle { app.garage.value = Garage(agreement = agreement).save(demoBoard) }
        await("Garage")
        compose.onNodeWithText("Garage").performClick()
        compose.onNodeWithText("Settings and privacy").performScrollTo().performClick()
        for (leave in listOf(compose.onNodeWithText("Close"), compose.onNodeWithContentDescription("Back"))) {
            compose.onNodeWithText("Review terms").performScrollTo().performClick()
            pane("Before you ride")
            compose.onNodeWithText("Not now").assertDoesNotExist()
            leave.performClick()
            pane("Settings and privacy")
            compose.runOnIdle {
                assertEquals(agreement, app.garage.value?.agreement)
                assertEquals(false, app.garage.value?.declined)
                assertTrue(app.permits(Entry.Connect))
            }
        }
    }

    @Test fun readChargeAndRange() {
        demo()
        // Each figure is one stop, with its name.
        compose.onNode(hasText("Charge") and hasText("82%")).assertExists()
        compose.onNode(hasText("Estimated range") and (hasText(" mi", substring = true) or hasText(" km", substring = true))).assertExists()
        compose.onNodeWithText("Demo · Simulated readings")
            .assert(SemanticsMatcher.expectValue(SemanticsProperties.LiveRegion, LiveRegionMode.Polite))
    }

    @Test fun rideThenDeleteIt() {
        demo()
        compose.onNodeWithText("Start ride").performClick()
        await("Finish ride")
        compose.onNodeWithContentDescription("Speed").assertExists()
        compose.onNodeWithText("Finish ride").performClick()
        await("Start ride")
        compose.onNodeWithText("Rides").performClick()
        val ride = hasClickAction() and hasText("Mini X", substring = true)
        compose.waitUntil(10000) { compose.onAllNodes(ride).fetchSemanticsNodes().isNotEmpty() }
        compose.onNode(ride).performClick()
        pane("Ride details")
        compose.onNodeWithText("Delete ride").performScrollTo().performClick()
        compose.onNodeWithText("Delete").performClick()
        await("No rides yet")
    }

    @Test fun makeAWheelSetup() {
        demo()
        compose.onNode(SemanticsMatcher("customizes the board") { it.config.getOrNull(SemanticsActions.OnClick)?.label == "Customize board" }).performScrollTo().performClick()
        pane("Your board")
        compose.onNodeWithText("New setup").performScrollTo().performClick()
        compose.onNode(hasSetTextAction() and hasText("Setup name")).performTextInput("Weekend")
        compose.onNodeWithContentDescription("Increase Pulley teeth").performScrollTo().performClick()
        compose.onNodeWithContentDescription("Orange").performScrollTo().performClick().assertIsSelected()
        compose.onNodeWithText("Save setup").performClick()
        compose.onNode(hasText("Weekend") and hasClickAction()).performScrollTo().assertIsSelected()
        compose.onNodeWithContentDescription("Options for Weekend").performClick()
        compose.onNodeWithText("Edit").assertExists()
        compose.onNodeWithText("Duplicate").performClick()
        // The sliders say their value, not how far along the track it is.
        compose.onNodeWithContentDescription("Battery reserve").performScrollTo()
            .assert(SemanticsMatcher("says its percent") { it.config.getOrNull(SemanticsProperties.StateDescription)?.endsWith(" percent") == true })
    }

    @Test fun exportAndDeleteData() {
        demo()
        compose.onNodeWithText("Garage").performClick()
        compose.onNode(hasText("Mini X") and hasClickAction()).assertIsSelected()
        compose.onNodeWithText("Settings and privacy").performScrollTo().performClick()
        pane("Settings and privacy")
        compose.onNodeWithText("Export data").performScrollTo().assertIsEnabled().assertHasClickAction()
        compose.onNodeWithText("Delete all Coastal data").performScrollTo().performClick()
        compose.onNodeWithText("Delete").performClick()
        await("Try the demo")
    }

    @Test fun figuresAndRidesAreSpokenInWords() {
        assertEquals("Unavailable", spokenFigure("—"))
        assertEquals("96% to 72%", spokenFigure("96% → 72%"))
        assertEquals("Expert", spokenFigure("Expert"))
        assertEquals("Ride started.", rideChange(before = false, now = true))
        assertEquals("Ride finished.", rideChange(before = true, now = false))
        assertNull(rideChange(before = true, now = true))
    }
}

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class, qualifiers = "w412dp-h892dp-mdpi")
class ConnectAccessTest {
    @get:Rule val compose = createComposeRule()

    @Test fun eachNearbyBoardHasItsOwnConnectButton() {
        val ad = Advertisement("Mini X", true, null)
        val chosen = mutableListOf<String>()
        compose.setContent { CoastalTheme {
            ConnectScene(connectStep(true, Search(results = listOf(Nearby("one", ad), Nearby("two", ad, rssi = -80))), BoardState()),
                connect = { chosen += it }) {}
        } }
        compose.onNodeWithContentDescription("Connect to Mini X · 2").performScrollTo()
            .assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "Farther away")).performClick()
        assertEquals(listOf("two"), chosen)
    }

    @Test fun aMissedReadingIsNotAnnouncedButALongGapIs() {
        var gap by mutableStateOf(false)
        // The raw value is on screen too, so a change the screen never saw can't pass as a steady one.
        fun change(to: Boolean, after: Long) {
            compose.runOnIdle { gap = to; Snapshot.sendApplyNotifications() }
            compose.mainClock.advanceTimeBy(after)
            compose.onNodeWithText("Gap $to").assertExists()
        }
        compose.mainClock.autoAdvance = false
        compose.setContent { Column {
            Text("Gap $gap")
            Text(steady(if (gap) "Ride paused" else "Connected", gap))
        } }
        change(true, after = 1000)
        compose.onNodeWithText("Connected").assertExists()
        change(false, after = 5000)
        compose.onNodeWithText("Connected").assertExists()
        change(true, after = 4000)
        compose.onNodeWithText("Ride paused").assertExists()
        change(false, after = 100)
        compose.onNodeWithText("Connected").assertExists()
    }

    @Test fun refusedAccessLeadsToSettings() {
        var closed = false
        compose.setContent { CoastalTheme { AccessRefused("Bluetooth access is needed to find your board.") { closed = true } } }
        compose.onNodeWithText("Open Settings").assertHasClickAction()
        compose.onNodeWithText("Not now").performClick()
        assertTrue(closed)
    }
}
