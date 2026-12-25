package app.coastal.android

import android.app.Application
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createComposeRule
import app.coastal.core.*
import com.github.takahirom.roborazzi.captureRoboImage
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File
import kotlin.math.exp
import kotlin.math.roundToInt
import kotlin.math.roundToLong

/// Battery health in each state a rider can meet, held still for its picture.
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], application = Application::class, qualifiers = "w412dp-h892dp-xhdpi")
class HealthScreenTest {
    @get:Rule val compose = createComposeRule()

    /// A typical rider on a Stealth whose pack has `left` of its range, three miles every third day.
    /// `kilograms` is the weight they gave, if any.
    private fun report(count: Int, left: Double = 0.72, setup: Setup = Setup(BoardModel.Stealth),
                       kilograms: Double? = null): HealthReport {
        val perMile = 100 / RangeModel.ratedMiles(2, 2.0) * exp(0.2) / left
        val rides = List(count) { index ->
            val start = index * 3 * 86400000L
            Ride("deck", setup, start, 0, 98, null, listOf(Segment(2, 0, 98)), end = start + 1200000,
                ticks = (3 / setup.miles(1)).roundToLong(), remaining = 98 - (3 * perMile).roundToInt())
        }
        return RangeModel(setup, rides, pack = 2, now = count * 3 * 86400000L).wear(2, kilograms)!!
    }

    private fun record(name: String, scale: Float, report: HealthReport, tap: Boolean = false) {
        RuntimeEnvironment.setFontScale(scale)
        try {
            compose.setContent {
                CoastalTheme { Box(Modifier.fillMaxSize().background(road)) { Page { Panel { HealthSteps(report, false) } } } }
            }
            if (report.health.value == null) compose.onNodeWithText(healthNeeds(report.health)).assertIsDisplayed()
            else {
                compose.onNodeWithText(healthFigure(report.health)).assertIsDisplayed()
                compose.onNodeWithText(if (report.kilograms == null) HEALTH_WIDE else HEALTH_WIDE_WEIGHED).assertExists()
            }
            compose.onNodeWithText(healthWeight(report.kilograms, false)).assertExists()
            if (tap) {
                compose.onNodeWithText("Battery").performScrollTo().performClick()
                compose.onNodeWithText(healthSentence(HealthStep.Kind.Battery, "Expert")).assertExists()
            }
            val file = File("build/outputs/roborazzi/health-$name.png")
            compose.onRoot().captureRoboImage(file)
            assertTrue("No capture for $name", file.length() > 1000)
        } finally { RuntimeEnvironment.setFontScale(1f) }
    }

    @Test fun worn() = record("worn", 1f, report(12))
    @Test fun wornStepChosen() = record("worn-step", 1f, report(12), tap = true)
    @Test fun wornLargeText() = record("worn-large", 2f, report(12))
    @Test fun bigWheels() = record("wheels", 1f, report(12, setup = Setup(BoardModel.Stealth, Parts(105, 56))))
    @Test fun weightSet() = record("weighed", 1f, report(12, kilograms = 95.0))
    @Test fun weightSetLargeText() = record("weighed-large", 2f, report(12, kilograms = 95.0))
    @Test fun noRides() = record("none", 1f, report(0))
    @Test fun noRidesLargeText() = record("none-large", 2f, report(0))
    @Test @Config(qualifiers = "w320dp-h640dp-xhdpi")
    fun narrow() = record("small", 1f, report(12))
    @Test @Config(qualifiers = "w320dp-h640dp-xhdpi")
    fun narrowAndLargeText() = record("small-large", 2f, report(12), tap = true)

    @Test fun theWeightButtonsStepAndClear() {
        val picked = mutableListOf<Double?>()
        val weighed = report(12, kilograms = 95.0)
        compose.setContent { CoastalTheme { Page { HealthSteps(weighed, true) { picked += it } } } }
        compose.onNodeWithContentDescription("Increase weight").performScrollTo().performClick()
        compose.onNodeWithContentDescription("Decrease weight").performScrollTo().performClick()
        compose.onNodeWithText("Clear weight").performScrollTo().performClick()
        assertEquals(listOf<Double?>(96.0, 94.0, null), picked)
    }

    @Test fun weightWords() {
        assertEquals("Not set", healthWeight(null, true))
        assertEquals("82 kg", healthWeight(82.0, true))
        assertEquals("181 lb", healthWeight(82.0, false))
        // The first tap starts from a typical rider, and no tap leaves what a rider can give.
        assertEquals(83.0, healthWeightStep(null, true, true), 0.0)
        assertEquals(30.0, healthWeightStep(30.0, false, true), 0.0)
        assertEquals(180.0, healthWeightStep(180.0, true, true), 0.0)
        for (kilograms in listOf(30.0, 180.0)) for (up in listOf(false, true))
            assertTrue(healthWeightStep(kilograms, up, false) in BatteryHealth.KILOGRAMS)
        assertEquals(182, (healthWeightStep(82.0, true, false) * 2.20462).roundToInt())
        // A heavier rider's pack reads healthier once the weight is known, on the same rides.
        assertTrue(report(12, kilograms = 105.0).health.value!! > report(12).health.value!! + 0.05)
        assertNull(report(12, kilograms = 500.0).kilograms)
        assertEquals(report(12).health, report(12, kilograms = 500.0).health)
    }

    @Test fun words() {
        val worn = report(12).health
        assertEquals("≈72%", healthFigure(worn))
        assertEquals("Likely 50 to 100%", healthBand(worn))
        val none = report(0).health
        assertEquals("4 more rides", healthFigure(none))
        assertEquals("1 more ride", healthFigure(report(2).health))
        assertNull(healthBand(none))
        assertEquals("Needs 4 more rides that use 10% or more.", healthNeeds(none))
        assertEquals("Needs 1 more ride that uses 10% or more.", healthNeeds(report(2).health))
        assertEquals("−18%", healthChange(-0.184))
        assertEquals("+3%", healthChange(0.031))
        assertEquals("0%", healthChange(0.004))
        assertEquals("14.0 mi", healthStepValue(HealthStep(HealthStep.Kind.New, 14.0, 0.0), false))
        assertEquals("−22% · 8.6 mi", healthStepValue(HealthStep(HealthStep.Kind.Battery, 8.62, -0.22), false))
        val sentences = HealthStep.Kind.entries.map { healthSentence(it, "Expert") } +
            healthSentence(HealthStep.Kind.Riding, "Expert", weighed = true) + HEALTH_WIDE + HEALTH_WIDE_WEIGHED
        for (sentence in sentences) {
            assertTrue(sentence, sentence.split(" ").size <= 12 && "—" !in sentence && "!" !in sentence)
        }
    }
}
