package app.coastal.android

import app.coastal.core.*
import kotlinx.serialization.Serializable
import java.util.UUID

const val DEMO = "demo"

@Serializable
enum class Finish { Stock, Camo, Photo }

@Serializable
enum class Wheel { Graphite, Orange, Cloud, Aqua, Blue, Rose, Lime, Purple }

@Serializable
data class Kit(val name: String, val parts: Parts, val wheel: Wheel, val id: String = UUID.randomUUID().toString())

@Serializable
data class Profile(
    val id: String, val name: String, val model: BoardModel?, val identity: Identity? = null,
    val finish: Finish = Finish.Stock, val photo: String? = null, val kit: String? = null,
    val calibration: Map<String, Double> = emptyMap(), val reserve: Int = 15,
    val mileage: Mileage? = null
) {
    fun setup(parts: Parts?): Setup? = model?.let {
        val base = Setup(it, parts)
        base.copy(calibration = calibration[base.key] ?: 1.0)
    }
}

val demoBoard = Profile(DEMO, "Mini X", BoardModel.MiniX)

@Serializable
data class Garage(
    val boards: List<Profile> = emptyList(), val selected: String? = null,
    val kits: List<Kit> = emptyList(), val metric: Boolean? = null, val routes: Boolean = false
) {
    val board get() = boards.find { it.id == selected }
    val kit get() = kits.find { it.id == board?.kit }
    val setup get() = board?.setup(kit?.parts)

    fun save(profile: Profile) = copy(boards = boards.filterNot { it.id == profile.id } + profile, selected = profile.id)
    fun save(kit: Kit) = copy(kits = kits.filterNot { it.id == kit.id } + kit)
    fun update(id: String, change: (Profile) -> Profile) =
        copy(boards = boards.map { if (it.id == id) change(it) else it })
}
