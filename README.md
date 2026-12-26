# Coastal

Coastal is a free app for people who still ride a Boosted skateboard. It connects to the board over Bluetooth, shows its charge and about how far it can take you, and keeps a record of your rides. There is a version for iPhone and Apple Watch, and one for Android.

<p>
  <img src="docs/pictures/board.jpg" width="24%" alt="The Board screen: a sample board at 82 percent, about 4.3 miles left, and a Start ride button">
  <img src="docs/pictures/trip.jpg" width="24%" alt="A trip in Oakland with the next turn on a map and the next train below it">
  <img src="docs/pictures/ride.jpg" width="24%" alt="A finished ride: its route colored by speed, with distance, time and battery used">
  <img src="docs/pictures/wheels.jpg" width="24%" alt="Your board in orange camo, with saved wheel and pulley setups">
</p>

These pictures show the iPhone app's demo, with a sample board and sample rides.

Boosted closed, and its boards are no longer supported. Coastal is an independent project. It isn't made or endorsed by Boosted or the owners of the Boosted marks.

## Get it

There is no public release yet. You can [build it yourself](docs/BUILDING.md) and try the demo without a board. The [roadmap](docs/ROADMAP.md) lists what is done and what comes next.

Like it? A star on this page helps other riders find Coastal.

## What it does

| | iPhone and Apple Watch | Android |
| --- | --- | --- |
| Charge, speed, ride mode, trip and odometer | Yes | Yes |
| Estimated miles left | Yes | Yes |
| Battery health, estimated from your rides | Yes | Yes |
| Your own wheel and pulley setups | Yes | Yes |
| Recorded rides | Yes | Yes |
| Trips that mix skating, walking and transit | iPhone. Transit covers the New York City subway and local buses, and BART | No |
| Home, Work and other saved places, one tap away | iPhone | No |
| A short tour, and pages that explain the numbers | iPhone | No |
| Ride readings and trip directions on your wrist | Yes | No |
| Changing ride modes or lights | Turned off for now. Change modes with your remote | No |

The iPhone app can also use heart rate from Apple Watch, if you turn that on.

## Which boards

Coastal recognizes the second-generation Boosted Dual and Dual+, and the Plus, Stealth, Mini S and Mini X. It doesn't connect to the original Boosted board, which came before the second-generation Dual, or to the Rev scooter.

Very little of this has been confirmed on real boards.

- An earlier version was ridden on one Mini X.
- The current version hasn't been confirmed on any board.
- The other models are set up from Boosted's published figures.

If you try one, a [board report](https://github.com/cryptoxinu/coastal-app-store/issues/new/choose) helps.

Coastal only reads from a real board. Changing a setting stays off until it has been tested on that exact model and firmware.

## Privacy

There is no account, no ads and no tracking, and your rides stay on your phone unless you share or export them. An iPhone backup can include ride history. Some iPhone features need other services. Planning a trip sends your searches and trip points to Apple Maps, and following one can send your exact location there. The National Weather Service gets a rounded location. Live transit times come through a small relay run for Coastal. The Android app has no internet access. The [Privacy Policy](shared/legal/privacy.md) has the full list.

## Before you ride

Riding an electric skateboard can seriously injure or kill you, and Coastal's numbers can be wrong. Skating directions are for information only. They don't mean that riding there is legal or safe. In 2017 Boosted [recalled some second-generation Dual+ boards](https://www.cpsc.gov/Recalls/2017/Boosted-Recalls-Electric-Skateboards) because the battery can catch fire, so check yours. Read the [Risk Agreement](shared/legal/safety.md) and the [Terms of Use](shared/legal/terms.md).

## Help and problems

Help covers bugs and updates to the app. It doesn't cover repairs to boards, batteries or remotes.

- **Something is broken:** [open an issue](https://github.com/cryptoxinu/coastal-app-store/issues/new/choose). Issues are public, so leave out serial numbers, addresses and maps of your rides.
- **A security problem:** follow [SECURITY.md](SECURITY.md). That report is private.
- **Anything else private:** test builds have a **Message us on Reddit** link in Garage. There is no other private contact until the first public release.

## The source

[Building Coastal](docs/BUILDING.md) covers both apps, and [CONTRIBUTING.md](CONTRIBUTING.md) covers changes. The source is public, but it isn't under an open source license. You can read, build and change it for yourself. Sharing builds or using it commercially needs permission. The [source terms](TERMS.md) say exactly what is allowed.
