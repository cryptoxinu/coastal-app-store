package app.coastal.android

import android.app.Application
import android.bluetooth.le.ScanRecord
import app.coastal.board.nearby
import app.coastal.core.VEHICLE
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [30], application = Application::class)
class ScanTest {
    // The parser is public in Android but left out of the SDK.
    private fun record(bytes: ByteArray) = ScanRecord::class.java.getMethod("parseFromBytes", ByteArray::class.java)
        .invoke(null, bytes) as ScanRecord

    private fun part(type: Int, data: ByteArray) = byteArrayOf((data.size + 1).toByte(), type.toByte()) + data

    @Test fun aRecordAndroidCouldNotParseIsIgnored() {
        val broken = record(byteArrayOf(9, -1, 0))
        assertNull(broken.manufacturerSpecificData)
        assertNull(broken.nearby("one", true))
    }

    @Test fun onlyBoardsAreOffered() {
        val service = part(7, VEHICLE.replace("-", "").chunked(2).map { it.toInt(16).toByte() }.reversed().toByteArray())
        val pairing = part(0xff, byteArrayOf(2, 0, 2, 7, 2, -1, -1, -1))
        val board = requireNotNull(record(service + pairing + part(9, "Deck".toByteArray())).nearby("one", true))
        assertEquals("Deck", board.hint.name)
        assertEquals(true, board.hint.pairing)
        assertNull(record(service).nearby("one", true)?.hint?.pairing)
        assertNull(record(part(9, "Headphones".toByteArray()) + pairing).nearby("two", true))
        assertNotNull(record(part(9, "Boosted Rev".toByteArray())).nearby("three", true)?.unsupported)
    }
}
