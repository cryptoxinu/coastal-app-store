# Building Coastal

Both apps have a demo, so you don't need a board to try them. The [source terms](../TERMS.md) let you build Coastal for yourself.

```bash
git clone https://github.com/cryptoxinu/coastal-app-store.git
cd coastal-app-store
```

Every command below starts from that folder.

| Path | What |
| --- | --- |
| `ios/` | iPhone, Apple Watch and widgets, in Swift |
| `ios/CoastalCheck/` | A separate iPhone app for checking a board and its remote |
| `android/` | Android, in Kotlin and Jetpack Compose |
| `shared/` | Schedules, street data, legal documents and the test cases both apps read |
| `server/relay/` | The optional [relay](../server/relay/README.md) for live transit times |
| `tools/` | Python that builds the [schedules](../tools/timetable/README.md), street data and web pages, and the repository checks |

## iPhone and Apple Watch

You need a Mac with Xcode 26.4 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen). Coastal runs on iOS 17 and watchOS 10 or later. The iPhone app carries the Watch app inside it, so install both the iOS and watchOS platforms in Xcode, under **Settings > Components**.

```bash
brew install xcodegen
cd ios
xcodegen generate
open Coastal.xcodeproj
```

Run the **Coastal** scheme on a simulator and tap **Try the demo**.

To put it on your own phone, swap the sample identifier for one you own. It appears in several files, and widgets and Watch faces stay empty if one is missed, so change them all together from the `ios` folder:

```bash
git grep -lF org.example.coastal . | xargs sed -i '' 's/org\.example\.coastal/com.yourname.coastal/g'
xcodegen generate
```

Then pick your team in Xcode for each target. The app uses App Groups, HealthKit and Declared Age Range, and a free Apple account may not offer all three. Don't commit that change. Bluetooth needs a real phone. Live transit times are off unless you run your own relay. Coastal uses the schedules without one, and downloads them from this project's GitHub Pages.

A release build for a phone stops unless it names a publisher and a contact link. [RELEASE.md](../ios/RELEASE.md) explains those settings.

## Android

You need JDK 25 and Android SDK 37.1. Coastal runs on Android 8.0 or later. Android Studio finds the SDK by itself. For the command line, set `ANDROID_HOME` to the SDK's folder. On a Mac that is usually `~/Library/Android/sdk`.

```bash
cd android
./gradlew assembleDebug
adb install app/build/outputs/apk/debug/app-debug.apk
```

Open the app and choose **Try the demo**.

These are the checks that run on GitHub. Pictures of every tested screen land in `app/build/outputs/roborazzi/`.

```bash
./gradlew :core:test :board:testDebugUnitTest :app:testDebugUnitTest lintDebug assembleDebug assembleRelease
```

Each passing [Android run](https://github.com/cryptoxinu/coastal-app-store/actions/workflows/android.yml?query=branch%3Amain) of the main branch also keeps a `coastal-debug` file for seven days. You need to sign in to GitHub to download it. Every run signs with a new debug key, so you may have to uninstall one build before installing the next. That deletes its rides.

## Web pages

The site is built from the documents in `shared/legal` and two short pages in `tools/site`. It needs only Python.

```bash
python3 -IB tools/site/build.py /tmp/coastal-site
python3 tools/site/test_build.py
```

The Schedules workflow publishes it only from `main`, and only when the repository variable `COASTAL_SITE` is `on`. Two more variables, `COASTAL_APP_STORE_URL` and `COASTAL_ANDROID_URL`, add the download links once there is something to download.

## Checks

Run this before every commit. It looks for keys, personal details and picture metadata.

```bash
python3 tools/ci/public_check.py
```

[AGENTS.md](../AGENTS.md) says which tests a change needs, and [DESIGN.md](DESIGN.md) covers how the apps look.
