# Working on Coastal

Coastal is a companion app for Boosted skateboards: iPhone and Apple Watch in `ios/`, Android in `android/`. It is for every rider. Never build in one person's board, wheels, city or habits.

This repository is public. Anything committed can be read by anyone, forever.

## Where things are

| Path | What |
| --- | --- |
| `ios/` | Swift apps. The Xcode project is generated: `cd ios && xcodegen generate`. |
| `android/` | Kotlin and Jetpack Compose app. |
| `shared/` | Data both apps read: timetables, street data, test fixtures and test vectors. |
| `tools/` | Python that builds the shared data, and `tools/ci`. |
| `server/relay` | The optional worker for live transit times. |
| `docs/ROADMAP.md` | What is done, what is next and why. Update it in the same change. |
| `docs/DESIGN.md` | Colors, type, spacing and component rules for both apps. Read it before any screen work. |

## Rules that never bend

1. **The board comes first.** A first connection only reads. A write needs a confirmed board identity, fresh readings, a parked board that isn't charging and a rider who asked for it. A gap in readings, a changed identity or a reconnection never allows a write. Only the fields in `Field.settable` can ever be written. Enable a control for riders only after a named physical test of that exact reported model, ESC firmware and field, followed by independent review.
2. **Nothing private in the repository.** No signing files, team IDs, keys, email addresses, home paths, serial numbers, recorded routes or picture metadata. Run `python3 tools/ci/public_check.py` before you commit. `--strip` cleans pictures.
3. **Nothing that can send a bill.** No paid service, no key with billing behind it, no ads and no tracking.
4. **Say only what was tested.** A simulator or a fake radio doesn't prove a real board works. Name the board and firmware when one was used.
5. **Both apps agree.** Distances, range, mode names and board facts must match. Shared cases live in `shared/vectors`, and both test suites read them.

## How much to test

Builds and tests run on GitHub, not on the maintainer's Mac.

| Change | Run |
| --- | --- |
| Words, docs, colors, spacing | Look at the screen. No test suite. |
| One function, screen or bug | The tests for that file, once. |
| A feature | The affected app's workflow, once, when it's finished. |
| Bluetooth writes, rides data, location, deletion | The above, plus a review by someone who didn't write it. |

- A bug fix comes with a test that failed before it.
- Let a failing run finish. Fix everything it found together, then rerun only what failed.
- Don't rerun passing tests, benchmark or compare old with new unless the task asks for it.
- Do what was asked. List other problems at the end and leave them alone.

## Before people see it

A new or changed screen gets one critique from someone who didn't make it, looking at real screenshots: smallest phone, largest text, long names, no data, and disconnected. CI saves screenshots with every run. Fix what a rider would notice, look once more, then stop. Two rounds at most.

## Style

- Match the code around you. Small focused files, plain names, comments that explain why.
- Screens speak to riders in short, plain sentences. Name the thing and what to do next. No jargon, no exclamation marks.
- Commits: `<type>: <description>`, with type one of feat, fix, refactor, docs, test, chore, perf or ci. Stage files by name.
