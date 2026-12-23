# Coastal

A companion app for Boosted skateboards, for riders who lost the original one. For iPhone, Apple Watch and Android.

**In development.** There is no store release yet. The [roadmap](docs/ROADMAP.md) says what works and what is next.

Coastal connects to the board over Bluetooth, recognizes the model, and shows charge, speed, distance and a range estimate. It records rides on your phone. The iPhone app also learns from how you ride and plans trips that mix skating, walking and transit. There is no account, no ads and no tracking. To plan a trip, the iPhone app sends your searches and trip points to Apple Maps and a rounded location to the National Weather Service. The Android app has no internet access.

An earlier version was ridden on one Mini X. The current version hasn't been confirmed on a real board yet. The Dual, Dual+, Plus, Stealth and Mini S are set up from Boosted's published specs and still need riders to confirm them.

Coastal is an independent project. It isn't made or endorsed by Boosted.

## Build it

**iPhone and Watch.** You need a Mac with Xcode 26 and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
cd ios
xcodegen generate
open Coastal.xcodeproj
```

Run the **Coastal** scheme on a simulator and tap **Try the demo**. To put it on your own phone, replace `org.example.coastal` with an identifier you own and pick your team.

## Android

Coastal 0.1.0 runs on Android 8.0 and later. Download **coastal-debug** from a passing
[Android workflow](https://github.com/cryptoxinu/coastal-app-store/actions/workflows/android.yml),
unzip it and open the APK on your phone. These are temporary development builds. Each clean runner
uses a new debug key, so installing another build may require uninstalling the old one and losing its local data.

Choose **Try the demo** to explore without Bluetooth. For a real board, choose **Connect a board**,
review the agreement and follow the pairing steps. Android reads the board. It cannot change modes,
lights or other settings. The first connection polls. Later connections can subscribe to charge
and odometer readings after checking the saved controller identity.
Real-board compatibility still needs rider testing.

Boards, wheel setups, photos and rides stay on your phone. Routes are off until you enable them in
Garage. Share a GPX file from a ride to send its location history to an app you choose. Demo rides
stop when you leave Coastal. Android has no trip planner or network permission.

To build from source with JDK 25 and Android SDK 37.1, run the following from the repository root.

```bash
cd android
./gradlew :core:test :board:testDebugUnitTest :app:testDebugUnitTest lintDebug assembleDebug assembleRelease
```

The APK is in `app/build/outputs/apk/debug/`. Roborazzi captures are in `app/build/outputs/roborazzi/`.

## Terms

You can read, build and test the source for yourself. Sharing builds or using it commercially needs permission: see the [terms](TERMS.md). Riding an electric skateboard is risky, estimates can be wrong, and the terms say what that means.
