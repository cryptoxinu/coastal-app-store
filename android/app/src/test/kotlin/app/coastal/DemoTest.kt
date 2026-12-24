package app.coastal.android

import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.*
import androidx.core.view.WindowCompat
import androidx.lifecycle.Lifecycle
import app.coastal.core.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import org.junit.Assert.assertFalse
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "w412dp-h892dp-mdpi")
class DemoTest {
    @get:Rule val compose = createAndroidComposeRule<MainActivity>()

    private fun await(text: String) =
        compose.waitUntil(10000) { compose.onAllNodesWithText(text).fetchSemanticsNodes().isNotEmpty() }

    @Test fun anOpenRideIsOnBoardWhenTheRiderReturns() {
        await("Try the demo")
        val app = compose.activity.application as Coastal
        compose.onNodeWithText("Try the demo").performClick()
        compose.onNodeWithText("Rides").performClick()
        compose.onNodeWithText("No rides yet").assertExists()
        // The demo ends when the app is left, so stand in for a real ride.
        compose.runOnIdle { app.active.value = Ride("deck", Setup(BoardModel.MiniX), 0, 0, 90, null, emptyList()) }
        compose.onNodeWithText("No rides yet").assertExists()
        compose.activityRule.scenario.moveToState(Lifecycle.State.CREATED)
        compose.activityRule.scenario.moveToState(Lifecycle.State.RESUMED)
        await("Finish ride")
    }

    @Test fun startAndFinishDemoFromLauncher() {
        compose.waitUntil(10000) { compose.onAllNodesWithText("Try the demo").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Try the demo").performClick()
        compose.onNodeWithText("82%").assertExists()
        compose.onNodeWithText("Start ride").performClick()
        await("Finish ride")
        compose.onNodeWithText("Finish ride").performClick()
        await("Start ride")
        compose.onNodeWithText("Rides").performClick()
        compose.waitUntil(10000) { compose.onAllNodes(hasClickAction() and hasText("Mini X", true)).fetchSemanticsNodes().isNotEmpty() }
        compose.onNode(hasClickAction() and hasText("Mini X", true)).performClick()
        compose.onNodeWithText("Delete ride").performScrollTo().performClick()
        compose.onNodeWithText("Keep ride").performClick()
        compose.onNodeWithText("Delete ride").assertExists()
    }

    @Test fun rotationKeepsRecording() {
        compose.waitUntil(10000) { compose.onAllNodesWithText("Try the demo").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Try the demo").performClick()
        compose.onNodeWithText("Start ride").performClick()
        await("Finish ride")
        compose.activityRule.scenario.recreate()
        compose.onNodeWithText("Finish ride").assertExists()
    }

    @Test fun unsavedSetupSurvivesRotation() {
        compose.waitUntil(10000) { compose.onAllNodesWithText("Try the demo").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Try the demo").performClick()
        compose.onNodeWithText("Stock · 80 mm · 56T").performClick()
        compose.onNodeWithText("Orange camo").performClick()
        compose.onNodeWithText("New setup").performScrollTo().performClick()
        compose.onAllNodes(hasSetTextAction())[0].performTextInput("Sunrise")
        compose.onNodeWithContentDescription("Increase Wheel size (mm)").performScrollTo().performClick()
        compose.activityRule.scenario.recreate()
        compose.onNodeWithText("Sunrise").assertExists()
        compose.onNodeWithText("81").assertExists()
        compose.onNodeWithText("Save setup").performClick()
        compose.onNodeWithContentDescription("Show top").assertExists()
        compose.onNodeWithText("Save board").performClick()
        compose.onNodeWithText("Sunrise · 81 mm · 56T").assertExists()
    }

    @Test fun forgetBoardFromGarage() {
        compose.waitUntil(10000) { compose.onAllNodesWithText("Try the demo").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Try the demo").performClick()
        compose.onNodeWithText("Garage").performClick()
        compose.onNodeWithContentDescription("Options for Mini X").performClick()
        compose.onNodeWithText("Forget board").performClick()
        compose.onNodeWithText("Forget Mini X?").assertExists()
        compose.onNodeWithText("Forget board").performClick()
        compose.onNodeWithText("Try the demo").assertExists()
    }


    @Test fun noConsentIsAssumedAndNotNowKeepsPrivacyAndDemo() {
        await("Get started")
        compose.onNodeWithText("Get started").performClick()
        val agree = compose.onNodeWithText("Agree and continue")
        agree.assertIsNotEnabled()
        compose.onNodeWithText("I’m 18", substring = true).performSemanticsAction(SemanticsActions.OnClick)
        agree.assertIsNotEnabled()
        compose.onNodeWithText("I accept the risks", substring = true).performSemanticsAction(SemanticsActions.OnClick)
        agree.assertIsEnabled()
        compose.onNodeWithText("Not now").performClick()
        await("Agree to the terms to connect and ride.")
        compose.onNodeWithText("Review terms").assertHasClickAction()
        compose.onNodeWithText("Garage").performClick()
        compose.onNodeWithText("Settings and privacy").performScrollTo().performClick()
        compose.onNodeWithText("Export data").assertExists()
        compose.onNodeWithContentDescription("Back").performClick()
        compose.onNodeWithText("Try the demo").performScrollTo().performClick()
        compose.onNodeWithText("82%").assertExists()
    }

    // Coastal is always dark, so its icons stay light whatever theme the phone uses.
    @Test @Config(qualifiers = "w412dp-h892dp-notnight-mdpi")
    fun systemBarIconsStayLightOnALightPhone() {
        await("Try the demo")
        compose.runOnIdle {
            val window = compose.activity.window
            val bars = WindowCompat.getInsetsController(window, window.decorView)
            assertFalse(bars.isAppearanceLightStatusBars)
            assertFalse(bars.isAppearanceLightNavigationBars)
        }
    }

    @Test @Config(sdk = [30])
    fun reconnectingOnOlderAndroidDoesNotAskForLocation() {
        await("Try the demo")
        val app = compose.activity.application as Coastal
        compose.runOnIdle {
            app.garage.value = Garage(agreement = app.policies.record(1, true, true))
                .save(Profile("00:11:22:33:AA:BB", "My board", BoardModel.MiniX))
        }
        await("Reconnect")
        compose.onNodeWithText("Reconnect").performClick()
        compose.onNodeWithText("Find nearby boards").assertDoesNotExist()
        compose.onNodeWithText("My board").assertExists()
    }

}
