package app.coastal.android

import app.coastal.core.*
import kotlinx.serialization.Serializable
import java.util.UUID

const val DEMO = "demo"
const val BATTERY_RECALL = "battery-recall"

@Serializable
enum class Finish { Stock, Camo, Photo }

@Serializable
enum class Wheel { Graphite, Orange, Cloud, Aqua, Blue, Rose, Lime, Purple }

@Serializable
data class Kit(val name: String, val parts: Parts, val wheel: Wheel, val id: String = UUID.randomUUID().toString())

@Serializable
data class LastReading(val at: Long, val charge: Int, val mode: Int?, val capacity: Long?, val pack: Int?, val packId: Long?,
                       /// The pack named itself an XR, so the 2017 recall doesn't cover it.
                       val xr: Boolean = false)

@Serializable
data class Profile(
    val id: String, val name: String, val model: BoardModel?, val identity: Identity? = null,
    val finish: Finish = Finish.Stock, val photo: String? = null, val kit: String? = null,
    val calibration: Map<String, Double> = emptyMap(), val reserve: Int = 15,
    val mileage: Mileage? = null, val underside: Boolean = false,
    val last: LastReading? = null, val seenNotices: Set<String> = emptySet(),
    val modelOverride: BoardModel? = null
) {
    val recallAcknowledged get() = BATTERY_RECALL in seenNotices
    val shownModel get() = model?.let { modelOverride ?: it }
    fun setup(parts: Parts?): Setup? = shownModel?.let { choice ->
        val base = Setup(choice, parts, kitId = kit.takeIf { parts != null }, reportedModel = model.takeIf { it != choice })
        base.copy(calibration = calibration[base.key] ?: 1.0)
    }
}

val demoBoard = Profile(DEMO, "Mini X", BoardModel.MiniX)

@Serializable
data class Garage(
    val boards: List<Profile> = emptyList(), val selected: String? = null,
    val kits: List<Kit> = emptyList(), val metric: Boolean? = null, val routes: Boolean = false,
    val agreement: Agreement? = null, val declined: Boolean = false,
    val seenVersions: Map<String, String> = emptyMap(),
    /// The rider's weight, only if they chose to give it. It sharpens battery health and is left out of exports.
    val riderKilograms: Double? = null
) {
    val board get() = boards.find { it.id == selected }
    val kit get() = kits.find { it.id == board?.kit }
    val setup get() = board?.setup(kit?.parts)

    // Before named setups had IDs in the ride data, calibration was keyed by dimensions.
    // Adopt a legacy value once, preferring the fitted setup when several have the same size.
    private fun migrate(profile: Profile): Profile {
        if (profile.calibration.isEmpty()) return profile
        val values = profile.calibration.toMutableMap()
        for ((size, matches) in kits.groupBy { it.parts.detail }) {
            val value = values[size] ?: continue
            val match = matches.find { it.id == profile.kit } ?: matches.singleOrNull() ?: continue
            values.putIfAbsent(match.id, value)
            values.remove(size)
        }
        return profile.copy(calibration = values)
    }

    fun migrateCalibrations() = copy(boards = boards.map(::migrate))
    fun save(profile: Profile) = copy(boards = boards.filterNot { it.id == profile.id } + migrate(profile), selected = profile.id)
    /// New wheels or teeth end the old distance adjustment, which was measured on the old ones.
    fun save(kit: Kit): Garage {
        val changed = kits.any { it.id == kit.id && it.parts != kit.parts }
        return copy(kits = kits.filterNot { it.id == kit.id } + kit,
            boards = if (changed) boards.map { it.copy(calibration = it.calibration - kit.id) } else boards)
    }
    /// The board being edited, fitted with a setup that was just saved. Like the saved boards, it loses the old wheels' adjustment.
    fun fit(kit: Kit, draft: Profile): Profile {
        val changed = kits.any { it.id == kit.id && it.parts != kit.parts }
        return draft.copy(kit = kit.id, calibration = if (changed) draft.calibration - kit.id else draft.calibration)
    }
    fun remove(kit: Kit) = copy(kits = kits.filterNot { it.id == kit.id },
        boards = boards.map { if (it.kit == kit.id) it.copy(kit = null) else it })

    fun duplicate(kit: Kit) = kit.copy(name = kit.name.take(25) + " copy", id = UUID.randomUUID().toString())
    fun forget(id: String): Garage {
        val kept = boards.filterNot { it.id == id }
        return copy(boards = kept, selected = if (selected == id) kept.lastOrNull()?.id else selected)
    }
}
