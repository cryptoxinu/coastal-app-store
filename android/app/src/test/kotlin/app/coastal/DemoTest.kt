package app.coastal.android

import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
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

    @Test fun startAndFinishDemoFromLauncher() {
        compose.waitUntil(10000) { compose.onAllNodesWithText("Try the demo").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Try the demo").performClick()
        compose.onNodeWithText("82%").assertExists()
        compose.onNodeWithText("Start ride").performClick()
        compose.onNodeWithText("Finish ride").performClick()
        compose.onNodeWithText("Rides").performClick()
        compose.waitUntil(10000) { compose.onAllNodesWithContentDescription("Ride details").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithContentDescription("Ride details").performClick()
        compose.onNodeWithText("Delete ride").performScrollTo().performClick()
        compose.onNodeWithText("Keep ride").performClick()
        compose.onNodeWithText("Delete ride").assertExists()
    }

    @Test fun rotationKeepsRecording() {
        compose.waitUntil(10000) { compose.onAllNodesWithText("Try the demo").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Try the demo").performClick()
        compose.onNodeWithText("Start ride").performClick()
        compose.activityRule.scenario.recreate()
        compose.onNodeWithText("Finish ride").assertExists()
    }
}
