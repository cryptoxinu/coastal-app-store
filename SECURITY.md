# Security

## Report a problem

Please don't open a public issue for a security problem. Use GitHub's [private report form](https://github.com/cryptoxinu/coastal-app-store/security/advisories/new). Only you and the maintainers can read it.

If you have a test build and can't use the form, use **Message us on Reddit** in the app. On iPhone it's in Garage, under **Legal & privacy**. On Android it's in Garage, under **Settings and privacy**. Reddit receives what you send there, so ask for a way to send the details and leave them out of the first message. A copy you built yourself doesn't show that link.

Tell us:

- which app and version, or which file
- what someone could do with the problem
- the steps to repeat it

Leave out serial numbers, ride locations, health data and anyone else's information.

## What matters most

- Anything that writes to a board when the rider didn't ask, or that gets past the parked-board and identity checks.
- Rides, locations or heart rate leaving the phone in a way the [Privacy Policy](shared/legal/privacy.md) doesn't describe.
- A crafted backup, schedule or Bluetooth reply that crashes an app or damages saved rides.
- Keys or personal details in this repository or its builds.
- A way to misuse the transit relay.

Test only with boards, phones and accounts you own. Don't test on someone else's board or on a board that someone is riding, and don't flood the relay.

## What to expect

Coastal is a free project with no paid support and no reward program. We read every report. Fixes go into the newest version only. Please give us time to fix a problem before you describe it in public.

A dangerous battery isn't a software problem. Stop using the board, move away if it smokes or burns, and call 911.
