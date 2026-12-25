package app.coastal.android

import android.app.Application
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import app.coastal.board.*
import app.coastal.core.*
import com.github.takahirom.roborazzi.captureRoboImage
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], application = Application::class, qualifiers = "w412dp-h892dp-xhdpi")
class ScreenTest {
    @get:Rule val compose = createComposeRule()

    @Test fun twinsRemainDistinctUntilTheRiderChooses() {
        val ad = Advertisement("Mini X", true, null)
        val search = Search(results = listOf(Nearby("one", ad), Nearby("two", ad)))
        compose.setContent { CoastalTheme { ConnectScene(connectStep(true, search, BoardState()), connect = { error("Unexpected connection") }) {} } }
        compose.onNodeWithText("Mini X · 1").assertExists()
        compose.onNodeWithText("Mini X · 2").assertExists()
        compose.onNodeWithText("Not sure? Move away from other boards.").assertExists()
    }

    @Test fun phone() = record("phone", 1f)
    @Test fun accessible() = record("large", 2f)
    @Test @Config(qualifiers = "w320dp-h640dp-xhdpi")
    fun narrow() = record("small", 1f)
    @Test @Config(qualifiers = "w320dp-h640dp-xhdpi")
    fun narrowAndAccessible() = record("small-large", 2f, listOf("first", "accept", "connect", "looking", "found", "not-found", "connected",
        "riding", "fast", "gap", "help", "disconnected"))
    @Test @Config(qualifiers = "w892dp-h412dp-land-xhdpi")
    fun landscape() = record("landscape", 1f, listOf("first", "connect", "looking", "found", "pairing", "connected", "riding", "fast", "gap", "help"))
    @Test @Config(qualifiers = "w892dp-h412dp-land-xhdpi")
    fun landscapeAndAccessible() = record("landscape-large", 2f, listOf("connect", "looking", "riding", "fast"))

    private val scenes = listOf("first", "demo", "disconnected", "unknown", "riding", "stock",
        "camo", "custom", "setup", "empty", "full", "garage", "detail", "looking",
        "camo-kit", "setup-color", "last", "changed", "long", "agreement", "accept", "declined",
        "privacy", "contact", "settings", "delete", "location", "legacy", "full-battery", "charging", "remote", "document", "recall", "recall-link", "model", "unsaved",
        "connect", "found", "pairing", "limited", "review", "help", "mode", "not-found", "not-supported", "bluetooth-off", "connecting",
        "asked", "pairing-lost", "connected", "waiting", "fast", "gap")

    private fun record(size: String, scale: Float, scenes: List<String> = this.scenes) {
        RuntimeEnvironment.setFontScale(scale)
        val app = RuntimeEnvironment.getApplication()
        // Exercise the private photo path with a bundled image instead of a rider's photo.
        val photo = File(app.noBackupFilesDir, "fixture.webp")
        app.resources.openRawResource(R.drawable.board_mini_x_under).use { input ->
            photo.outputStream().use { input.copyTo(it) }
        }
        try {
            var scene by mutableStateOf(scenes.first())
            compose.setContent {
                CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, scale), LocalStill provides true) {
                    CoastalTheme { key(scene) { Example(scene, photo.name) } }
                }
            }
            for (name in scenes) {
                compose.runOnIdle { scene = name }
                compose.waitForIdle()
                if (name == "custom") compose.waitUntil(8000) {
                    compose.onAllNodesWithContentDescription("My board photo").fetchSemanticsNodes().isNotEmpty()
                }
                if (name == "setup-color") {
                    compose.onNodeWithContentDescription("Orange").performScrollTo().performClick()
                    compose.waitForIdle()
                }
                when (name) {
                    "accept" -> {
                        for (box in compose.onAllNodes(isToggleable()).fetchSemanticsNodes().indices)
                            compose.onAllNodes(isToggleable())[box].performSemanticsAction(SemanticsActions.OnClick)
                        // At the largest text the buttons follow the words instead of staying put.
                        if (scale > 1.35f) compose.onNodeWithText("Data sources").performScrollTo()
                        compose.onNodeWithText("I agree").assertIsDisplayed().assertIsEnabled()
                    }
                    "contact" -> compose.onNodeWithText("Message us on Reddit").performScrollTo().assertIsDisplayed()
                    "settings" -> {
                        compose.onNodeWithText("Delete all Coastal data").assertExists()
                        compose.onNodeWithText("This build doesn’t name a contact.").performScrollTo()
                    }
                    "recall" -> compose.onNodeWithText("Battery recall").assertIsDisplayed()
                    "full-battery" -> compose.onNodeWithText(fullBatteryNotice.detail).assertIsDisplayed()
                    "recall-link" -> {
                        compose.onNodeWithText("I checked my battery").assertDoesNotExist()
                        compose.onNodeWithText("Battery recall").performScrollTo()
                    }
                    "model" -> {
                        compose.onNode(hasText("Model") and hasClickAction()).performScrollTo().performClick()
                        compose.onNodeWithText("Boosted Mini X").performScrollTo()
                    }
                    "last" -> {
                        compose.onNodeWithText("Last charge").assertExists()
                        compose.onNodeWithText("Last range").assertExists()
                    }
                    "riding" -> {
                        compose.onNodeWithText("Trip").assertDoesNotExist()
                        compose.onNodeWithText("Expert mode").assertExists()
                        for (shown in listOf(compose.onNodeWithContentDescription("Speed"), compose.onNodeWithText("Finish ride")))
                            shown.assertIsDisplayed()
                    }
                    "unsaved" -> for (choice in listOf("Save ride", "Keep only what’s saved"))
                        compose.onNodeWithText(choice).assertIsDisplayed().assertIsEnabled()
                    "fast" -> {
                        val laid = mutableListOf<TextLayoutResult>()
                        val digits = compose.onNodeWithText("100.6", useUnmergedTree = true)
                        digits.performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(laid) }
                        // Compose lays this copy out in all the width there was, so hasVisualOverflow is true for any shorter
                        // text. The digits themselves are compared with the space they were given.
                        val text = laid.single()
                        assertFalse("$size drops digits", text.multiParagraph.didExceedMaxLines)
                        val drawn = text.getLineRight(0) - text.getLineLeft(0)
                        val given = digits.fetchSemanticsNode()
                        assertTrue("$size cuts off three digits: $drawn in ${given.size.width}", drawn <= given.size.width + 1)
                        val screen = compose.onRoot().fetchSemanticsNode().size.width
                        assertTrue("$size: ${given.positionInRoot.x} is off the screen",
                            given.positionInRoot.x >= 0 && given.positionInRoot.x + given.size.width <= screen)
                        digits.assertIsDisplayed()
                    }
                    "full" -> compose.onNodeWithText("Start").assertDoesNotExist()
                    "changed" -> compose.onNodeWithText("Keep using it").assertIsDisplayed()
                    "mode" -> compose.onNodeWithText("Stop completely").assertExists()
                    "document" -> compose.onNodeWithContentDescription(policies.documents.first { it.id == "terms" }.title)
                        .performScrollTo().performClick()
                }
                everyControlHasAName("$size $name")
                val file = File("build/outputs/roborazzi/$size-$name.png")
                if (name in setOf("delete", "document")) compose.onNode(isDialog()).captureRoboImage(file)
                else compose.onRoot().captureRoboImage(file)
                assertTrue("No capture for $name", file.length() > 1000)
            }
        } finally { photo.delete(); RuntimeEnvironment.setFontScale(1f) }
    }

    /// What a TalkBack or Voice Access rider needs on every screen: a name for each control, a target of 48 dp and a
    /// heading to jump to.
    private fun everyControlHasAName(screen: String) {
        val least = with(compose.density) { 48.dp.toPx() } - 1
        for (node in compose.onAllNodes(hasClickAction()).fetchSemanticsNodes()) {
            val spoken = listOf(SemanticsProperties.Text, SemanticsProperties.ContentDescription)
                .flatMap { node.config.getOrNull(it).orEmpty() }.joinToString(" ") +
                node.config.getOrNull(SemanticsProperties.EditableText)?.text.orEmpty()
            assertTrue("$screen has a control with no name at ${node.boundsInRoot}", spoken.isNotBlank())
            val target = node.touchBoundsInRoot
            // A control half scrolled off the page reports only the part that shows.
            if (node.boundsInRoot.height >= node.size.height - 1)
                assertTrue("$screen: $spoken is only $target", target.height >= least && target.width >= least)
        }
        assertTrue("$screen has no heading", compose.onAllNodes(isHeading()).fetchSemanticsNodes().isNotEmpty())
    }

    private val links = mapOf(
        "bluetooth-off" to BoardState(Phase.Waiting, message = BLUETOOTH_OFF, address = "one"),
        "connecting" to BoardState(Phase.Connecting, address = "one"),
        "pairing" to BoardState(Phase.Pairing, address = "one"),
        "asked" to BoardState(Phase.Pairing, address = "one"),
        "pairing-lost" to BoardState(Phase.Pairing, address = "one", forgetPairing = true),
        "connected" to BoardState(Phase.Live, Snapshot().ingest(Field.Battery, byteArrayOf(82), 0), address = "one"))

    private val policies by lazy { Policies.load(RuntimeEnvironment.getApplication()) }

    @Composable
    private fun Example(scene: String, photo: String) {
        val kit = Kit("Sunrise", Parts(105, 68), Wheel.Orange)
        val board = when (scene) {
            "model" -> Profile("deck", "Mini X", BoardModel.Stealth, modelOverride = BoardModel.MiniX)
            "recall", "recall-link" -> Profile("deck", "Dual+", BoardModel.DualPlus,
                seenNotices = if (scene == "recall-link") setOf(BATTERY_RECALL) else emptySet())
            "unknown" -> Profile("unknown", "My board", null)
            "camo" -> demoBoard.copy(finish = Finish.Camo, underside = true)
            "camo-kit" -> demoBoard.copy(finish = Finish.Camo, underside = true, kit = kit.id)
            "last" -> demoBoard.copy(id = "deck", last = LastReading(1700000000000L, 82, 2, null, 2, null))
            "changed" -> demoBoard.copy(id = "deck", identity = Identity(BoardModel.MiniX, 3, listOf(1), listOf(1,2,3), listOf(4)))
            "custom" -> demoBoard.copy(finish = Finish.Photo, photo = photo)
            "disconnected" -> demoBoard.copy(id = "deck")
            "long" -> demoBoard.copy(id = "deck", name = "The board for the long way home.")
            "riding", "unsaved", "charging", "full-battery", "limited", "waiting", "gap" -> demoBoard.copy(id = "deck")
            else -> demoBoard
        }
        val garage = Garage(metric = false).save(Profile("second", "Sunset", BoardModel.Stealth)).save(board)
            .let { if (scene == "camo-kit") it.save(kit) else it }
        val riding = scene in setOf("riding", "unsaved", "gap")
        val snapshot = Snapshot().ingest(Field.Model, byteArrayOf(6), 0)
            .ingest(Field.Count, byteArrayOf(3), 0).ingest(Field.Mode, byteArrayOf(2), 0)
            .ingest(Field.Speed, if (riding) byteArrayOf(0, 17) else byteArrayOf(0, 0), 0)
            .ingest(Field.Lights, byteArrayOf(1), 0).ingest(Field.Charging, byteArrayOf(0), 0)
            .ingest(Field.Battery, byteArrayOf(82), 0).ingest(Field.Odometer, byteArrayOf(0, 64, -100, 0), 0)
        val state = when (scene) {
            "disconnected", "unknown", "last", "long" -> BoardState()
            "waiting", "gap" -> BoardState(Phase.Waiting, message = LOOKING, address = board.id)
            "recall", "recall-link" -> BoardState(Phase.Live, snapshot.ingest(Field.Model, byteArrayOf(2), 0)
                .ingest(Field.PackModel, "B2SR".toByteArray(), 0), address = board.id, ready = true)
            "full-battery", "charging" -> BoardState(Phase.Live, snapshot.ingest(Field.Battery, byteArrayOf(98), 0)
                .ingest(Field.Charging, byteArrayOf(if (scene == "charging") 1 else 0), 0), address = board.id, ready = true)
            "changed" -> BoardState(Phase.Changed, snapshot.ingest(Field.MotorId, byteArrayOf(5), 0)
                .ingest(Field.Firmware, byteArrayOf(2), 0).ingest(Field.MotorFirmware, byteArrayOf(1,2,3), 0),
                message = "The controller changed.", address = board.id)
            "limited" -> BoardState(Phase.Live, Snapshot().ingest(Field.Model, byteArrayOf(6), 0), address = board.id)
            else -> BoardState(if (riding) Phase.Live else Phase.Demo, snapshot, address = board.id, ready = true)
        }
        val ride = Ride("deck", Setup(BoardModel.MiniX), 1700000000000L, 0, 96, null,
            listOf(Segment(2, 0, 96)), end = 1700000780000L, ticks = 72800, remaining = 72, peak = 17.8)
        val points = listOf(1, 3, 3, 4, 7, 5, 5, 7, 8, 8, 10).mapIndexed { i, y ->
            Point(ride.id, i.toLong(), y * 0.001, i * 0.002, 0)
        }
        val tab = when (scene) {
            "stock", "camo", "custom", "camo-kit", "model" -> Screen.Customize
            "setup", "setup-color" -> Screen.Setup
            "empty", "full" -> Screen.Rides
            "garage" -> Screen.Garage
            "help" -> Screen.Help
            "remote" -> Screen.Remote
            "mode" -> Screen.Mode
            "agreement", "accept", "document", "review" -> Screen.Agreement
            "privacy", "contact", "settings", "delete" -> Screen.Privacy
            "location", "legacy" -> Screen.Location
            "detail" -> Screen.Detail
            in links.keys, "looking", "found", "not-found", "not-supported" -> Screen.Find
            else -> Screen.Board
        }
        if (scene == "first") {
            Box(Modifier.fillMaxSize().background(road)) {
                Welcome({}, {})
            }
            return
        }
        Frame(tab, {}, {}) {
            when (tab) {
                Screen.Agreement -> AgreementScreen(policies, agreed = scene == "review") { _, _ -> }
                Screen.Privacy -> {
                    PrivacyScreen(policies, garage.copy(agreement = policies.record(1700000000000L, true, true)), false, {}, {}, {},
                        if (scene == "contact") PublisherInfo("u/example", "https://www.reddit.com/user/example")
                        else PublisherInfo("", ""))
                    if (scene == "delete") DeleteDialog(true, {}, {})
                }
                Screen.Location -> LocationScreen(scene == "legacy", {}, {})
                Screen.Help -> PairingHelp({}, {})
                Screen.Remote -> Steps(remoteSteps)
                Screen.Mode -> Steps(modeSteps)
                Screen.Board -> if (scene == "connect" || scene == "declined")
                    ConnectScene(connectStep(scene == "connect", Search(), BoardState()), connect = {}) {}
                else if (scene == "fast") RideView("Mini X", "Connected", charge, 62.51, ride, true, 2, "On", 82, 15, null) {
                    Action("Finish ride", primary = true) {}
                }
                else Dashboard(garage, state, emptyList(), ride.takeIf { riding }, scene == "gap", {}, {}, {}, {}, {}, {},
                    step = RideStep.Unsaved.takeIf { scene == "unsaved" })
                Screen.Customize -> YourBoard(garage, board, {}, {}, {}, {})
                Screen.Setup -> SetupEditor(board, null) {}
                Screen.Rides -> Rides(if (scene == "empty") emptyList() else listOf(ride, ride.copy(id = "older")),
                    false, { points }, {}, {})
                Screen.Detail -> RideDetail(ride, false, points, {}, {})
                Screen.Garage -> GarageScreen(garage, false, {}, {}, {}, {}, {})
                Screen.Find -> ConnectScene(connectStep(true, when (scene) {
                    "looking" -> Search(scanning = true)
                    "found" -> Search(results = listOf(Nearby("one", Advertisement("Mini X", true, null), rssi = -50),
                        Nearby("second", Advertisement("The long way home longboard", true, null), rssi = -88)))
                    "not-supported" -> Search(results = listOf(Nearby("rev", Advertisement("Boosted Rev", null, null), "Rev scooters aren’t supported.")))
                    "not-found" -> Search(note = "Board not found. Turn it on, then press its power button 5 times.")
                    else -> Search()
                }, links[scene] ?: BoardState(), asked = scene == "asked"), saved = garage.boards, connect = {}) {}
            }
        }
    }
}
