# iPhone distribution settings

Enable Declared Age Range for the iPhone app identifier and refresh its provisioning profile. The generated target already declares the entitlement.

## Publisher and contact

Two build settings say who publishes the app. Legal & privacy shows both.

| Setting | Value |
| --- | --- |
| `COASTAL_PUBLISHER` | The publisher's public name |
| `COASTAL_CONTACT` | An `https` link where riders can reach the publisher. A reddit.com link is shown as **Message us on Reddit** |

A Release build for iPhone stops if either is missing or the contact isn't an `https` link. Simulator and debug builds can leave them empty, and the screen then says that the build doesn't name a contact.

`COASTAL_PUBLIC` is `NO` by default. Set it to `YES` for any build that people outside the project will install. The build then also refuses sample values and any link that isn't on reddit.com. In the iPhone archive workflow, that is the `public` input.

Keep the real values out of this repository. The archive workflow reads them from the `IOS_PUBLISHER` and `IOS_CONTACT` secrets. The check in `tools/ci/check_publisher.sh` never prints them.

## Legal documents

The documents in `shared/legal` point to the publisher's name and link in the app, so they don't change from build to build. If you edit one, give it a new version, date and change note in `manifest.json`, and update the hashes there and in `ReadyTests.swift` and `ConsentTest.kt`. A new version of the terms or the Risk Agreement asks every rider to agree again.
