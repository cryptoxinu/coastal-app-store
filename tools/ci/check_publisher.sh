#!/bin/sh
# Checks who a build says published it. Both apps show the name and the contact on their privacy screen.
# Reads COASTAL_PUBLISHER, COASTAL_CONTACT and COASTAL_PUBLIC from the environment. Never prints a value:
# the logs are public. With COASTAL_PUBLIC=YES it also refuses sample values, so a test build still works.
set -eu
export LC_ALL=C
fail() { echo "error: $1" >&2; exit 1; }

name=${COASTAL_PUBLISHER:-}
contact=${COASTAL_CONTACT:-}
[ -n "$(printf %s "$name" | tr -d '[:space:]')" ] || fail "Set COASTAL_PUBLISHER for distribution."
[ "$(printf %s "$name" | tr -d '[:cntrl:]')" = "$name" ] || fail "COASTAL_PUBLISHER must be one line of text."
# Only the marks a web address needs. Anything else could be read differently by a phone or a build tool.
case "$contact" in
  *[!A-Za-z0-9:/._%?=\&+~-]*) fail "Check COASTAL_CONTACT for spaces and unusual characters." ;;
esac
case "$contact" in
  https://?*.?*) ;;
  *) fail "Set COASTAL_CONTACT to an https link." ;;
esac

case "${COASTAL_PUBLIC:-NO}" in
  YES) ;;
  NO) exit 0 ;;
  *) fail "COASTAL_PUBLIC must be YES or NO." ;;
esac
lower() { printf %s "$1" | tr '[:upper:]' '[:lower:]'; }
case "$(lower "$name")" in
  *'test build'*|*personal*build*|*placeholder*|*example*|*publisher*|*'your name'*|*'$('*|todo|tbd|test|unknown|none|n/a|coastal)
    fail "COASTAL_PUBLISHER is a sample value. A public build needs the publisher's public name." ;;
esac
# The apps and the legal documents call the link a private message on Reddit.
case "$(lower "$contact")" in
  *example*|*placeholder*|*yourname*|*your-name*|*your_name*) fail "COASTAL_CONTACT is a sample value." ;;
  https://reddit.com/?*|https://www.reddit.com/?*) ;;
  *) fail "COASTAL_CONTACT must be the publisher's page on reddit.com in a public build." ;;
esac
