# App Store listing

A draft for later. This release goes only to TestFlight's internal group. Checked against Apple's pages in December 2026.

Fill in at the end: `<publisher>`, `<contact link>`, `<privacy policy link>`.

## Text

**Name** (24 of 30)

```text
Coastal: Board Companion
```

**Subtitle** (29 of 30)

```text
Battery, rides and trip plans
```

**Promotional text** (up to 170)

```text
See your board's charge and estimated range, record your rides, and plan trips that mix skating, walking and transit. Try the demo without a board.
```

**Description** (up to 4,000)

```text
Coastal is a companion app for Boosted boards. It is independent, and is not made or endorsed by Boosted.

YOUR BOARD
See charge, speed, mileage and an estimate of how far you can still ride. Set your wheels and pulley so distance and speed fit your setup.

YOUR RIDES
Record time, distance, top speed and battery use. Save the route if you want a map of it.

YOUR TRIPS
Plan a trip that mixes skating, walking and transit, then follow it turn by turn. Timetables cover New York City subways and buses, and BART in the San Francisco Bay Area. Elsewhere, plan by board or on foot.

APPLE WATCH
See speed, charge and range on your wrist, follow the next turn, and save a ride as a workout if you choose.

PRIVATE
No account, no ads and no tracking. Your rides stay on your iPhone unless you share them.

NO BOARD NEARBY?
Tap Try the demo to look around with a sample board.

GOOD TO KNOW
Coastal reads your board. It does not change ride modes, lights or other board settings in this version.
Range, battery, speed and routes are estimates and can be wrong. Trust what you see and feel.
Electric skateboards are restricted or banned in many places, including New York City. Check the rules where you ride, and wear a helmet.
For riders 18 and older.
```

**Keywords** (up to 100 bytes)

```text
skateboard,longboard,electric,eskate,range,speedometer,odometer,skate,commute,transit,gps,tracker
```

**What's New:** not shown for a first version.

**Copyright:** `2026 <publisher>`. Apple adds the symbol. Use the year of release.

**Links:** Support URL `<contact link>`, Privacy Policy URL `<privacy policy link>`. No marketing link.

## Settings

| Field | Answer |
| --- | --- |
| Category | Navigation, then Sports |
| Price | Free, nothing to buy |
| Availability | United States only |
| Accounts | None, so no sign-in details and no account deletion |
| Content rights | Yes, it uses third-party content. Sources and terms are in `shared/legal/notices.md` |
| Export compliance | No non-exempt encryption. `ITSAppUsesNonExemptEncryption` is false in `ios/project.yml`. The app uses Apple's own HTTPS, plus SHA-256 to check downloaded files |

**Why only the US.** Weather, timetables, street rules and the legal texts are American. Selling in the EU also means showing a trader's address, phone and email. App Store Connect asks for a trader status even if the app isn't sold there.

## Age rating

Answer **No** or **None** to violence, sexual content, profanity, drugs, gambling, contests, loot boxes, horror, advertising, user-generated content, messaging and unrestricted web access.

| Question | Answer | Why |
| --- | --- | --- |
| Medical or treatment information | None | Heart rate is shown, never interpreted |
| Health or wellness topics | No | It gives no self-care, diet or exercise advice. Heart rate and workouts are only shown and saved |
| Age assurance | Yes | `AgeCheck.swift` asks Apple's age range service where the law requires it |
| Parental controls | No | There are none |

Then raise the result to **18+** by hand. The terms require it.

## App Privacy

Apple counts data as collected when it leaves the device and is kept longer than the request needs. Data handled by Apple's own frameworks isn't ours to declare.

**Declare one type: Coarse Location.** App Functionality, not linked to the person, not used for tracking. This matches `ios/Coastal/PrivacyInfo.xcprivacy`.

| Data | Answer | Proof |
| --- | --- | --- |
| Location for weather | Coarse Location | `PlanWeather.swift`, `hours(at:around:)` rounds to two decimals. We can't say how long the weather service keeps it, so we declare it |
| Location for maps and directions | Not declared | `FrozenRoute.swift` and `PlanModel.swift` use Apple's MapKit |
| Directions opened in Google Maps | Not declared | `DirectionsHandoff.swift`. The rider chooses to open another app |
| Timetable downloads | Not declared | `TimetableStore.swift` asks for a region's file. No location or ID is sent |
| Live transit times | Not declared | `RelayTransit` in `PlanLive.swift` sends lines and stop numbers. Off when `CoastalTransitRelay` is empty |
| Rides, routes, board details | Not collected | Kept on the iPhone. Leaves only by the rider's export or backup |
| Heart rate, energy, workouts | Not collected | `RideWorkout.swift` on the Watch. Goes only to the rider's iPhone and Apple Health |
| Crash reports, usage, ads | Not collected | No analytics or ad code, and no outside packages in `ios/project.yml` |
| Crash reports and TestFlight feedback from Apple | Not declared | Apple collects them, and shares them with the publisher |

Before release, check that the relay and its host keep no logs that would change these answers.

## Accessibility labels

Voluntary for now. Declare one only when every main task can be finished with it.

Automated tests finish every main task by spoken name. A person still has to try each of these on a real phone.

- [ ] VoiceOver
- [ ] Voice Control
- [ ] Larger Text
- [ ] Dark Interface
- [ ] Differentiate Without Color Alone
- [ ] Sufficient Contrast
- [ ] Reduced Motion

Captions and Audio Descriptions don't apply. The app has no video.

## The name

"Coastal" alone is taken by a church app, and several banks and "Coastals" sit beside it in search. Names must be unique, so the listing needs the longer form. The icon label can stay "Coastal".

A US store search in December 2026 found no app using these. It was not a trademark search.

1. **Kickdeck**
2. **Shoredeck**
3. **Skatewise**

## What could get it rejected

| Risk | Rule | What we do |
| --- | --- | --- |
| The Support URL is a Reddit profile. Apple asks for a page that leads to real contact information | 1.5 | **Open, and the likeliest problem.** A public page showing `<publisher>` and a working way to write is safer |
| The privacy and health policies point to the app for the publisher's name | 5.1.1 | **Open.** The web copies need the name too |
| The reviewer has no board | 2.1 | Try the demo, the real-board video and `review-notes.md` |
| No confirmation on a real board for the current version | 2.1 | **Open.** Don't submit before that. The listing names no model as confirmed |
| Boosted's name or look | 4.1, 5.2.1 | The name appears only as a fact in the description, with the independence line. Never in the name, subtitle, keywords, icon or pictures |
| Transit, weather and street data | 5.2.2 | Sources are credited in the app. MTA data comes through our own copy. Keep each source's terms ready to show |
| Encouraging dangerous or illegal riding | 1.4.5 | Riders accept a safety text first. Plan shows local rules. No speed boasts in the listing |
| Background location, audio and Bluetooth | 2.5.4 | Each supports a ride or trip the rider started, as `review-notes.md` explains |
| Health data | 5.1.3 | Optional, never used for ads, never in iCloud. No invented workouts are saved |
| Pictures that don't match the app | 2.3.3 | Taken from the app by `store-shots.yml`. Take them again after any visible change |

## What a listing makes public

An individual Apple account shows the account holder's legal name as the seller. Google Play shows developer details too. Check what each store will show before submitting anything, and don't submit until the publisher is comfortable with it.

## Pictures

Run **Store pictures** in GitHub Actions. It makes six iPhone pictures at 1320 x 2868, with plain copies, and the Watch set at one accepted size. They use the demo board and public landmarks.

Apps built with the iOS 27.1 SDK or later also need iPhone Duo pictures from April 2027.
