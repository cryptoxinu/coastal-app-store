# iPhone distribution settings

Enable Declared Age Range for the iPhone app identifier and refresh its provisioning profile. The generated target already declares the entitlement.

Set `COASTAL_PUBLISHER` to the publisher’s public name and `COASTAL_CONTACT` to its support email in the distribution build settings. Legal & privacy reads both from the built app. Release builds for iPhone stop if either is missing. Simulator builds can show a contact placeholder.

Before distribution, replace the test-build contact sections in the shared documents with the publisher’s name, address and privacy email. Update the manifest, change notes and version tests with the revised documents.
