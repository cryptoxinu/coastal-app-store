package app.coastal.android

import android.app.Application
import app.coastal.core.*
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import java.io.File

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class)
class ConsentTest {
    private val context get() = RuntimeEnvironment.getApplication()
    private val policies by lazy { Policies.load(context) }

    @Test fun bundleIsPinnedAndEveryRouteChecksMaterialChanges() {
        val pinned = mapOf(
            "terms" to ("1.1" to "00d88b0ea8f7fd8eef81c72c6a2a77606ab5c6966cd76955a07f717bc9bbe4de"),
            "safety" to ("1.1" to "9538e5acf4819a8d9a766d639a9116597418f2ec1b98eff4d1bf8b79f48cd1c0"),
            "privacy" to ("1.1" to "5aff47bb41d72cac189730e629aa45ab3f2cd0795e3fdea3f4c62a228f669c5b"),
            "health-data" to ("1.0" to "9179d483339ab0ef3198b928cdc4ace0bebd0ab5cf46069c9d8e0f408fe79f18"),
            "notices" to ("1.0" to "f1cffa971ecce5f2e49b672eaaac4409decb670c2a7f6752d405df219b638b4d")
        )
        val agreement = policies.record(1, true, true)
        assertEquals(pinned, agreement.documents.associate { it.id to (it.version to it.sha256) })
        val prior = agreement.copy(documents = agreement.documents.map {
            if (it.id == "privacy") it.copy(version = "earlier") else it
        })
        assertTrue(policies.allowed(Entry.Start, prior))
        val garage = Garage(agreement = prior)
        assertEquals("privacy", policies.changes(garage).single().id)
        assertTrue(policies.changes(garage.copy(seenVersions = policies.versions)).isEmpty())
        assertFalse(policies.allowed(Entry.Start, agreement.copy(adultAndTerms = false)))
        assertFalse(policies.allowed(Entry.Service, agreement.copy(acceptsRisk = false)))
        val altered = agreement.copy(documents = agreement.documents.map {
            if (it.id == "terms") it.copy(version = "old") else it
        })
        for (entry in Entry.entries) {
            assertEquals(entry == Entry.Finish, policies.allowed(entry, null))
            assertEquals(entry == Entry.Finish, policies.allowed(entry, altered))
            assertTrue(policies.allowed(entry, agreement))
        }
        assertFalse(policies.allowed(Entry.Start, agreement.copy(documents = agreement.documents.map {
            if (it.id == "safety") it.copy(sha256 = "changed") else it
        })))
        assertTrue(policies.allowed(Entry.Connect, agreement.copy(documents =
            agreement.documents.filter { it.requiresAgreement })))
    }

    @Test fun onlyAnHttpsContactIsShownAndABuildFromSourceNamesNobody() {
        val set = PublisherInfo(" u/example ", "https://www.reddit.com/user/example")
        assertEquals("u/example", set.name)
        assertEquals("https://www.reddit.com/user/example", set.contact)
        assertEquals("Message us on Reddit", set.messageLabel)
        for (other in listOf("https://example.com/help", "https://notreddit.com/user/example"))
            assertEquals("Contact the publisher", PublisherInfo("", other).messageLabel)
        for (contact in listOf("", "http://www.reddit.com/user/x", "mailto:someone@example.com", "https://"))
            assertNull(PublisherInfo(" ", contact).contact)
        assertNull(PublisherInfo(" ", "").name)
        for (id in listOf("terms", "privacy", "health-data"))
            assertTrue(policies.text.getValue(id).contains("open **Garage**, then **Settings and privacy**"))
    }

    @Test fun exportAndErasureIncludeRoutesAndProtectHardwareIdentifiers() = runBlocking {
        withTimeout(20000) {
            val storage = Storage(context)
            val kit = Kit("Garden", Parts(86, 55), Wheel.Blue)
            val board = demoBoard.copy(id = "radio-address", identity = Identity(BoardModel.MiniX, 3,
                listOf(1), listOf(1,2,3), listOf(12345678)), last = LastReading(1, 80, 2, null, 2, 87654321L))
            val garage = Garage(agreement = policies.record(1, true, true), riderKilograms = 91.25).save(kit).save(board)
            storage.save(garage)
            val ride = Ride(board.id, garage.setup!!, 0, 0, 80, 87654321L, emptyList())
            storage.checkpoint(ride, false)
            storage.journal.append(Point(ride.id, 1, 0.0, 0.0, 0))
            val export = storage.export(garage).json
            // The rider's weight is saved on the phone and never leaves it.
            for (value in listOf("radio-address", "12345678", "87654321", "motorId", "packId", "riderKilograms", "91.25"))
                assertFalse(export.contains(value))
            for (value in listOf("Garden", "agreement", "latitude", "Mini X")) assertTrue(export.contains(value))
            storage.erase(false)
            assertTrue(storage.rides.first().isEmpty())
            assertEquals(garage, storage.garage.first())
            val photo = File(context.noBackupFilesDir, "photo.jpg").apply { writeText("photo") }
            val cache = File(context.cacheDir, "copy.gpx").apply { writeText("cache") }
            val backup = context.getDatabasePath("coastal.db.damaged-copy").apply { writeText("bad") }
            storage.erase(true)
            assertEquals(Garage(), storage.garage.first())
            assertTrue(storage.preferences.data.first().asMap().isEmpty())
            assertFalse(listOf(photo, cache, backup).any { it.exists() })
            storage.checkpoint(ride, false)
            assertEquals(ride, storage.rides.first().single())
        }
    }

    @Test fun launchRemovesExportsAndOnlyExpiredBackups() = runBlocking {
        val storage = Storage(context)
        val stale = context.getDatabasePath("coastal.db.damaged-expired")
        stale.parentFile!!.mkdirs()
        stale.writeText("expired")
        stale.setLastModified(1)
        val recent = context.getDatabasePath("coastal.db.damaged-current").apply { writeText("current") }
        val copy = File(context.cacheDir, "exports/test.gpx").apply { parentFile!!.mkdirs(); writeText("route") }
        storage.cleanup()
        assertFalse(copy.exists())
        assertFalse(stale.exists())
        assertTrue(recent.exists())
    }
}
