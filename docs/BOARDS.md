# Every Boosted vehicle

What Boosted sold, what each was rated for, and where each number comes from. Coastal connects to six of them: Dual, Dual+, Plus, Stealth, Mini S and Mini X. The rest are here so the facts are in one place.

Sources are ranked: Boosted's own pages (archived), manuals, cell datasheets, named reviewers who measured, then teardowns and forums. A number with no source in its row is in the notes under the table. Read on December 24, 2026.

## Boards

| Board | Sold | Rated range | Pack | Top speed | Modes | Stock wheels | Power | Weight |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Single (1st gen) | 2015 to 2016 | Eco 8 mi, Expert 6 mi | Fixed, 99 Wh | 18 mph | 2 | 75 mm | 1,000 W, one motor | 13.5 lb ⚠ |
| Dual (1st gen) | 2014 to 2016 | Eco 7 mi, Expert 6 mi | Fixed, 99 Wh | 20 mph | 2 | 75 mm | 1,500 W | about 15 lb |
| Dual+ (1st gen) | 2014 to 2016 | Eco 7 mi, Expert 6 mi, Pro 4.5 mi | Fixed, 99 Wh | 22 mph | 3 | 75 mm | 2,000 W | about 15 lb |
| Dual (2nd gen) | 2016 to 2018 | SR 6 to 7 mi, XR 12 mi | SR 99 Wh or XR 199 Wh | 20 mph | 3 | 80 mm | 1,500 W | 15.0 lb SR, 16.8 lb XR ⚠ |
| Dual+ (2nd gen) | 2016 to 2018 | SR 6 to 7 mi, XR 12 mi | SR 99 Wh or XR 199 Wh | 22 mph | 4 | 80 mm | 2,000 W | 15.0 lb SR, 16.8 lb XR ⚠ |
| Mini S | 2018 to 2020 | 7 mi | SR 99 Wh | 18 mph | 3 | 80 mm | 1,000 W | 15 lb |
| Mini X | 2018 to 2020 | 14 mi | XR 199 Wh | 20 mph | 3 | 80 mm | 1,000 W | 16.8 lb |
| Plus | 2018 to 2020 | 14 mi | XR 199 Wh | 22 mph | 4 | 85 mm | 2,000 W | 17 lb |
| Stealth | 2018 to 2020 | 14 mi | XR 199 Wh | 24 mph | 5 | 85 mm | 2,100 W | 17 lb |
| Rev (scooter) | 2019 to 2020 | 22 mi | 370 Wh ⚠ | 24 mph | 3 | 9 in × 3 in air tires | 1,500 W, two motors | 46 lb |

⚠ marks the least certain figures. See the notes. First-generation modes are the ones Boosted's FAQ gives a range for.

**Where these come from**

- **First generation.** Boosted's own FAQ, [archived February 2016](https://web.archive.org/web/20160224130748/http://boostedboards.com/faq/): the range for each mode, top speeds, "Battery 40Volt 99Wh LiFePO4", a 60 minute charge and "rated for over 2000 charge cycles. This is usually a 5 year lifespan". Power, the 75 mm Orangatang In Heat wheels and the dates are from [Wikipedia](https://en.wikipedia.org/wiki/Boosted_(company)), which cites no source for the wheels. "About 15 lb" for both Duals is from [Engadget, January 2015](https://www.engadget.com/2015-01-19-irl-a-closer-look-at-boosted-boards-dual-plus-electric-skateboard.html). The Single's 13.5 lb is from a retailer listing only. Wikipedia gives the Single 10 miles; Boosted's FAQ says 8, and that is the figure here.
- **Second generation.** Boosted's board page, [archived May 2017](https://web.archive.org/web/20170511052740/https://boostedboards.com/board/): "6-7 miles" on the standard battery, 12 miles on the extended one, 80 mm Orangatang Kegel wheels, 22 mph and four modes on the Dual+. The launch figures (7 and 12 miles, 20 and 22 mph) are in [TechCrunch, May 2016](https://techcrunch.com/2016/05/19/boosteds-v2-electric-skateboards-go-12-miles-with-swappable-batteries/). Wikipedia lists 14 miles for the XR versions and gives the weights without a source; Boosted's own page says 12 miles, and that is the figure here. Mode speeds of 11, 16, 20 and 22 mph are in the [Dual manual](https://www.manualslib.com/manual/3867833/Boosted-Dual.html?page=12).
- **Mini S, Mini X, Stealth.** Boosted's compare page, [archived March 2019](https://web.archive.org/web/20190314182702/https://boostedboards.com/compare/boards): range, battery energy, charge time (1 h 15 min SR, 1 h 45 min XR), weight, power and wheels. That page prints "100 Wh" for the Mini X beside a 5 lb battery and a 1 h 45 min charge, which are the XR's. It is a slip on the page: the Mini X shipped with the 199 Wh pack. The same page calls the swaps "SR battery (7 mile)" and "XR battery (12 -14 mile)".
- **Plus.** Boosted's Plus page, [archived June 2019](https://web.archive.org/web/20190601013140/https://boostedboards.com/vehicles/longboards/boosted-plus).
- **Rev.** Boosted's Rev page, [archived December 2019](https://web.archive.org/web/20191226234217/https://boostedboards.com/vehicles/scooters/boosted-rev): range, speed, weight, power, modes and tires. It gives no battery energy. 370 Wh at 43.2 V is what a parts seller's specification page and an [owner's rebuild notes](https://github.com/solaris007/rev-battery-pack) say. 43.2 V would be twelve cells in series. Not confirmed from Boosted.

## Gearing

| | Value | Source |
| --- | --- | --- |
| Wheel pulley, 2nd and 3rd generation | 56 teeth | A parts seller's listing and [foreverboosted.co](https://foreverboosted.co/faq), as cited in `BoardModel.swift`. Not from Boosted |
| Motor pulley | 17 teeth | Not found on the web. It fits Coastal's speed and distance scales to 0.13% |
| Wheel pulley and motor pulley, 1st generation | Unknown | |
| Belt drive ratio | "3x" | Boosted's 2017 page. 56 ÷ 17 is 3.29 |

## Packs

| Pack | Rated | Cells | Nominal | Full | Lowest | Source |
| --- | --- | --- | --- | --- | --- | --- |
| 1st gen, fixed | 99 Wh | 12 in series, lithium iron phosphate (LiFePO4) | 40 V | not found | not found | Boosted's FAQ |
| SR (B2SR), 2nd gen and Mini S | 99 Wh | 12 in series, LiFePO4. A123 26650 by forum report | 39.6 V | 43.2 V at the cell's 3.6 V | 24 V at the cell's 2.0 V. The pack's own cut-off is unknown | Below |
| XR (B2XR), 2nd gen, Mini X, Plus, Stealth | 199 Wh | 13 in series, 2 in parallel, LG INR18650HG2 (NMC) | 46.8 V | about 50.7 to 52 V by owner reports. 54.6 V at the cell's limit | 32.5 V at the cell's 2.5 V. The pack's own cut-off is unknown | Below |
| Rev | 370 Wh ⚠ | Unknown | 43.2 V ⚠ | Unknown | Unknown | Above |

- **SR chemistry and layout.** A captured message from an SR pack reads 39.885 V in total with cells between 3.317 and 3.328 V ([beambreak, SR Battery CAN Bus](https://github.com/rscullin/beambreak/blob/master/CAN%20Bus/SR%20Battery%20CAN%20Bus.md)). That is twelve cells at the resting voltage of LiFePO4. The cell maker is from a [builders' forum](https://electric-skateboard.builders/t/whats-inside-a-boosted-board-board-dismantled/668/87) only. The A123 ANR26650M1B is 3.3 V and 2.5 Ah at least ([datasheet](https://lithiumwerks.com/wp-content/uploads/2022/08/26650-Power-Cell-080322.pdf)), and 12 × 3.3 V × 2.5 Ah is 99 Wh.
- **XR cells.** [beambreak's XR notes](https://github.com/rscullin/beambreak/blob/master/Hardware/XR%20Battery.md) name the cell from Boosted's own safety sheet (the link there is dead) and the battery monitor chips. A [second teardown](https://github.com/lle/boostedBattery) agrees on 13S2P. The HG2 is 3.0 Ah, 3.6 V, 4.2 V full and 2.5 V empty ([datasheet](https://files.batteryjunction.com/frontend/files/lg-hg2-18650.pdf)).
- **Why 199 Wh and not more.** Twenty-six HG2 cells hold about 281 Wh between their own limits. Boosted rated the pack at 199 Wh, 71% of that. Owners who measured report charging stops near 3.9 to 4.0 V a cell ([one rebuild](https://github.com/marcobruzzonesorasio/Boosted-SORA-XRB-Emulator) keeps the same ceiling for braking room). A lower ceiling also slows ageing. Not confirmed by Boosted.
- **SR: 95 or 99 Wh.** Boosted printed 99 Wh, and the cells give 99 Wh. 95 Wh is 2.4 Ah × 39.6 V, from the capacity count the original app took as a new SR's (2,400,000) read as millionths of an amp hour. Nobody has confirmed that unit. Coastal shows 99 Wh for ride energy. Battery health is a ratio, so it doesn't depend on the choice.

## What the rated range assumes

- First generation, in Boosted's words: "These estimates are based on a 185 lb rider on flat pavement. Riding and accelerating slowly increases range, while hills and rough pavement decrease range."
- Later boards say "up to". The Rev page adds "Range varies based on terrain, speed, and weight."
- The original app's formula gives the rated figure in Eco at 170 lb: 7.0 mi on an SR. Each mode up takes about 1.1 mi off an SR and 2.2 mi off an XR. Its 7, 5.9 and 4.8 mi match the 2015 FAQ's 7, 6 and 4.5.

## Measured by reviewers

| Board | Measured | How | Rated | Source |
| --- | --- | --- | --- | --- |
| Dual+ (1st gen) | 5.2 to 5.8 mi | Neighborhood, mostly full throttle | Pro 4.5, Expert 6 | [Engadget](https://www.engadget.com/2015-01-19-irl-a-closer-look-at-boosted-boards-dual-plus-electric-skateboard.html) |
| Dual (1st gen) | 6 to 8 mi | City errands, fastest mode | Eco 7, Expert 6 | [TechCrunch](https://techcrunch.com/2016/04/11/review-boosted-board-dual-flourishes-in-the-streets-of-nyc) |
| Mini S | 7.1 mi | Level ground, economical speed, until it stopped | 7 | [TechGearLab](https://www.techgearlab.com/reviews/cool-gadgets/electric-skateboard/boosted-mini-s) |
| Mini X | 10.8 mi, slow after 10 | Parking lots, moderate speed | 14 | [TechGearLab](https://www.techgearlab.com/reviews/cool-gadgets/electric-skateboard/boosted-mini-x) |
| Plus | 14.5 mi | Flat lot, Eco | 14 | [TechGearLab](https://www.techgearlab.com/reviews/cool-gadgets/electric-skateboard/boosted-plus) |
| Rev | 16.5 mi | Flat, about 13 mph | 22 | [TechGearLab](https://www.techgearlab.com/reviews/cool-gadgets/scooter/boosted-rev) |

None of these state the rider's weight for the range run. TechGearLab's hill test used a 190 lb rider. On flat ground at an easy pace new boards met their rating. At a moderate pace the Mini X gave 77% of it.

## Gaps

- No measured range by rider weight was found. Owner forums could not be read from here.
- Stealth: no measured range from a named reviewer was found.
- First generation: pulley teeth, cell maker and pack voltages at full and empty.
- Rev: battery energy, cells and voltages from Boosted.
- Every pack: the voltage at which the board cuts power, and what the pack's capacity reading means. See [BATTERY.md](BATTERY.md).
