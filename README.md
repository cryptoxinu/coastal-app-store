# Coastal

A companion app for Boosted skateboards, for riders who lost the original one. iPhone and Apple Watch, with Android on the way.

**In development.** There is nothing to install yet. The [roadmap](docs/ROADMAP.md) says what works and what is next.

Coastal connects to the board over Bluetooth, recognizes the model, and shows charge, speed, distance and a range estimate that learns from how you ride. It records rides on your phone and plans trips that mix skating, walking and transit. There is no account, no ads and no tracking.

It has been ridden on a Mini X. The Dual, Dual+, Plus, Stealth and Mini S are set up from Boosted's published specs and still need riders to confirm them.

Coastal is an independent project. It isn't made or endorsed by Boosted.

## Build it

**iPhone and Watch.** You need a Mac with Xcode 26 and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
cd ios
xcodegen generate
open Coastal.xcodeproj
```

Run the **Coastal** scheme on a simulator and tap **Try the demo**. To put it on your own phone, replace `org.example.coastal` with an identifier you own and pick your team.

## Terms

You can read, build and test the source for yourself. Sharing builds or using it commercially needs permission: see the [terms](TERMS.md). Riding an electric skateboard is risky, estimates can be wrong, and the terms say what that means.
