#!/bin/bash
# Pictures of the Watch app in one simulator: every screen and state for review, or the few for the App Store.
#
#   run.sh <Watch simulator name> <CoastalWatch.app> <folder> review|large|store
#
# Sample data only, from the debug build's own fixtures (WatchReceiver.startSample). The complications are drawn outside a
# watch face, so tinting and the corner one still need a real face.
set -euo pipefail
cd "$(dirname "$0")/../.."
name=$1 app=$2 set=$4
out=$(mkdir -p "$3" && cd "$3" && pwd)
bundle=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Info.plist")
watch=$(xcrun simctl list devices available -j | jq -er --arg name "$name" 'first(.devices | to_entries | sort_by(.key) | reverse[] | .value[] | select(.name == $name)) | .udid')
# The clock can't be overridden on a Watch, so for the store this Mac's own clock is set, before the Watch starts
# and again before each picture.
store_clock() { sudo date "$(date +%m%d)1009$(date +%y).20" > /dev/null; }
if [ "$set" = store ]; then
  xcrun simctl shutdown "$watch" 2>/dev/null || true
  store_clock
fi
xcrun simctl bootstatus "$watch" -b > /dev/null
xcrun simctl install "$watch" "$app"
if [ "$set" = large ]; then size=(-UIPreferredContentSizeCategoryName UICTContentSizeCategoryAccessibilityL); else size=(); fi

shot() {
  local file=$1; shift
  xcrun simctl terminate "$watch" "$bundle" 2>/dev/null || true
  if [ "$set" = store ]; then store_clock; fi
  xcrun simctl launch "$watch" "$bundle" "$@" ${size[@]+"${size[@]}"} > /dev/null
  sleep "${WAIT:-4}"
  xcrun simctl io "$watch" screenshot --type=png "$out/$file.png" 2>/dev/null
}

# The trip pages, in every state they have.
trips() {
  local state
  for state in riding far near pair roundabout destination metric long old lost away start arrived ended; do
    shot "nav-$state" -watch-sample nav -watch-state "$state" -watch-riding
  done
  for state in riding due metric aboard underground exit long old; do
    shot "nav-transit-$state" -watch-sample nav-transit -watch-state "$state" -watch-riding
  done
  for state in riding near; do
    WAIT=14 shot "nav-map-$state" -watch-sample nav -watch-state "$state" -watch-page map -watch-riding
    shot "nav-corner-$state" -watch-sample nav -watch-state "$state" -watch-page board -watch-riding
    shot "nav-$state-dimmed" -watch-sample nav -watch-state "$state" -watch-riding -watch-dimmed
  done
  for state in riding exit; do
    shot "nav-transit-$state-dimmed" -watch-sample nav-transit -watch-state "$state" -watch-riding -watch-dimmed
  done
}

if [ "$set" = store ]; then
  shot 1-speed -watch-sample board -watch-riding
  shot 2-turn -watch-sample nav -watch-riding
  shot 3-train -watch-sample nav-transit -watch-riding
  shot 4-dashboard -watch-sample dashboard
  shot 5-ride -watch-sample ride -watch-riding
  WAIT=14 shot 6-map -watch-sample nav -watch-page map -watch-riding
  # The trip pages on the largest Watch, for review and not for the store.
  mkdir -p "$out/../49mm" && out=$(cd "$out/../49mm" && pwd)
  trips
  for state in riding low charging offline long; do shot "dashboard-$state" -watch-sample dashboard -watch-state "$state"; done
  exit 0
fi

for page in board gps dashboard ride; do shot "$page" -watch-sample "$page"; done
for page in board gps dashboard ride; do shot "$page-workout" -watch-sample "$page" -watch-riding; done
for page in board dashboard ride; do
  for state in parked offline quiet charging long unread; do shot "$page-$state" -watch-sample "$page" -watch-state "$state"; done
done
for page in board gps dashboard; do shot "$page-metric" -watch-sample "$page" -watch-state metric; done
for page in board dashboard; do shot "$page-low" -watch-sample "$page" -watch-state low; done
shot dashboard-unplugged -watch-sample dashboard -watch-state unplugged
shot ride-finished -watch-sample ride -watch-state parked -watch-finished
trips
shot not-set-up -watch-sample board -watch-state silent
for page in board dashboard ride; do shot "$page-dimmed" -watch-sample "$page" -watch-riding -watch-dimmed; done
for page in board dashboard; do shot "$page-resting" -watch-sample "$page" -watch-dimmed; done

if [ "$set" = review ]; then
  scratch=$(mktemp -d)
  trap 'rm -rf "$scratch"' EXIT
  xcrun --sdk watchsimulator swiftc -swift-version 6 -sdk "$(xcrun --sdk watchsimulator --show-sdk-path)" \
    -target "$(uname -m)-apple-watchos10.0-simulator" -module-cache-path "$scratch/modules" -module-name WatchShots -o "$scratch/shots" \
    WatchComplications/BoardComplicationView.swift Watch/TurnArrow.swift \
    Coastal/{WatchPacket,WatchSettings,WatchComplication,WatchNav,RegionClock}.swift Tools/WatchShots/main.swift
  xcrun simctl spawn "$watch" "$scratch/shots" "$out"
fi
