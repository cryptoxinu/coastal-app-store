# iPhone distribution settings

Enable Declared Age Range for the iPhone app identifier and refresh its provisioning profile. The generated target already declares the entitlement.

Supply the public support email in the distribution build setting `COASTAL_CONTACT`. The Legal & privacy screen reads it from the built app. Release builds for iPhone stop if it is missing. Simulator builds show a placeholder until the address is supplied.
