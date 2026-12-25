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
