# Coastal design

One product on two platforms. Colors, type scale, spacing, wording and screen structure match. Controls, navigation and gestures follow each platform: a tab bar with SF Symbols and sheets on iPhone, a navigation bar with Material symbols and predictive back on Android.

## What it should feel like

A well-made instrument for your own board. The board is the hero. One number leads each screen, and everything else steps back. If a screen could belong to any scooter app, it isn't done.

- **The rider's board is always recognizable.** Their look, their name, their setup.
- **Glance first.** The answer reads at arm's length, in sunlight, in under two seconds.
- **Quiet until needed.** Color means something. Decoration doesn't earn a place.
- **Honest.** An estimate looks like an estimate. Unknown is said plainly, never shown as zero.

## Color

Dark only for now. Always use a token, never a raw color, so a light theme can follow.

| Token | Value | Use |
| --- | --- | --- |
| `road` | `#0C0D0F` | Screen background |
| `surface` | `#1B1C1E` | Cards |
| `raised` | `#26282B` | A card's control, a selected row, a pressed state |
| `line` | white 8% | Hairlines and card edges |
| `ink` | `#FFFFFF` | Main text and numbers |
| `quiet` | `#B3B3B3` | Labels and secondary text |
| `ember` | `#FF671D` | The one main action, the selected item, the rider's own route |
| `onEmber` | `#000000` | Text on ember |
| `charge` | `#00C7BE` | Battery and "you'll make it" |
| `caution` | `#FFD60A` | Needs attention, still usable |
| `stop` | `#FF453A` | Destructive or unsafe |
| `stopText` | `#FF5A50` | Destructive words on Android, 4.5:1 on every surface there |

One ember action per screen. Text needs 4.5:1 against what is behind it, large numbers 3:1. Never tell states apart by color alone.

## Type

The system font on each platform. Numbers use the rounded design on iPhone and tabular figures on both.

| Role | Size / weight | Use |
| --- | --- | --- |
| Lead | 62 bold rounded | The one number |
| Title | 28 bold rounded | Board name, destination |
| Heading | 17 semibold | Card titles, buttons |
| Body | 17 regular | Sentences |
| Label | 13 medium, `quiet` | What a number is |

Everything scales with the rider's text size. At accessibility sizes, side by side becomes stacked and page titles get a solid back (`solidTitle()`). Nothing is cut off.

## Space and shape

Steps of 4: 4, 8, 12, 16, 20, 24, 32. Screen edge 20. Card padding 16, radius 22. Buttons radius 18, height 56. Touch targets at least 44 pt / 48 dp. Main actions sit in the lower third, in reach of a thumb.

## Motion

Short and physical: 0.25 to 0.35 s, eased or a soft spring. Things move from where they were. The board flips, a setup slides into place, the charge bar fills once when readings arrive. With Reduce Motion on, use a cross-fade. Only two things loop, and only while the rider waits or copies them: the rings while Coastal looks for a board, and the drawn button presses. With Reduce Motion on, both stand still.

## Words

- Say what it is and what to do. "Park the board to change modes."
- Name buttons after the result: "Start ride", "Save setup".
- One idea per sentence. No exclamation marks, no "please", no "successfully".
- Numbers carry their unit. Miles or kilometers follow the phone's region until the rider picks.

## Screens

**Board.** Name and connection at the top. The board, large, with the active setup under it. Charge and miles left with one bar and a mark at the reserve. Ride mode and Beams. One line for trip and odometer. Start ride at the bottom, never covering anything.

**Your board.** A live preview stays pinned while the rider changes things under it.
- *Look:* stock art for the model, a finish that has art for that board shape, or their own photo.
- *Wheels and pulley:* Stock first, then the setups they made. Coastal ships none. A setup has a name, wheel size, pulley teeth and a wheel color. Nothing applies until Save.

**Rides.** The latest ride leads. Each ride's map comes before its numbers.

**Plan.** From and To are always there and always editable. Works with no board and no location permission.
- *The answer is a list.* Every way there is one row: the way in icons, when it leaves with the next departures, minutes and arrival. Several by train and bus always show, even when skating is quicker. Live and scheduled are said in words. The recommended way is first and the rest run in order of arrival. Only the chosen row has a background, and its steps and details open inside it. The recommended row says why, in one line.
- *Saved places* come before recent ones in the search, Home and Work first. With no destination yet they are also one row of buttons under "Where are you going?".
- *Every bar has a name* above it and its key right under it. The info button beside the name opens the page that explains it.
- *When* is one button above the list: Leave now, Leave at or Arrive by. To be there by a time, each row says when to leave, and the way that leaves last comes first. A trip for later has no Start, only a way back to now.
- *Nothing is said twice.* A departure time is in its row, not again in the steps. A time zone is named once above the list, and only when the phone's differs.
- *Steps* open in place, one tap from the chosen row. Battery, ride modes, hills, streets and weather wait under one button.
- *The map* shows one route at a time: orange to skate, white to ride, thin grey to walk, with every station named beside its dot. Another street route is a grey line that a tap chooses. Street colors show only before there is a route.
- *Start directions* is pinned under the list and goes straight into turn by turn. Another maps app is a small button beside it.
- *Apple's transit* is a link after Coastal's own ways. Apple gives apps a time but no steps.
- *The local rule* is one line of small print by Start that never leaves the screen. A tap shows all of it. At the largest text sizes it stays there and stops growing, so it can't cover the routes.

**Trip.** One glance while standing on a street. One orange thing at a time: the route on the map, the button everywhere else.
- *On a street* the map fills the screen, heading up and seen from straight above, with the rider low on it. It is never tilted: Apple’s buildings would stand in front of the route. It comes closer as a turn nears. The part done fades, later legs are thin and grey, and stops have their names. Recenter shows only after the rider moves the map. With Reduce Motion the map doesn't glide.
- *The turn* is a solid card: a big arrow, the distance, the street. "Then" and a second arrow show when two turns are close. The arrow never goes against a turn the words name.
- *The bar* has minutes and distance left, the arrival, the next train or bus, End and the step's button. It pulls up to every step, the other ways and where the times come from.
- *At a stop*, the time to board leads. *Aboard*, the stop to get off at leads, then what's left.
- *The line of stops* fills the space under both, in white, never orange. It starts at the stop to board at, or the last one known to have passed, and ends at the one to get off at. Rides of more than six stops count the middle. The largest text sizes leave it out.
- *The end* is centered: the map's flag, large, the place, and how long it took.
- The Lock Screen and Dynamic Island show the same arrow and distance.

**Garage.** Boards first, then riding, devices, units and alerts, and help last.

**How Coastal works.** One topic to a page: the answer in a sentence, one drawing, then up to six things that move the number, each a symbol, a name and a line. A made-up number is marked "Example". The tour uses the same drawings, one idea to a screen, and can always be skipped.

**Connecting.** One title, one line and one orange button. The line says what to press. A list of boards replaces the big picture, because each board has its own. "Board not found" also offers How to pair.

**Battery health.** One tap below Battery & range on iPhone. On Android a row on Board, right under the charge, opens a sheet.
- *The number* leads, with "≈", and its range is as plain to see under it: "Likely 53 to 100%". Before enough rides there is no number and no bar, only what is needed: "4 more rides".
- *From new to now* is one stepped bar: a new pack's miles, then the rider's wheels, typical riding, the battery, and the cold lately. Each row's bar is the miles left after it, and the faint part is what it took. Only the battery's bar is `charge`.
- *One sentence* sits under the bar. It says why the range is wide until a row is tapped, then says what that row is. VoiceOver and TalkBack hear the same sentence as the row's hint.
- *The trend* is a line of health over time with its change in words, or "No clear change" while the rides' own scatter could explain it. iPhone only.
- *Your weight* is the last row and optional: "Not set" until the rider steps it, in kg or lb by the units setting, with "Clear weight" once set. Coastal never asks for it.
- Never a safety claim, never above 100%, and no main action.

## Apple Watch

A rider sees it for half a second on a shaking wrist. White on black, one thing leads each page, and nothing needs a tap to be seen.

Sizes follow the display: 162 points wide on 40 mm. The number that leads is 46 bold rounded with its unit at 22. A street or stop is `title3` semibold, a label is `footnote` medium in `quiet`. Words are in normal case. The rider's accent is on one thing at a time.

- **Next turn.** An arrow as large as the page allows, the distance, a bar that fills over the last stretch, the street. For the turn itself the page fills with the accent. A small "Then" arrow shows when another turn follows closely. Every arrow comes from `TurnArrow`, never from SF Symbols.
- **Map.** One turn of the crown below, heading up, with the turn beside the clock. The other pages keep the next turn there too.
- **Train or bus.** Waiting: minutes to departure lead, with Live or Scheduled in words. Aboard: the stop to get off at leads, with the stops left. "Get off next stop" fills the page with the accent.
- **Anything else on a trip** is one symbol and a few words: arrived, off route, turns paused.
- **Speed.** The dial, the number, and the charge with one more reading under it.
- **Dashboard.** Three readings the rider picks. The first leads, and all the numbers line up on the right. Symbols are quiet. A low battery is red and nearly empty. On a charger the charge leads and range takes the place of speed. The phone's preview draws the same view, `WatchReadout`.
- **Old readings** are grey, never a speed, with their age beside the clock. The age is the Refresh button.
- **Always On** keeps the layout and drops color to grey. No page fills with color there, and the map gives way to the turn.
- **Taps** differ for get ready, turn now, get off next stop and arrived. Each comes once. They can come late or not at all, so the page never depends on one.

Look at every page on 40 mm, on 40 mm with large text, and on 49 mm. The Store pictures workflow with `what=watch` takes them all.

## Before a screen is done

Look at real screenshots of: smallest phone, largest text, a 32-character board name, no data yet, disconnected, and mid-ride.
