# Roadmap

What Coastal does, what comes next and how each step is judged. Update it in the same change as the work.

Status: ✅ done · 🔨 being built · ⏳ next · 💤 later · 🔒 needs a real board or a decision first

## What Coastal is

A companion for Boosted boards: charge, speed, miles left, rides, and trips that mix skating, walking and transit. It works without an account, keeps rides on the phone, has no ads and costs nothing. Planning a trip on iPhone uses Apple Maps and the National Weather Service. iPhone and Android are native apps that share data and test cases, not code.

## Foundation

| | Step | Done when |
| --- | --- | --- |
| ✅ | One public repo for both apps, with safety checks on every branch | Private details, keys and picture metadata are caught before a merge to `main` |
| ✅ | Design system for both apps | [DESIGN.md](DESIGN.md) |
| ✅ | iPhone and Watch builds and tests on GitHub's free Macs | Unit, screen and trip tests all pass on `main` |
| ✅ | Android builds, tests and a debug APK on GitHub | Every pull request, and every push to `main`, that changes Android or shared data produces one. Other branches are built by hand |
| ✅ | New York schedules rebuilt and hosted daily on GitHub Pages | The app picks up a new schedule without an app update |
| ✅ | Replay the iPhone radio in CI | A failed scenario fails the workflow, including an unexpected write |
| ✅ | Shared test cases | Both apps give the same distance, range and mode for the same board |
| ✅ | Range before the first ride | It shows the careful end of the estimate, counts a worn pack as worn, and follows the cold on iPhone. Both apps give the same numbers for all six models and both packs. What a real pack reports as its capacity is still unconfirmed |
| ✅ | Battery health, estimated from rides | How much of a new pack's range is left, with an honest range, on both apps from one shared set of cases. The range stays wide because a worn pack and a heavy rider look the same: [BATTERY.md](BATTERY.md). A rider can give their weight to narrow it, which also sharpens Plan's hills on iPhone. Simulated only, no real board yet. Every board Boosted made is in [BOARDS.md](BOARDS.md) |

## Phase 1: Boards, setups and looks

iPhone identifies advertised first-generation boards and the Rev without offering a connection. The Remote guide scans separately for 15 seconds and uses only the advertised pairing flag. Confirm the flag, light guide and mode timing with real remotes. Coastal Check uses the reported Beginner and Expert slots on two-mode boards.

The first connection shows what the controller reports. Missing mode slots are compared with stock. Battery details and Board link to the [Dual+ battery recall](https://www.cpsc.gov/Recalls/2017/Boosted-Recalls-Electric-Skateboards) for standard and unidentified packs. A V2 pack with no usable capacity or pack reading has no energy estimate. The Remote guide totals recorded time since the last charge the rider logged.

Board warns before a ride when fresh readings show at least 95% and the charger is unplugged. Coastal chose the early threshold. Boosted’s [Mini manual](https://www.funshop.at/anleitungen/boosted/boosted_mini_x_user_manual_english_german_french_spanish_funshop_vienna.pdf#page=3) warns of lost braking on a full battery.

Speed and trip distance use the same wheel scale, including model overrides. The speed scale is inferred and needs a GPS ride on a Plus or Stealth.

For riders with one board or five. Nothing comes preset: riders make their own setups.

| | Step | Done when |
| --- | --- | --- |
| ✅ | Fix saved boards taking another board's model or wheels | Switching boards mid-connection never changes the saved one, with a test that failed first |
| ✅ | A profile for each board: name, look, setup, calibration, reserve | A second board inherits nothing from the first |
| ✅ | Riders with a swapped controller say which board they ride | A board from an earlier version is checked once before Coastal connects, and a first connection offers the choice. What the controller reports is still kept |
| ✅ | Wheel and pulley setups that riders name, reuse, edit and delete | Rides keep the setup they were ridden on, even after it's deleted |
| ✅ | Looks: stock, the special Orange camo for Minis, or the rider's own photo | Each choice has its picture. The preview shows the rider's wheels, color and pulley |
| ✅ | Protect the garage at first unlock | An early launch waits for pairing, settings and history before saving or connecting |
| ✅ | Import a portable iPhone backup | A rider reviews new boards, setups, rides and trips before anything is added, one import at a time. [Version 1 schema](../shared/vectors/backup.schema.json) and [example](../shared/vectors/backup.json) |
| 🔨 | Recognize a board on a new iPhone | Only rider confirmation moves a profile and its rides. New controls stay locked |
| ✅ | Keep recovery copies for 30 days | The next garage opening after expiry removes only the set-aside copies. Ride history stays in the phone backup |
| ✅ | Open older iPhone files | The version 1 fixtures open and a damaged board or setup leaves the others intact |
| ✅ | Rides in their own file | Changing a setting never rewrites ride history |
| ✅ | Cleaner Board, Your board and Garage screens | Reviewed on the smallest phone and at the largest text |
| ✅ | iPhone riders can hide and reorder nine Board details and choose from four accents | The default is today's screen. Charge, warnings, Start and Finish can't be hidden |
| ✅ | Warn about braking downhill on a full battery, on both apps | Shown at 95% and above, from one shared set of cases |
| ⏳ | More finishes, chosen by riders | A finish is a picture and one entry, not new code |

## Phase 2: Plan from anywhere

| | Step | Done when |
| --- | --- | --- |
| ✅ | From and To in either order, swap, and no location needed | A rider who refuses location can still plan |
| ✅ | Home, Work and any place a rider names | Saved from an address, a recent place, the map or the rider's location, and one tap away in Plan. In exports and imports, and deleted on their own or with everything. iPhone only, because Android has no Plan |
| ✅ | Location trouble never hides a good plan or hangs | Every request ends within 12 seconds |
| ✅ | Regions as data | A rider in Denver or Berlin sees nothing about New York |
| 🔨 | Plan as a list of ways | Several ways by train and bus show with their next departures, even when skating is quicker, and Start goes straight into directions. Checked by a rider on a phone |
| 🔨 | Trip search judged on fixed trips | 46 real trips, checked against a plain search that knows no shortcuts: no street leg across a river, no going back past a stop, slower lines only where there are fewer than four, late trains counted in the search. Run Checks with `trips=linux` |
| 🔨 | Leave at and Arrive by | One button above the list sets either. Far-off trips go by the timetable and say so. Checked by a rider on a real trip |
| ✅ | One request a minute for live times, through the relay | Riders on one line share one request, inside the free allowance. Trains, alerts and buses are live. Each address has its own limit for buses |
| ⏳ | Bundle fresh New York schedules | Buses covered past January 2, 2027. The MTA hadn't published them on December 23; the daily refresh picks them up |
| ✅ | San Francisco Bay Area train schedules | Added as data plus one region entry |
| 🔨 | Live BART times | The relay answers and test builds use it. Checked on a real trip |
| 🔒 | Muni | The agency's data license is reviewed and accepted first |
| 🔨 | Turn by turn on a full-screen map | The turn, street and distance read at a glance, and at a stop the time to board leads. Checked by a rider on a phone |
| 🔨 | Spoken directions and Watch guidance | Turns are timed by speed, said early, on approach and at the corner, and expire on the phone and wrist when the rider passes the turn or loses position. Made-up rides are replayed in the tests; real streets between tall buildings still need checking |

The trip planner that exists today stays. Swapping it out would cost months and gain riders nothing.

## Phase 3: Android

| | Step | Done when |
| --- | --- | --- |
| ✅ | Board, setups, looks, rides and demo, reading only | Installs from an APK, and its numbers match the iPhone's |
| 🔨 | Connecting is drawn around the board, and a ride shows its speed as large as the screen allows | Checked with a real board and phone, and with TalkBack |
| 🔨 | Signed releases | A new APK installs over the old one and keeps rides. The signing key is never in a job that runs Gradle |
| 🔒 | First connections to real boards | Tested on Android 8 to 11 and 12 or later, on phones from two makers |
| 💤 | Plan, with open maps and no billing key | |
| 💤 | Widget | |

## Phase 4: Ready for other people

| | Step | Done when |
| --- | --- | --- |
| ✅ | First run: what Coastal does, age check, riding risks, terms | Agreement is recorded by document version; declining still leaves privacy, export and help |
| 🔒 | A lawyer reads the terms, Risk Agreement and privacy documents | The latest are version 1.1, but no lawyer has reviewed them |
| ✅ | A tour for new riders and How Coastal works | Five short screens after agreeing, and a drawn page each for miles left, battery health, the pavement score, the recommended way, and speed. The bars in Plan's details have names and open the matching page. iPhone first; Android later |
| ✅ | A place to show support | One card after a third ride, closed for good with one tap, and links in Garage. Never a notification |
| ✅ | A way to reach the publisher that shows no email address | Both apps link to a profile given at build time. A release build without one fails |
| ✅ | Privacy screen: permissions, export, delete rides and places | Matches what the app really does |
| 🔨 | Our own transit marks | No route bullets that need permission |
| ✅ | Board art with settled rights | Every board picture is our own render, made by the scripts in [tools/art](../tools/art/README.md) |
| 🔨 | Accessibility pass on both apps | Automated tests finish every main task by spoken name. A person still has to try VoiceOver and TalkBack on real phones |
| ✅ | Every Watch screen looked at | Smallest and largest Watch, large text, dimmed, disconnected |
| 🔨 | Watch pages drawn for a glance | A large arrow, a map page, the stop to get off at, and a dashboard with one leading number. Looked at in the simulator. Taps, sunlight, Always On and tinted watch faces still need a real wrist |
| ✅ | Web pages for help and the legal documents | Built from the same files as the apps, and off until the first public release |
| ✅ | Store listing, review notes and pictures | Drafts in [store](store/listing.md), pictures from a workflow |
| 🔒 | App Store and Play | The release checklist below. Test builds go only to the maintainer for now |

## Phase 5: Controls

The iPhone list of physically tested controls is empty. Ride mode and lights are read-only on real boards. Each entry needs a named physical test of the exact reported model, ESC firmware and field, then independent review. The labelled demo still works. 🔒

Every change also needs a matching identity on a later link, fresh readings, a parked board that isn't charging and a rider's request. Confirm every mode, startup, brightness and pattern change. The Beams power switch remembers its first confirmation per board.

For a local physical test only, add `COASTAL_BOARD_TEST` to the iPhone app's Debug compilation conditions in Xcode and verify “Test build” on screen. All other checks still apply.

A first connection to any untested board only reads. Riders can choose to share a report of what the board answered, with serial numbers removed, so support grows from evidence.

## Left out on purpose

- **Accounts and sync, for now.** Nothing here needs one. The iPhone app exports a file and can import it on a new phone. Android can export its data but can't import it yet.
- **Firebase, analytics, ads and paid services.**
- **A blank canvas for Board.** Riders can arrange optional cards. Charge, connection, notices and ride controls have fixed places.
- **Presets for popular wheels.** Riders know their parts. Sharing a setup by link can come later.

## Known limits

- The MTA often posts a new bus schedule about a week before it starts. The daily job joins the old and new files so there's no gap, and warns when fewer than seven days are left.
- GitHub pauses daily jobs after 60 days without a commit. Start Schedules by hand if that happens.
- GitHub runs at most five Mac jobs at once, so the iPhone tests build once and share it.

## Before any release

- Both workflows pass on the release commit.
- Pairing, a dropped link, a failed connection and recovery were tried on a real board. The notes name the board and firmware.
- An upgrade keeps boards, setups and rides.
- Offline, an expired schedule and a relay that's down all leave a usable app.
- Someone who didn't write it reviewed Bluetooth, ride data, location and deletion.
- Privacy answers, credits and terms match the app.
