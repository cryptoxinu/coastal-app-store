# Batteries: what is known, and how Coastal estimates health

Research first, then the formula built on it. Board and pack facts are in [BOARDS.md](BOARDS.md). Web sources were read on December 24, 2026. "Forum" marks an owner's report nobody else confirmed.

## The cells

| Pack | Chemistry | How sure |
| --- | --- | --- |
| First generation and SR | Lithium iron phosphate (LFP), 12 in series | Boosted's FAQ says LiFePO4. A captured pack message shows 12 cells at 3.32 V. The A123 26650 cell is forum only |
| XR | NMC, LG INR18650HG2, 13 in series, 2 in parallel | Two teardowns. One cites Boosted's safety sheet |
| Rev | Unknown | |

## How these cells age

| Finding | Number | Source |
| --- | --- | --- |
| Cycles to 80% capacity, LFP (A123 18650) | 2,500 to 9,000 full cycles | [Preger et al. 2020, Sandia](https://www.osti.gov/pages/biblio/1650174), tested cells of the same makers |
| Cycles to 80% capacity, NMC (LG HG2, the XR's cell) | 200 to 2,500 full cycles | Same study |
| LFP wears faster hot; NMC wore slower at 35 °C than at 15 °C | Direction only | Same study |
| A123 26650 cycle life | More than 4,000 cycles at 1C, full depth | [Lithium Werks datasheet](https://lithiumwerks.com/wp-content/uploads/2022/08/26650-Power-Cell-080322.pdf) |
| HG2 cycle life, maker's floor | At least 70% after 300 cycles at 10 A | [LG datasheet](https://files.batteryjunction.com/frontend/files/lg-hg2-18650.pdf) |
| HG2 stored full | At least 90% left after 30 days at 23 °C. At least 80% recovered after a week at 60 °C | Same datasheet |
| Sitting charged ages a pack. More charge and more heat, more loss | Loss steps up above about 60% charge | [Keil et al. 2016](https://iopscience.iop.org/article/10.1149/2.0411609jes); Preger agrees |
| Capacity can fall slowly for years, then quickly (the knee) | No fixed point | [Attia et al. 2022](https://doi.org/10.1149/1945-7111/ac6d13), not opened from here |
| Boosted's own claim, first generation | "over 2000 charge cycles", "usually a 5 year lifespan" | [Boosted FAQ, 2016](https://web.archive.org/web/20160224130748/http://boostedboards.com/faq/) |
| Electric cars, for scale | 2.3% a year on average | [Geotab](https://www.geotab.com/blog/ev-battery-health/) |

What follows for Boosted packs:

- The last pack was made in 2020. Every pack is six years old or more, so time and storage matter more than cycles. 2,000 cycles of 7 miles is 14,000 miles, more than most boards have covered.
- LFP packs should hold capacity well. The XR's cells have a far shorter cycle life, softened by Boosted using about 71% of them.
- A pack can also fail in one step: a weak cell group ends the ride early while the rest still hold charge. Health has to follow a sudden drop, not smooth it away.
- No study of aged Boosted packs was found. Coastal assumes nothing about how worn a pack is before it has rides to go on.

## Cold, heat and current

| Finding | Number | Source |
| --- | --- | --- |
| HG2 capacity, cell soaked at 0 °C | 80% of rated | LG datasheet, at a gentle 0.6 A |
| HG2 capacity at −10 °C | 60% | Same |
| HG2 capacity at 60 °C | 95% | Same |

A pack on a board starts at room temperature and warms as it works, so it loses less than a soaked cell. Coastal assumes half the textbook loss: 13% at 0 °C. That is an assumption until measured on a board.

Current barely changes how much charge a healthy pack gives. It does pull the voltage down, more so in an old pack, so a worn pack can cut out under hard acceleration with charge still showing. Coastal can't see voltage.

## How others estimate health

| Who | How | What Coastal takes from it |
| --- | --- | --- |
| Phones and laptops (TI Impedance Track) | Two rested voltage readings and the charge passed between them. An update needs at least 37% of the pack to pass | A short ride says little. Coastal weighs a ride by the charge it used and adds short rides together. [TI SLUA450](https://www.ti.com/lit/pdf/slua450) |
| iPhone | "Maximum capacity", against new | The same definition. [Apple](https://support.apple.com/en-us/101575) |
| VESC (open motor controller) | Charge level from voltage against a capacity the owner types in. Counts watt hours used. Learns no health | Wh per mile is the unit builders compare. [bldc](https://github.com/vedderb/bldc), GPL-3.0, nothing copied |
| Open Xiaomi-compatible BMS | Counts charge against a capacity the owner measured and typed in | Health needs a capacity reference. Boosted's is the rated pack. [BotoX](https://github.com/BotoX/xiaomi-m365-compatible-bms), nothing copied |
| Boosted SR pack | Sends charge left, a full figure and a percent to the controller | See below |

Open data that could check a formula later: Sandia's cycling data for these cells at [batteryarchive.org](https://www.batteryarchive.org), and [Kollmeyer's HG2 tests](https://data.mendeley.com/datasets/b5mj79w5w9/2) from −20 to 40 °C (CC BY 4.0). Nothing from either is in this repository.

## What a Boosted pack reports

- **Percent.** One captured SR message reads `D2 08 C4 09 5A`: 2,258, then 2,500, then 90. 2,258 ÷ 2,500 is 90%. Our reading, not the author's: charge left and a full figure in milliamp hours, and the percent between them. The author marks only the percent.
- **The capacity count.** Coastal reads one number from the pack. The original app took 2,400,000 as a new SR and 4,000,000 as a new XR. As millionths of an amp hour that is 2.4 and 4.0 Ah. Nobody has confirmed the unit, or whether it falls as a pack ages.
- **Percent of what?** Unknown, and it decides what miles per percent can show.
  - If the pack relearns its full figure, an aged pack still runs 100 to 0, and gives fewer miles per percent all the way down. Miles per percent then shows health. Coastal's estimate assumes this.
  - If the full figure is fixed at the factory, an aged pack gives the same miles per percent and then stops early with charge still showing. Ride data above that point shows nothing. A pack that has been ridden to a low percent can't have lost more than that.
  - The 2,500 in the captured message is the cell's exact rated figure, on a pack years old. That leans toward a fixed figure, on one message.

## Energy per mile, for scale

| Vehicle | Wh per mile | From |
| --- | --- | --- |
| XR board at its rating | 14.2 | 199 Wh ÷ 14 mi |
| Plus, measured in Eco | 13.7 | 199 Wh ÷ 14.5 mi |
| Mini S, measured | 13.9 | 99 Wh ÷ 7.1 mi |
| Mini X, measured at a moderate pace | 18.4 | 199 Wh ÷ 10.8 mi |
| Rev at its rating | 16.8 | 370 Wh ÷ 22 mi |
| Rev, measured at 13 mph | 22.4 | 370 Wh ÷ 16.5 mi |

The same new board spans 13.7 to 18.4 Wh per mile with pace alone. That spread, before weight and hills, is why one rider's miles can't be read straight off as battery health.

## The estimate

Health is how much of a new pack's range this pack still gives, as a percentage with a range around it. It is never above 100%, and it says nothing about whether a pack is safe.

1. **A reading** is one ride that used 10% or more, or shorter rides added together until they do. It is the battery percent used per mile, divided by what a new pack would use in that ride mode on those wheels and that pulley. The new figure is Boosted's own formula for the mode, scaled by Boosted's rated range for the model and pack.
2. **Cold comes out first.** On iPhone each ride carries the forecast temperature, and the range model's cold curve is taken out of the reading. Android keeps no temperature, so its range is a little wider.
3. **The middle reading counts**, with newer rides and longer rides weighing more. A reading loses half its weight in a year and is dropped after two.
4. **The rider's share comes off.** Riders use about 22% more per mile than Boosted's figure: weight, stops, hills and rougher roads. What is left is put down to the battery. A rider who gives their weight gets their own share: 70% of the energy follows the weight of rider and board, so a 105 kg rider is expected to use about 17% more than an 82 kg one.
5. **The range** covers eight packs in ten. Almost all of it is how much riders differ, because a heavy rider on a good pack and a light rider on a worn pack give the same readings.

Changing wheels doesn't change health: each reading is compared with a new pack on the wheels it was ridden on. Ride mode is handled the same way.

Both apps run the same arithmetic. [shared/vectors/health.json](../shared/vectors/health.json) holds the cases, and both test suites read it.

### Which rides count

| Ride | What happens | Why |
| --- | --- | --- |
| Used 10% or more over half a mile or more | Counts alone | The gauge moves in whole percents, so less says little |
| Shorter | Added to others in the same mode and wheels until they reach 10% | Tiny drops are mostly rounding |
| Interrupted, charged on the way, or faster than 45 mph | Left out | The board was carried, plugged in or on a train |
| Under 1 or over 25 miles for a full charge | Left out | No pack does that |
| From another pack ID | Left out | A swapped pack starts again |
| Older than two years, or dated after today | Left out | Too old to describe the pack, or the clock was wrong |
| Anything else odd | Counts like any other ride | The middle reading doesn't move for one wild ride, however wild |

There is no cut-off for a ride that is merely unusual. A median was chosen over trimming because a ride pushed home, a headwind and a friend borrowing the board each move it no further than an ordinary ride would.

**A real change is still followed.** When every ride after some day sits at a new level, at least 20% away and far outside the noise, with three rides on each side, the estimate restarts from that day. A newer pack with no pack ID, a failed cell group and a wheel change nobody entered all look like this. Two odd rides in a row are not enough.

### Edge cases

| Case | What Coastal does | Covered by |
| --- | --- | --- |
| Tiny percent drops | Pooled to 10% | `short rides count once they add up to 10%` |
| Charge rises mid-ride, or between readings | The ride is left out | `a carried board, a charge mid-ride and a train ride are left out` |
| Pushed, carried, or on a train or bus | Left out when the numbers are impossible, outvoted otherwise | The same case, and `a pushed ride and a ride on the wrong wheels barely move it` |
| App closed or Bluetooth lost mid-ride | The ride is marked interrupted and left out | Existing ride tests |
| Regen on a long descent, or at 100% | Part of the rider's share. A ride that gains charge is left out | Not separated |
| Wrong wheel or pulley setting | Reads as wear until GPS shows the distance is off and the rider accepts the fine adjustment, which corrects past rides on the same parts (iPhone) | Simulated; not separable on Android |
| Worn wheels | The same: 2 mm of wear on 85 mm wheels is about 2% | Not separated |
| Pack swapped, pack ID reported | Each pack has its own rides | `testAnotherPacksRidesDontCount` |
| Pack swapped, no ID | Followed as a change after three rides | `a newer pack with no pack ID is followed from its first ride` |
| SR swapped for XR | A different pack code, so different rides and a different new figure | The same |
| Dead cell group | Followed as a change | `a failed cell group is followed` |
| Sag and an early cut-off | Not seen. If the gauge is a share of a fixed figure, a worn pack stops early with charge showing and its rides read as healthy | Open, see below |
| Cold | Taken out on iPhone, wider range on Android | `testAColdWinterIsNotChargedToTheBattery` |
| Heat | Not corrected. It ages the pack, it doesn't cut range | None |
| Wind, hills, a heavy bag | One ride is outvoted. A rider who always rides hills gets a lower figure inside the same range | Simulated |
| Mode and speed | Each reading is compared with that mode | `Eco and Pro rides read the same pack` |
| A long gap in riding | The range widens by 3% a year | `after a year off the band is wider` |
| Bought used | Nothing differs: health never depends on the board's first rides | By design |
| Imported or old rides without a mode | Left out | Existing range tests |
| Clock changes | Rides dated after today are left out | `rides dated after today are left out` |
| Unknown board, or a second-generation board whose pack never reported | No estimate | `testHealthNeedsAModelAndAPack` |
| Range above the rating | 100%, never more | `a rider who matches the rated range reads 100%, never more` |
| Too few rides | No number, and one line saying how many more are needed | `two rides are too few` |
| A heavy or light rider | Reads low or high until they give their weight, which is optional | `the same rides with the weight set read the pack as it is` |
| A weight nobody could have | Outside 30 to 180 kg it counts as not given | `a weight of 181 kg is outside 30 to 180 and is ignored` |

### Simulated riders

The formula was tuned and checked on simulated riders, because no real fleet data exists. The simulator is physics and never sees Boosted's formula. Scripts stay out of the repository.

Assumptions, ours unless linked above: riders of 50 to 120 kg with 1 to 4 kg of gear; rolling resistance 0.0155 (spread 22%); drag area 0.60 m² scaled with size; drive efficiency 0.80 falling 0.015 a mode; 2.5 stops a mile (spread 60%); 6 m of climb a mile (spread 80%); 30% of braking energy returned; cruising at 72% of the mode's top speed; the cell makers' cold tables, of which a pack on a board feels 35 to 90%; a gauge rounded to 1% and slightly bent; odometer off by 2%; true health 40 to 100%, falling 1 to 6% a year; all six models, both packs, every mode, stock and eight other wheel and pulley sets; one ride in ten odd.

Tuned on 2,000 riders, reported on different ones. Errors are in health points, where 100 is a new pack.

| After 20 rides | Bias | Typical error | 9 in 10 within | Truth inside the range |
| --- | --- | --- | --- | --- |
| Miles seen ÷ rated miles | −21.0 | 22.6 | 44.0 | no range |
| Median ride against a new pack, mode, wheels and cold corrected | −12.1 | 15.0 | 32.1 | 10% |
| The same with the rider's share and a fixed range | −1.3 | 11.3 | 27.0 | 78% |
| **Coastal** | −1.0 | 11.5 | 27.3 | 78% |
| Coastal with the rider's weight | −0.5 | 9.2 | 24.5 | 78% |
| Coastal with a pack capacity reading good to 4% | 0.0 | 1.8 | 4.7 | 96% |

| Harder sets, after 60 rides | Third row above | Coastal |
| --- | --- | --- |
| One ride in four odd | 11.0, 78% inside | 11.3, 76% inside |
| A cell group fails part way | 11.2, biased +11.9, 67% inside | 7.9, biased +1.6, 78% inside |
| Pack swapped with no pack ID | 12.9, 72% inside | 10.6, 78% inside |
| Wheels changed, setting not | 11.7, 73% inside | 14.9, 59% inside |
| Two years of riding | 10.2, 79% inside | 10.7, 79% inside |
| Riders unlike the tuning set: heavier, faster, hillier, colder | 14.9, biased −13.9, 63% inside | 14.6, biased −13.5, 65% inside |
| The same riders, weight given | | 12.2, biased −10.3, 66% inside |

What this says:

- The plain ratio reads 21 points low, because nobody gets the rated range.
- More rides barely help. The answer after 5 rides is as good as after 60: what is missing is the rider, not more riding.
- Coastal's extra over the simple third row is following a sudden change. On steady packs they tie, so a weighted median was kept and a heavier fit dropped.
- Following a change costs accuracy when the change is a wheel swap nobody entered. GPS catches that on iPhone.
- Riders unlike the assumed ones read low, and the range holds them only two times in three. Their weight takes back a quarter of that bias. Pace, hills and cold are the rest, and nothing Coastal has measures those well.
- An estimate appears after 3 readings and 40% of charge: none after one ride, nearly all after five.

### What can't be told apart

A worn pack and a heavy, fast or hilly rider. Both use more percent per mile, and nothing Coastal receives separates them. That is why a pack reading 76% shows as "likely 53 to 100%". The change over time is far better known than the level: the same rider on the same roads is their own yardstick. A few rides still scatter, so the page states a change only when a straight line through the readings rises or falls by more than chance would 19 times in 20, or a lasting step was found.

One thing narrows it now, one was tried and left out, and one waits for a real board:

- **The rider's weight**, built and optional: one row on the Battery health page, "Not set" until the rider gives it, never asked for. Typical error falls from 11.5 to 9.2 points and the range is about a tenth narrower. Clothes and a bag are inside the constants, which were fitted on body weight. It is saved on the phone and kept out of logs, diagnostics and exports. On iPhone it is in the phone's backup like other settings, and Plan uses it for hills (88 kg in all when not set).
- **Climb from GPS**, left out. Taking each ride's measured climb out of its reading moved the typical error from 11.7 to 11.7 points without the rider's weight and 9.4 to 9.3 with it, with altitude a quarter off and 1.5 m a mile of jitter. That is under the 1 point it would need.
- **A pack-side measurement.** A capacity reading known to fall with age would cut the error to about 2 points. So might the time a known charger takes per percent, which Coastal already sees while connected.

### What only a real board can settle

- Whether the capacity count falls as a pack ages, on two packs of different age at several charge levels. Until then health ignores it.
- What percent is a share of. If it is a fixed figure, a worn pack cuts out early with charge left, and health should be read from the lowest percent a pack reaches instead.
- Whether 12 or 14 miles is right for an extended pack on a second-generation board or a Mini S. Coastal uses Boosted's 12 and widens the range.
- The cold curve, and how far riders really differ. Both set the width of the range.
