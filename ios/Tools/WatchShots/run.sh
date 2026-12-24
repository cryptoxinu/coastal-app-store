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

if [ "$set" = store ]; then
  shot 1-speed -watch-sample board -watch-riding
  WAIT=9 shot 2-turn -watch-sample nav -watch-riding
  shot 3-train -watch-sample nav-transit -watch-riding
  shot 4-dashboard -watch-sample dashboard
  shot 5-ride -watch-sample ride -watch-riding
  exit 0
fi

for page in board gps dashboard ride; do shot "$page" -watch-sample "$page"; done
for page in board gps dashboard ride; do shot "$page-workout" -watch-sample "$page" -watch-riding; done
for page in board dashboard ride; do
  for state in parked offline quiet charging long unread; do shot "$page-$state" -watch-sample "$page" -watch-state "$state"; done
done
for page in board gps dashboard; do shot "$page-metric" -watch-sample "$page" -watch-state metric; done
for page in board dashboard; do shot "$page-low" -watch-sample "$page" -watch-state low; done
shot ride-finished -watch-sample ride -watch-state parked -watch-finished
for page in nav nav-transit; do
  WAIT=8 shot "$page" -watch-sample "$page" -watch-riding
  for state in long old; do shot "$page-$state" -watch-sample "$page" -watch-state "$state"; done
done
shot not-set-up -watch-sample board -watch-state silent
for page in board dashboard ride nav; do shot "$page-dimmed" -watch-sample "$page" -watch-riding -watch-dimmed; done
for page in board dashboard; do shot "$page-resting" -watch-sample "$page" -watch-dimmed; done

if [ "$set" = review ]; then
  scratch=$(mktemp -d)
  trap 'rm -rf "$scratch"' EXIT
  xcrun --sdk watchsimulator swiftc -swift-version 6 -sdk "$(xcrun --sdk watchsimulator --show-sdk-path)" \
    -target "$(uname -m)-apple-watchos10.0-simulator" -module-cache-path "$scratch/modules" -module-name WatchShots -o "$scratch/shots" \
    WatchComplications/BoardComplicationView.swift Coastal/{WatchPacket,WatchSettings,WatchComplication}.swift Tools/WatchShots/main.swift
  xcrun simctl spawn "$watch" "$scratch/shots" "$out"
fi
