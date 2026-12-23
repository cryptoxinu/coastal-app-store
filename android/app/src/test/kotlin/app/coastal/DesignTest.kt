package app.coastal.android

import android.app.Application
import androidx.compose.ui.graphics.luminance
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class)
class DesignTest {
    @Test fun destructiveTextReadsOnEverySurfaceItIsUsedOn() {
        val surfaces = mapOf("page" to road, "card" to surface, "button" to raised,
            "dialog" to palette.surfaceContainerHigh, "menu" to palette.surfaceContainer)
        for ((name, back) in surfaces) {
            val ratio = (stopText.luminance() + 0.05f) / (back.luminance() + 0.05f)
            assertTrue("$name is $ratio", ratio >= 4.5f)
        }
    }
}
